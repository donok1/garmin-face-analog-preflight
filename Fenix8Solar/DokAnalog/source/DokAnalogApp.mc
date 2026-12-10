import Toybox.Application;
import Toybox.Lang;
import Toybox.WatchUi;

class DokAnalogApp extends Application.AppBase {

    private var _view as DokAnalogView?;

    function initialize() {
        AppBase.initialize();
    }

    function onStart(state as Dictionary?) as Void {
    }

    function onStop(state as Dictionary?) as Void {
    }

    function getInitialView() as [Views] or [Views, InputDelegates] {
        var view = new DokAnalogView();
        _view = view;
        return [view, new DokAnalogDelegate(view)];
    }

    // On-watch settings: ring data and accent color
    function getSettingsView() as [Views] or [Views, InputDelegates] or Null {
        return [new DokAnalogSettingsMenu(), new DokAnalogSettingsDelegate()];
    }

    // Called when settings change (Garmin Connect, or the on-watch menu)
    function onSettingsChanged() as Void {
        var view = _view;
        if (view != null) {
            view.loadSettings();
        }
        WatchUi.requestUpdate();
    }
}
