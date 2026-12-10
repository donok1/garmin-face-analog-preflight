import Toybox.Complications;
import Toybox.Lang;
import Toybox.WatchUi;

// Tapping a ring (Analog layout) opens its native screen; the date opens
// the calendar.
class PilotDelegate extends WatchUi.WatchFaceDelegate {

    private var _view as PilotView;

    function initialize(view as PilotView) {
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
