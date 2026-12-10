import Toybox.Complications;
import Toybox.Lang;
import Toybox.WatchUi;

// Tapping the date opens the calendar.
class PreflightDelegate extends WatchUi.WatchFaceDelegate {

    private var _view as PreflightView;

    function initialize(view as PreflightView) {
        WatchFaceDelegate.initialize();
        _view = view;
    }

    // Per-second updates cost too much: fall back to minutes
    function onPowerBudgetExceeded(powerInfo as WatchUi.WatchFacePowerInfo) as Void {
        _view.disableSeconds();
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
