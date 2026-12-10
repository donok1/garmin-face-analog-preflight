import Toybox.Application;
import Toybox.Lang;
import Toybox.WatchUi;

// On-watch settings: pick the data of each ring and the accent color.
// Reached from the watch face's Customize/settings entry on the watch.

function dokGetSetting(key as String, def as Number) as Number {
    try {
        var v = Application.Properties.getValue(key);
        if (v instanceof Number) {
            return v;
        }
    } catch (e) {
    }
    return def;
}

function dokOptionsFor(key as String) as Array<ResourceId> {
    return key.equals("AccentColor") ? DokData.accentNames() : DokData.names();
}

function dokDefaultFor(key as String) as Number {
    if (key.equals("Ring1")) {
        return DokData.BODY_BATTERY;
    } else if (key.equals("Ring2")) {
        return DokData.SUN;
    } else if (key.equals("Ring3")) {
        return DokData.STEPS;
    }
    return 0;
}

function dokCurrentName(key as String) as ResourceId {
    var opts = dokOptionsFor(key);
    var v = dokGetSetting(key, dokDefaultFor(key));
    if (v < 0 || v >= opts.size()) {
        v = dokDefaultFor(key);
    }
    return opts[v];
}

class DokAnalogSettingsMenu extends WatchUi.Menu2 {

    function initialize() {
        Menu2.initialize({:title => Rez.Strings.AppName});
        addItem(new WatchUi.MenuItem(Rez.Strings.RingTop, dokCurrentName("Ring1"), "Ring1", null));
        addItem(new WatchUi.MenuItem(Rez.Strings.RingMiddle, dokCurrentName("Ring2"), "Ring2", null));
        addItem(new WatchUi.MenuItem(Rez.Strings.RingBottom, dokCurrentName("Ring3"), "Ring3", null));
        addItem(new WatchUi.MenuItem(Rez.Strings.AccentTitle, dokCurrentName("AccentColor"), "AccentColor", null));
    }
}

class DokAnalogSettingsDelegate extends WatchUi.Menu2InputDelegate {

    function initialize() {
        Menu2InputDelegate.initialize();
    }

    function onSelect(item as WatchUi.MenuItem) as Void {
        var key = item.getId() as String;
        var opts = dokOptionsFor(key);
        var current = dokGetSetting(key, dokDefaultFor(key));
        var pick = new WatchUi.Menu2({:title => item.getLabel()});
        for (var i = 0; i < opts.size(); i++) {
            pick.addItem(new WatchUi.MenuItem(opts[i], null, i, null));
        }
        if (current >= 0 && current < opts.size()) {
            pick.setFocus(current);
        }
        WatchUi.pushView(pick, new DokAnalogPickDelegate(key, item), WatchUi.SLIDE_LEFT);
    }
}

class DokAnalogPickDelegate extends WatchUi.Menu2InputDelegate {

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
        _parent.setSubLabel(dokOptionsFor(_key)[v]);
        (Application.getApp() as DokAnalogApp).onSettingsChanged();
        WatchUi.popView(WatchUi.SLIDE_RIGHT);
    }
}
