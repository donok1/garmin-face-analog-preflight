import Toybox.Application;
import Toybox.Graphics;
import Toybox.Lang;
import Toybox.Math;
import Toybox.WatchUi;

// Preflight layout (Dok Preflight v1.6): the rim is a progress ring of the
// 60-minute preflight, STD at 12 o'clock: one sector per period between two
// steps, the current period lit, and a pointer moving round. Briefing
// (STD-60) is also at 12, so the pointer makes one lap counting down to
// briefing, then one lap through the steps to STD. Top left: STD and minutes
// to STD. 9 o'clock: big countdown to the next step (drawn over the frame by
// the view). Bottom: previous step, next step, its local time.
//
// refresh() runs every minute in both layouts (the view needs the STD to
// pick the layout, the Analog layout to show the next briefing); it is
// integer arithmetic, and the texts are rebuilt only when the step changes.
// Everything drawn is built only in this layout.
class FlightPart {

    private const COLOR_TEXT = 0xFFFFFF;
    private const COLOR_LIGHT = 0xAAAAAA;
    private const COLOR_DARK = 0x555555;
    private const COLOR_DEP = 0x00FF00;      // after STD: departed

    // Progress ring (rim)
    private const RING_INSET = 7;    // ring radius = r - RING_INSET
    private const RING_PEN = 5;      // odd: centred on the radius
    private const RING_GAP = 4;      // degrees between sectors
    private const TICK_W_12 = 5;     // accent STD tick at 12, in the gap

    // Big counter modes
    private const CD_NONE = 0;       // "--"
    private const CD_UNTIL = 1;      // counting down to _cdTarget
    private const CD_SINCE = 2;      // counting up from _cdTarget (STD)
    private const SEC_SECS = 300;    // m:ss from 5:00 (awake only)
    private const SEC_STEP = 10;     // ... in steps of 10 s (4:50, 4:40, ...)

    // Phases
    private const PH_NONE = 0;       // no STD
    private const PH_IDLE = 1;       // more than 1 h before briefing
    private const PH_LEAD = 2;       // last hour before briefing
    private const PH_STEPS = 3;      // briefing .. STD
    private const PH_LATE = 4;       // after STD (up to POST_SECS)

    // Fonts tried, largest first, for the two step lines
    private const PREV_FONTS = [Graphics.FONT_TINY, Graphics.FONT_XTINY] as Array<Graphics.FontType>;
    private const NEXT_FONTS = [Graphics.FONT_MEDIUM, Graphics.FONT_SMALL, Graphics.FONT_TINY] as Array<Graphics.FontType>;

    private var _accent as Number = 0xFF5500;
    private var _cx as Number = 130;
    private var _cy as Number = 130;
    private var _r as Number = 130;
    private var _stdX as Number = 0;
    private var _utcY as Number = 0;

    private var _bigFonts as Array<Graphics.FontType> = [Graphics.FONT_NUMBER_MILD] as Array<Graphics.FontType>;
    private var _timeFont as Graphics.FontType = Graphics.FONT_TINY;

    // Fixed geometry, computed once in layout()
    private var _tick12 as Array<[Numeric, Numeric]> = [] as Array<[Numeric, Numeric]>;
    private var _ringRad as Number = 123;
    private var _arcFrom as Array<Float> = [] as Array<Float>;   // per sector, drawArc degrees
    private var _arcTo as Array<Float> = [] as Array<Float>;

    // Manual STD, seconds after midnight UTC (null: not set)
    private var _stdSecs as Number? = null;
    // Fetched from the server (Application.Storage): STD epoch, "LX1234 LSGG"
    private var _srvStd as Number? = null;
    private var _flightStr as String = "";
    private var _dest as String = "";
    private var _fetch as Number = 0;         // FETCH_OK / _PENDING / _ERR
    private var _fetchAt as Number = 0;       // when the fetch was asked
    private var _fetchMark as String = "";    // ".." pending, "?" failed

    // ---- refreshed once per minute
    private var _std as Number? = null;       // current STD (epoch), null: none
    private var _toStd as Number = 0;         // seconds to STD at the refresh
    private var _phase as Number = PH_NONE;
    private var _next as Number = 0;          // index of the next step
    private var _markerDeg as Float = 0.0;    // clockwise from 12
    private var _cdMode as Number = CD_NONE;  // big counter
    private var _cdTarget as Number = 0;      // epoch it counts to / from
    private var _bigUnit as String = "";
    private var _nextLtStr as String = "";    // next step, local time
    private var _prevStr as String = "";      // previous step (grey)
    private var _nextStr as String = "";      // next step (main)
    private var _stdStr as String = "--:--";

    // ---- what the step texts were built from (rebuilt only on change)
    private var _kStd as Number? = null;
    private var _kStep as Number = -1;
    private var _kTz as Number = 0;

    // ---- text measurements, redone only when the text changes
    private var _prevKey as String = "";
    private var _prevFont as Graphics.FontType = Graphics.FONT_TINY;
    private var _nextKey as String = "";
    private var _nextFont as Graphics.FontType = Graphics.FONT_MEDIUM;
    private var _cdText as String = "";
    private var _cdFont as Graphics.FontType = Graphics.FONT_NUMBER_MILD;
    private var _cdW as Number = 0;

    // ---- rim pointer shapes for _ptrDeg (recomputed when it moves)
    private var _ptrDeg as Float = -1.0;
    private var _ptrIn as Array<[Numeric, Numeric]> = [] as Array<[Numeric, Numeric]>;
    private var _ptrOut as Array<[Numeric, Numeric]> = [] as Array<[Numeric, Numeric]>;

    function initialize() {
    }

    // STD (manual property, or the fetched flight in Application.Storage)
    function loadSettings(accent as Number) as Void {
        _accent = accent;
        _stdSecs = PreflightPlan.hhmmToSecs(pfGet("StdTime", -1));
        var std = Application.Storage.getValue("srvStd");
        // Whole minute: every step then falls on a minute boundary, where
        // the once-a-minute redraw happens
        _srvStd = (std instanceof Number) ? ((std + 30) / 60) * 60 : null;
        var flt = Application.Storage.getValue("flt");
        var dest = Application.Storage.getValue("dest");
        _dest = (dest instanceof String) ? dest : "";
        _flightStr = pfTrim(((flt instanceof String) ? flt : "") + " " + _dest);
        var f = Application.Storage.getValue("fetch");
        _fetch = (f instanceof Number) ? f : FETCH_OK;
        var at = Application.Storage.getValue("fetchAt");
        _fetchAt = (at instanceof Number) ? at : 0;
        _kStd = null;   // the flight line may have changed
    }

    function layout(cx as Number, cy as Number, r as Number, stdX as Number, utcY as Number,
            timeFont as Graphics.FontType) as Void {
        _cx = cx;
        _cy = cy;
        _r = r;
        _stdX = stdX;
        _utcY = utcY;
        _timeFont = timeFont;
        _tick12 = PilotDraw.tickRect(_cx, _cy, 0.0, 1.0, _r - 0.5, _r - 12.5, TICK_W_12 / 2.0);

        // Ring sectors: one per period between two steps, clockwise from 12
        var offs = PreflightPlan.OFFSETS;
        var half = RING_GAP / 2.0;
        _ringRad = _r - RING_INSET;
        _arcFrom = [] as Array<Float>;
        _arcTo = [] as Array<Float>;
        for (var k = 0; k < offs.size() - 1; k++) {
            _arcFrom.add((90 - ((60 - offs[k]) * 6 + half)).toFloat());
            _arcTo.add((90 - ((60 - offs[k + 1]) * 6 - half)).toFloat());
        }
        _ptrDeg = -1.0;

        _bigFonts = [
            WatchUi.loadResource(Rez.Fonts.Count40) as Graphics.FontType,
            WatchUi.loadResource(Rez.Fonts.Count34) as Graphics.FontType
        ] as Array<Graphics.FontType>;
        _cdText = "";
    }

    // Current STD (epoch), null if none
    function std() as Number? {
        return _std;
    }

    // Destination of the fetched flight ("" if none, or the STD was set by hand)
    function dest() as String {
        return _dest;
    }

    // The counter's font must be measured again (new layout on screen)
    function resetCounter() as Void {
        _cdText = "";
    }

    // ---------------------------------------------------------------- data

    function refresh(now as Number, tzOff as Number) as Void {
        // Fetch status: pending for more than 10 min means no answer came
        _fetchMark = "";
        if (_fetch == FETCH_ERR || (_fetch == FETCH_PENDING && now - _fetchAt > FETCH_TIMEOUT)) {
            _fetchMark = "?";
        } else if (_fetch == FETCH_PENDING) {
            _fetchMark = "..";
        }

        // STD: the fetched flight (until 5 h after its STD), else the manual one
        var std = null;
        var srv = _srvStd;
        var secs = _stdSecs;
        if (srv != null) {
            if (srv + PreflightPlan.POST_SECS > now) {
                std = srv;
            }
        } else if (secs != null) {
            std = PreflightPlan.stdFromTimeOfDay(secs, now);
        }
        _std = std;

        if (std == null) {
            _phase = PH_NONE;
            _stdStr = "--:--";
            _markerDeg = 0.0;
            _cdMode = CD_NONE;
            _bigUnit = "";
            _prevStr = "";
            _nextStr = "NO FLIGHT";
            _nextLtStr = "";
            _kStd = null;
            return;
        }

        var offs = PreflightPlan.OFFSETS;
        var last = offs.size() - 1;
        var d = std - now;   // seconds to STD
        _toStd = d;

        if (d <= 0) {
            // Departed: the counter counts up from STD. The pointer (green)
            // carries on past 12 for one lap, then waits at 12.
            _phase = PH_LATE;
            _next = last;
            _markerDeg = (-d < 3600) ? ((-d) / 10.0).toFloat() : 0.0;   // 6 deg per minute
            _cdMode = CD_SINCE;
            _cdTarget = std;
            stepTexts(std, tzOff);
            return;
        }

        // Next step: the first one still ahead
        var i = 0;
        while (i < last && d <= offs[i] * 60) {
            i++;
        }
        _next = i;

        var lead = PreflightPlan.BRIEFING_SECS + PreflightPlan.LEAD_SECS;
        if (d > lead) {
            _phase = PH_IDLE;
            _markerDeg = 0.0;
        } else {
            _phase = (d > PreflightPlan.BRIEFING_SECS) ? PH_LEAD : PH_STEPS;
            var m = d / 60.0;
            var x = m - Math.floor(m / 60.0) * 60.0;   // minutes into the lap
            _markerDeg = (x == 0.0) ? 0.0 : ((60.0 - x) * 6.0).toFloat();
        }

        _cdMode = CD_UNTIL;
        _cdTarget = std - offs[i] * 60;
        stepTexts(std, tzOff);
    }

    // Texts that change only with the STD, the step (_phase, _next) or the
    // UTC offset: rebuilt only when one of them changed.
    private function stepTexts(std as Number, tzOff as Number) as Void {
        var key = _phase * 100 + _next;
        if (std == _kStd && key == _kStep && tzOff == _kTz) {
            return;
        }
        _kStd = std;
        _kStep = key;
        _kTz = tzOff;
        var names = PreflightPlan.NAMES;
        var i = _next;
        _stdStr = PilotDraw.hhmm(std);
        _nextStr = names[i];
        _nextLtStr = PilotDraw.hhmm(_cdTarget + tzOff) + "LT";
        if (_phase == PH_LATE) {
            _bigUnit = "SINCE";
            _prevStr = names[i - 1];
        } else {
            _bigUnit = "UNTIL";
            // Previous step only once the steps have started. Before briefing
            // the line shows the fetched flight and destination instead.
            _prevStr = (_phase == PH_STEPS) ? ((i > 0) ? names[i - 1] : "") : _flightStr;
        }
    }

    // ---------------------------------------------------------------- frame

    // Below the hands: rim, STD block, bottom step lines
    function drawBelow(dc as Dc) as Void {
        drawRing(dc);
        dc.setColor(_accent, Graphics.COLOR_TRANSPARENT);
        dc.drawText(_stdX, _utcY - 13, Graphics.FONT_XTINY, "STD",
            Graphics.TEXT_JUSTIFY_CENTER | Graphics.TEXT_JUSTIFY_VCENTER);
        if (_fetchMark.length() > 0) {
            PilotDraw.text(dc, _stdX + 21, _utcY - 13, Graphics.FONT_XTINY, _fetchMark, COLOR_LIGHT);
        }
        PilotDraw.text(dc, _stdX, _utcY + 9, _timeFont, _stdStr, (_phase == PH_NONE) ? COLOR_DARK : COLOR_TEXT);
        // Minutes to STD (h:mm from 2 h); hidden after STD, the counter shows +N
        if (_phase != PH_NONE && _phase != PH_LATE) {
            var toStd = (_toStd + 59) / 60;
            var s = "T-" + ((toStd < 120) ? toStd.toString()
                : (toStd / 60).toString() + ":" + (toStd % 60).format("%02d"));
            PilotDraw.text(dc, _stdX, _utcY + 33, Graphics.FONT_XTINY, s, COLOR_LIGHT);
        }
        drawInfo(dc);
    }

    // Above the hands: the counter's label (the counter itself is drawn over
    // the frame by drawCountdown)
    function drawAbove(dc as Dc) as Void {
        if (_bigUnit.length() > 0) {
            PilotDraw.text(dc, _cx - 70, _cy + 22, Graphics.FONT_XTINY, _bigUnit, COLOR_LIGHT);
        }
    }

    // Progress ring: one sector per period between two steps (gaps mark the
    // steps), dark grey, the current period light grey; accent STD tick in
    // the gap at 12; then the pointer.
    private function drawRing(dc as Dc) as Void {
        var lit = (_phase == PH_STEPS) ? _next - 1 : -1;
        dc.setPenWidth(RING_PEN);
        for (var k = 0; k < _arcFrom.size(); k++) {
            dc.setColor((k == lit) ? COLOR_LIGHT : COLOR_DARK, Graphics.COLOR_TRANSPARENT);
            dc.drawArc(_cx, _cy, _ringRad, Graphics.ARC_CLOCKWISE, _arcFrom[k], _arcTo[k]);
        }
        dc.setPenWidth(1);
        dc.setColor(_accent, Graphics.COLOR_TRANSPARENT);
        dc.fillPolygon(_tick12);

        if (_phase != PH_NONE) {
            var c = _accent;
            if (_phase == PH_IDLE) {
                c = COLOR_LIGHT;
            } else if (_phase == PH_LATE) {
                c = COLOR_DEP;
            }
            drawPointer(dc, _markerDeg, c);
        }
    }

    // Pointer on the rim: tip on the ring's outer edge, 1 px black outline
    // that cuts it out of the ring. Both shapes are kept until it moves.
    private function drawPointer(dc as Dc, deg as Float, color as Number) as Void {
        if (deg != _ptrDeg) {
            var a = Math.toRadians(deg);
            var ux = Math.sin(a).toFloat();     // radial unit (screen coords)
            var uy = -Math.cos(a).toFloat();
            var ox = _cx + 0.5;
            var oy = _cy + 0.5;
            var tip = _ringRad + RING_PEN / 2.0;
            var base = _ringRad - 14.0;
            _ptrIn = PilotDraw.pentagon(ox, oy, ux, uy, tip, tip - 6.0, base, 6.0);
            _ptrOut = PilotDraw.outline(ox, oy, ux, uy, tip, tip - 6.0, base, 6.0);
            _ptrDeg = deg;
        }
        dc.setColor(Graphics.COLOR_BLACK, Graphics.COLOR_TRANSPARENT);
        dc.fillPolygon(_ptrOut);
        dc.setColor(color, Graphics.COLOR_TRANSPARENT);
        dc.fillPolygon(_ptrIn);
    }

    // Bottom block: previous step in grey, next step as the main element,
    // then the next step's local time. Fonts looked up only on text change.
    private function drawInfo(dc as Dc) as Void {
        if (_prevStr.length() > 0) {
            if (!_prevStr.equals(_prevKey)) {
                _prevFont = PilotDraw.fitFont(dc, PREV_FONTS, _prevStr, 150);
                _prevKey = _prevStr;
            }
            PilotDraw.text(dc, _cx, _cy + 44, _prevFont, _prevStr, COLOR_LIGHT);
        }
        if (!_nextStr.equals(_nextKey)) {
            _nextFont = PilotDraw.fitFont(dc, NEXT_FONTS, _nextStr, 170);
            _nextKey = _nextStr;
        }
        PilotDraw.text(dc, _cx, _cy + 72, _nextFont, _nextStr, (_phase == PH_LATE) ? COLOR_DEP : COLOR_TEXT);
        if (_nextLtStr.length() > 0) {
            PilotDraw.text(dc, _cx, _cy + 97, Graphics.FONT_XTINY, _nextLtStr, COLOR_LIGHT);
        }
    }

    // ---------------------------------------------------------------- counter

    // Big counter at 9 o'clock, over the frame, in the accent colour.
    // Counting down: minutes (rounded up), h:mm from 1 h, whole days ("6d")
    // from 24 h; from 5:00 m:ss in 10 s steps while the watch is awake.
    // After STD: +minutes, +h:mm from 1 h.
    function drawCountdown(dc as Dc, now as Number, awake as Boolean) as Void {
        var text = "--";
        var color = COLOR_DARK;
        if (_cdMode != CD_NONE) {
            color = _accent;
            if (_cdMode == CD_UNTIL) {
                var rem = _cdTarget - now;
                if (rem < 0) {
                    rem = 0;
                }
                if (awake && rem <= SEC_SECS) {
                    // Rounded up to 10 s: 4:51..5:00 shows 5:00
                    var t10 = ((rem + SEC_STEP - 1) / SEC_STEP) * SEC_STEP;
                    text = (t10 / 60).toString() + ":" + (t10 % 60).format("%02d");
                } else {
                    var mins = (rem + 59) / 60;   // reaches 0 at the step
                    if (mins >= 24 * 60) {
                        text = (mins / (24 * 60)).toString() + "d";   // whole days; T- line has h:mm
                    } else {
                        text = (mins < 60) ? mins.toString()
                            : (mins / 60).toString() + ":" + (mins % 60).format("%02d");
                    }
                }
            } else {
                var mins = (now - _cdTarget) / 60;
                text = "+" + ((mins < 60) ? mins.toString()
                    : (mins / 60).toString() + ":" + (mins % 60).format("%02d"));
            }
        }
        if (!text.equals(_cdText)) {
            _cdFont = PilotDraw.fitFont(dc, _bigFonts, text, 78);
            _cdW = dc.getTextWidthInPixels(text, _cdFont);
            _cdText = text;
        }
        PilotDraw.pill(dc, _cx - 70, _cy, _cdFont, text, color, 34, _cdW);
    }
}
