import Toybox.Application;
import Toybox.Lang;
import Toybox.WatchUi;

// On-watch settings: fetch the flight from the server, STD time in UTC by
// hand (hour, then minute lists), layout, data of each ring, accent color.

function pfGet(key as String, def as Number) as Number {
    try {
        var v = Application.Properties.getValue(key);
        if (v instanceof Number) {
            return v;
        }
    } catch (e) {
    }
    return def;
}

// Choices of a list setting: accent, layout, or the data of a ring
function pfOptions(key as String) as Array<ResourceId> {
    if (key.equals("AccentColor")) {
        return DokData.accentNames();
    }
    if (key.equals("FaceMode")) {
        return [Rez.Strings.LayoutAuto, Rez.Strings.LayoutAnalog, Rez.Strings.LayoutPreflight] as Array<ResourceId>;
    }
    return DokData.names();
}

// Default of a list setting (rings: heart rate, sun, steps)
function pfDefault(key as String) as Number {
    if (key.equals("Ring1")) {
        return DokData.HEART_RATE;
    } else if (key.equals("Ring2")) {
        return DokData.SUN;
    } else if (key.equals("Ring3")) {
        return DokData.STEPS;
    }
    return 0;
}

function pfOptionName(key as String) as ResourceId {
    var opts = pfOptions(key);
    var v = pfGet(key, pfDefault(key));
    return opts[(v >= 0 && v < opts.size()) ? v : pfDefault(key)];
}

function pfStdText() as String or ResourceId {
    var v = pfGet("StdTime", -1);
    if (PreflightPlan.hhmmToSecs(v) == null) {
        return Rez.Strings.NotSet;
    }
    return (v / 100).format("%02d") + ":" + (v % 100).format("%02d");
}

// Fetched flight, e.g. "LX1234 LSGG" (null: none)
function pfFlightText() as String? {
    var flt = Application.Storage.getValue("flt");
    var dest = Application.Storage.getValue("dest");
    var s = ((flt instanceof String) ? flt : "") + " " + ((dest instanceof String) ? dest : "");
    s = pfTrim(s);
    return (s.length() > 0) ? s : null;
}

function pfTrim(s as String) as String {
    while (s.length() > 0 && s.substring(0, 1).equals(" ")) {
        s = s.substring(1, s.length()) as String;
    }
    while (s.length() > 0 && s.substring(s.length() - 1, s.length()).equals(" ")) {
        s = s.substring(0, s.length() - 1) as String;
    }
    return s;
}

// A manual STD replaces the fetched flight (the last one set wins)
function pfClearFetched() as Void {
    Application.Storage.deleteValue("srvStd");
    Application.Storage.deleteValue("flt");
    Application.Storage.deleteValue("dest");
}

function pfChanged() as Void {
    (Application.getApp() as PilotApp).onSettingsChanged();
}

class PilotSettingsMenu extends WatchUi.Menu2 {

    function initialize() {
        Menu2.initialize({:title => Rez.Strings.AppName});
        addItem(new WatchUi.MenuItem(Rez.Strings.FetchMenu, pfFlightText(), "Fetch", null));
        addItem(new WatchUi.MenuItem(Rez.Strings.StdTimeMenu, pfStdText(), "StdTime", null));
        addItem(new WatchUi.MenuItem(Rez.Strings.Clear, null, "Clear", null));
        addItem(new WatchUi.MenuItem(Rez.Strings.LayoutTitle, pfOptionName("FaceMode"), "FaceMode", null));
        addItem(new WatchUi.MenuItem(Rez.Strings.RingTop, pfOptionName("Ring1"), "Ring1", null));
        addItem(new WatchUi.MenuItem(Rez.Strings.RingMiddle, pfOptionName("Ring2"), "Ring2", null));
        addItem(new WatchUi.MenuItem(Rez.Strings.RingBottom, pfOptionName("Ring3"), "Ring3", null));
        addItem(new WatchUi.MenuItem(Rez.Strings.AccentTitle, pfOptionName("AccentColor"), "AccentColor", null));
    }
}

class PilotSettingsDelegate extends WatchUi.Menu2InputDelegate {

    function initialize() {
        Menu2InputDelegate.initialize();
    }

    function onSelect(item as WatchUi.MenuItem) as Void {
        var key = item.getId() as String;
        if (key.equals("StdTime")) {
            var v = pfGet("StdTime", -1);
            var h = (PreflightPlan.hhmmToSecs(v) != null) ? v / 100 : 12;
            var menu = new WatchUi.Menu2({:title => "STD hour UTC"});
            for (var i = 0; i < 24; i++) {
                menu.addItem(new WatchUi.MenuItem(i.format("%02d") + ":--", null, i, null));
            }
            menu.setFocus(h);
            WatchUi.pushView(menu, new PfHourDelegate(item), WatchUi.SLIDE_LEFT);
            return;
        }
        if (key.equals("Fetch")) {
            (Application.getApp() as PilotApp).requestFetch();
            WatchUi.popView(WatchUi.SLIDE_RIGHT);
            return;
        }
        if (key.equals("Clear")) {
            Application.Properties.setValue("StdTime", -1);
            pfClearFetched();
            pfChanged();
            WatchUi.popView(WatchUi.SLIDE_RIGHT);
            return;
        }
        var opts = pfOptions(key);
        var pick = new WatchUi.Menu2({:title => item.getLabel()});
        for (var i = 0; i < opts.size(); i++) {
            pick.addItem(new WatchUi.MenuItem(opts[i], null, i, null));
        }
        var current = pfGet(key, pfDefault(key));
        if (current >= 0 && current < opts.size()) {
            pick.setFocus(current);
        }
        WatchUi.pushView(pick, new PfListDelegate(key, item), WatchUi.SLIDE_LEFT);
    }
}

class PfListDelegate extends WatchUi.Menu2InputDelegate {

    private var _key as String;
    private var _parent as WatchUi.MenuItem;

    function initialize(key as String, parent as WatchUi.MenuItem) {
        Menu2InputDelegate.initialize();
        _key = key;
        _parent = parent;
    }

    function onSelect(item as WatchUi.MenuItem) as Void {
        var v = item.getId() as Number;
        Application.Properties.setValue(_key, v);
        _parent.setSubLabel(pfOptions(_key)[v]);
        pfChanged();
        WatchUi.popView(WatchUi.SLIDE_RIGHT);
    }
}

// STD in two lists (plain menus render the same on every theme): hour,
// then minutes in 5-minute steps. Any minute can be set from Garmin Connect.
class PfHourDelegate extends WatchUi.Menu2InputDelegate {

    private var _parent as WatchUi.MenuItem;

    function initialize(parent as WatchUi.MenuItem) {
        Menu2InputDelegate.initialize();
        _parent = parent;
    }

    function onSelect(item as WatchUi.MenuItem) as Void {
        var h = item.getId() as Number;
        var v = pfGet("StdTime", -1);
        var m = (PreflightPlan.hhmmToSecs(v) != null) ? (v % 100) / 5 : 0;
        var menu = new WatchUi.Menu2({:title => "STD " + h.format("%02d") + ": UTC"});
        for (var i = 0; i < 12; i++) {
            menu.addItem(new WatchUi.MenuItem(h.format("%02d") + ":" + (i * 5).format("%02d"), null, h * 100 + i * 5, null));
        }
        menu.setFocus(m);
        WatchUi.switchToView(menu, new PfMinuteDelegate(_parent), WatchUi.SLIDE_LEFT);
    }
}

class PfMinuteDelegate extends WatchUi.Menu2InputDelegate {

    private var _parent as WatchUi.MenuItem;

    function initialize(parent as WatchUi.MenuItem) {
        Menu2InputDelegate.initialize();
        _parent = parent;
    }

    function onSelect(item as WatchUi.MenuItem) as Void {
        var v = item.getId() as Number;
        Application.Properties.setValue("StdTime", v);
        pfClearFetched();
        _parent.setSubLabel((v / 100).format("%02d") + ":" + (v % 100).format("%02d"));
        pfChanged();
        WatchUi.popView(WatchUi.SLIDE_RIGHT);
    }
}
