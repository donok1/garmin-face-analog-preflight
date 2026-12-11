import Toybox.Application;
import Toybox.Background;
import Toybox.Lang;
import Toybox.System;
import Toybox.Time;
import Toybox.WatchUi;

// Fetch status kept in Application.Storage under "fetch" (the service
// reads it too: pending = asked by the face)
const FETCH_OK = 0;
(:background)
const FETCH_PENDING = 1;
const FETCH_ERR = 2;
// A request with no answer after this long counts as failed ("?")
const FETCH_TIMEOUT = 600;
// After a failed fetch, no automatic retry at face start before this long
const RETRY_GAP = 2 * 3600;
// After a failed fetch, the phone coming back retries once if the failure
// is at least this old (a flapping Bluetooth link does not repeat it)
const RELINK_GAP = 30 * 60;
// No automatic fetch (start, 03:00) if the last answer is younger than this
(:background)
const FETCH_FRESH = 12 * 3600;
// Automatic fetch every night at this local time (seconds after midnight),
// if the last answer is older than FETCH_FRESH
const NIGHTLY_SECS = 3 * 3600;

// Fetch log: one line per decision, written by the watch to
// GARMIN/Apps/LOGS/DOKPILOT.TXT only if that file exists (sideloaded app).
(:background)
function pilotLog(msg as String) as Void {
    System.println(pilotTime(Time.now()) + " " + msg);
}

// "dd.mm hh:mm" local
(:background)
function pilotTime(m as Time.Moment) as String {
    var g = Time.Gregorian.info(m, Time.FORMAT_SHORT);
    return (g.day as Number).format("%02d") + "." + (g.month as Number).format("%02d") + " "
        + g.hour.format("%02d") + ":" + g.min.format("%02d");
}

(:background)
class PilotApp extends Application.AppBase {

    private var _view as PilotView?;

    function initialize() {
        AppBase.initialize();
    }

    function onStart(state as Dictionary?) as Void {
    }

    function onStop(state as Dictionary?) as Void {
    }

    // Foreground only (the background service also runs onStart). The face
    // is started when selected, but also after an activity, a settings sync
    // or a reboot: fetch only if the last answer is old (see fetchIfStale).
    function getInitialView() as [Views] or [Views, InputDelegates] {
        var view = new PilotView();
        _view = view;
        fetchIfStale();
        return [view, new PilotDelegate(view)];
    }

    function getServiceDelegate() as [System.ServiceDelegate] {
        return [new PilotService()];
    }

    // Face start (selected, after an activity, a settings sync or a reboot)
    function fetchIfStale() as Void {
        autoFetch(RETRY_GAP, false);
    }

    // The phone is connected again (PilotView, checked once a minute): retry
    // a failed fetch now that it can work.
    function onPhoneLink() as Void {
        autoFetch(RELINK_GAP, true);
    }

    // The one gate for automatic fetches. Fetches only if the last answer is
    // older than FETCH_FRESH, no request is on its way and, after a failure,
    // that failure is at least minGap old. When it does not fetch, the 03:00
    // run is booked. "Fetch STD now" goes straight to requestFetch.
    private function autoFetch(minGap as Number, onlyAfterFail as Boolean) as Void {
        var now = Time.now().value();
        var st = Application.Storage.getValue("fetch");
        var at = Application.Storage.getValue("fetchAt");
        var age = (at instanceof Number) ? now - at : FETCH_FRESH;
        var who = onlyAfterFail ? "phone back" : "start";
        if (st == FETCH_PENDING) {
            if (age < FETCH_TIMEOUT) {
                pilotLog(who + ": no fetch (request waiting)");
                return;   // its answer books 03:00
            }
            st = FETCH_ERR;   // no answer came: count it as failed
            Application.Storage.setValue("fetch", st);
            pilotLog(who + ": last request never answered");
        }
        var failed = (st == FETCH_ERR);
        if (onlyAfterFail && !failed) {
            return;   // phone back, nothing failed: not logged (frequent)
        }
        var ok = Application.Storage.getValue("okAt");
        if (ok instanceof Number && now - ok < FETCH_FRESH) {
            pilotLog(who + ": no fetch (answer " + ((now - ok) / 60) + " min old)");
            armNightly();
            return;
        }
        if (failed && age < minGap) {
            pilotLog(who + ": no fetch (failed " + (age / 60) + " min ago)");
            armNightly();
            return;
        }
        pilotLog(who + ": fetch");
        requestFetch();
    }

    // Book the next 03:00 local run (Connect IQ keeps a single temporal
    // event). If the last answer will still be fresh then, book the night
    // after: the run would only skip, so it is not started at all.
    function armNightly() as Void {
        var now = Time.now().value();
        var at = Time.today().value() + NIGHTLY_SECS;
        if (at < now + 300) {
            at += 86400;
        }
        var ok = Application.Storage.getValue("okAt");
        if (ok instanceof Number && ok + FETCH_FRESH > at) {
            at += 86400;
        }
        try {
            Background.registerForTemporalEvent(new Time.Moment(at));
            pilotLog("booked " + pilotTime(new Time.Moment(at)));
        } catch (e) {
            pilotLog("booking failed");
        }
    }

    // Ask the background service to fetch the next flight once. It runs at
    // once, or 5 minutes after the last background run (system minimum).
    function requestFetch() as Void {
        var now = Time.now();
        var at = now;
        var last = Background.getLastTemporalEventTime();
        if (last != null) {
            var earliest = last.add(new Time.Duration(5 * 60));
            if (earliest.greaterThan(now)) {
                at = earliest;
            }
        }
        try {
            Application.Storage.setValue("fetchAt", now.value());
            Background.registerForTemporalEvent(at);
            Application.Storage.setValue("fetch", FETCH_PENDING);
            pilotLog("request booked " + pilotTime(at));
        } catch (e) {
            Application.Storage.setValue("fetch", FETCH_ERR);
            pilotLog("request booking failed");
        }
        refreshView();
    }

    // Answer from PilotService. Writes only what changed, and redraws only
    // if something shown changed. Every answer books the next 03:00 run
    // (after the status is stored).
    function onBackgroundData(data as Application.PersistableType) as Void {
        if (data instanceof Dictionary && data.hasKey("skip")) {
            pilotLog("answer: skipped (fresh)");
            armNightly();
            return;   // 03:00 run, last answer still fresh: nothing fetched
        }
        var changed;
        if (data instanceof Dictionary && !data.hasKey("err")) {
            var std = data["std"];
            changed = store("srvStd", (std instanceof Number) ? std : null);   // null: no flight
            changed = store("flt", data["flt"] as String?) || changed;
            changed = store("dest", data["dest"] as String?) || changed;
            if (std instanceof Number && pfGet("StdTime", -1) != -1) {
                Application.Properties.setValue("StdTime", -1);   // last set wins
                changed = true;
            }
            changed = store("fetch", FETCH_OK) || changed;
            pilotLog("answer: ok " + data["flt"] + " " + data["dest"] + " STD "
                + ((std instanceof Number) ? pilotTime(new Time.Moment(std)) : "none"));
            Application.Storage.setValue("okAt", Time.now().value());
        } else {
            changed = store("fetch", FETCH_ERR);                  // keep the last flight
            pilotLog("answer: error " + ((data instanceof Dictionary) ? data["err"] : data));
            Application.Storage.setValue("fetchAt", Time.now().value());   // retry gaps count from here
        }
        armNightly();
        if (changed) {
            refreshView();
        }
    }

    // Storage write only when the value differs; true if it did
    private function store(key as String, v as Application.PropertyValueType) as Boolean {
        var old = Application.Storage.getValue(key);
        if ((v == null) ? (old == null) : (old != null && v.equals(old))) {
            return false;
        }
        if (v == null) {
            Application.Storage.deleteValue(key);
        } else {
            Application.Storage.setValue(key, v);
        }
        return true;
    }

    // On-watch settings
    function getSettingsView() as [Views] or [Views, InputDelegates] or Null {
        return [new PilotSettingsMenu(), new PilotSettingsDelegate()];
    }

    // Settings changed (Garmin Connect, or the on-watch menu)
    function onSettingsChanged() as Void {
        refreshView();
    }

    private function refreshView() as Void {
        var view = _view;
        if (view != null) {
            view.loadSettings();
        }
        WatchUi.requestUpdate();
    }
}
