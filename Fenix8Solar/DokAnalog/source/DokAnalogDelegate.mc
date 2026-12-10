import Toybox.Complications;
import Toybox.Lang;
import Toybox.WatchUi;

// Tapping a data field opens the matching native screen.
class DokAnalogDelegate extends WatchUi.WatchFaceDelegate {

    private var _view as DokAnalogView;

    function initialize(view as DokAnalogView) {
        WatchFaceDelegate.initialize();
        _view = view;
    }

    function onPress(clickEvent as WatchUi.ClickEvent) as Boolean {
        var xy = clickEvent.getCoordinates();
        var type = _view.hitTest(xy[0], xy[1]);
        if (type == null) {
            return false;
        }
        try {
            Complications.exitTo(new Complications.Id(type as Complications.Type));
            return true;
        } catch (e) {
            return false;
        }
    }
}
