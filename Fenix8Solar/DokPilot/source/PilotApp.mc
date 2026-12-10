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
// No automatic fetch (start, 03:00) if the last answer is younger than this
(:background)
const FETCH_FRESH = 12 * 3600;
// Automatic fetch every night at this local time (seconds after midnight),
// if the last answer is older than FETCH_FRESH
const NIGHTLY_SECS = 3 * 3600;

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

    // Fetch at start unless a request is still on its way, or the last
    // answer came less than FETCH_FRESH ago (then only the 03:00 check is
    // booked). "Fetch STD now" always fetches.
    function fetchIfStale() as Void {
        var now = Time.now().value();
        var st = Application.Storage.getValue("fetch");
        var at = Application.Storage.getValue("fetchAt");
        if (st == FETCH_PENDING && at instanceof Number && now - at < FETCH_TIMEOUT) {
            return;   // its answer re-books 03:00
        }
        var ok = Application.Storage.getValue("okAt");
        if (st == FETCH_OK && ok instanceof Number && now - ok < FETCH_FRESH) {
            armNightly();
            return;
        }
        requestFetch();
    }

    // Book the one background run (Connect IQ keeps a single temporal event)
    // for the next 03:00 local. The service fetches then only if the last
    // answer is older than FETCH_FRESH.
    function armNightly() as Void {
        var now = Time.now().value();
        var at = Time.today().value() + NIGHTLY_SECS;
        if (at < now + 300) {
            at += 86400;
        }
        try {
            Background.registerForTemporalEvent(new Time.Moment(at));
        } catch (e) {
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
            Background.registerForTemporalEvent(at);
            Application.Storage.setValue("fetch", FETCH_PENDING);
            Application.Storage.setValue("fetchAt", now.value());
        } catch (e) {
            Application.Storage.setValue("fetch", FETCH_ERR);
        }
        refreshView();
    }

    // Answer from PilotService. Writes only what changed, and redraws only
    // if something shown changed. Every answer books the next 03:00 run.
    function onBackgroundData(data as Application.PersistableType) as Void {
        armNightly();
        if (data instanceof Dictionary && data.hasKey("skip")) {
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
            Application.Storage.setValue("okAt", Time.now().value());
        } else {
            changed = store("fetch", FETCH_ERR);                  // keep the last flight
        }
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
