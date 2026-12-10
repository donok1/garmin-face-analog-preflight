import Toybox.Application;
import Toybox.Lang;
import Toybox.WatchUi;

class PreflightApp extends Application.AppBase {

    private var _view as PreflightView?;

    function initialize() {
        AppBase.initialize();
    }

    function onStart(state as Dictionary?) as Void {
    }

    function onStop(state as Dictionary?) as Void {
    }

    function getInitialView() as [Views] or [Views, InputDelegates] {
        var view = new PreflightView();
        _view = view;
        return [view, new PreflightDelegate(view)];
    }

    // On-watch settings: STD and accent color
    function getSettingsView() as [Views] or [Views, InputDelegates] or Null {
        return [new PreflightSettingsMenu(), new PreflightSettingsDelegate()];
    }

    // Settings changed in Garmin Connect or on the watch
    function onSettingsChanged() as Void {
        var view = _view;
        if (view != null) {
            view.loadSettings();
        }
        WatchUi.requestUpdate();
    }
}
