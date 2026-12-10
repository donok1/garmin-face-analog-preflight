import Toybox.Application;
import Toybox.Complications;
import Toybox.Graphics;
import Toybox.Lang;
import Toybox.Math;
import Toybox.System;
import Toybox.Time;
import Toybox.Time.Gregorian;
import Toybox.WatchUi;

// Preflight watchface for the fenix 8 Solar 47mm (260x260 MIP).
//
// Same hands, date and UTC as Dok Analog. The rim is a progress ring of the
// 60-minute preflight, STD at 12 o'clock, drawn like the Dok Analog gauges:
// one sector per period between two steps, the current period lit, and an
// accent pointer moving round. Briefing (STD-60) is also at 12, so the
// pointer makes one lap counting down to briefing, then one lap through the
// steps to STD. More than an hour before briefing it waits at 12 (grey).
//
// Left (9 o'clock, level with the date): big countdown to the next step,
// drawn above the hands like the UTC time. Bottom: previous step (grey),
// next step (main), its local time. Top left: STD and minutes to STD. STD
// is UTC. After STD the counter counts up for 5 h; 19 h before the next STD
// the face switches back to it.
//
// Low power: no per-second code at all (no onPartialUpdate). Data once a
// minute, the face drawn once a minute into an off-screen bitmap and only
// copied to the screen in between; nothing anti-aliased. The big counter is
// drawn on top of that copy: whole minutes while the watch sleeps, m:ss in
// 10-second steps in the last 5 minutes before a step while it is awake
// (after a wrist turn, when onUpdate runs every second anyway).
// Texts, widths and shapes are rebuilt only when what they show changes.
class PreflightView extends WatchUi.WatchFace {

    private const ACCENTS = [
        0xFF5500, 0xFF0000, 0xFFFF00, 0x00FF00, 0x00FFFF, 0x00AAFF, 0xFF00FF
    ] as Array<Number>;

    private const COLOR_TEXT = 0xFFFFFF;
    private const COLOR_LIGHT = 0xAAAAAA;
    private const COLOR_DARK = 0x555555;
    private const COLOR_MINUTE = 0xAAAAAA;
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
    private const PH_LATE = 4;       // up to 30 min after STD

    // Fonts tried, largest first, for the two step lines
    private const PREV_FONTS = [Graphics.FONT_TINY, Graphics.FONT_XTINY] as Array<Graphics.FontType>;
    private const NEXT_FONTS = [Graphics.FONT_MEDIUM, Graphics.FONT_SMALL, Graphics.FONT_TINY] as Array<Graphics.FontType>;

    private var _accent as Number = 0xFF5500;
    private var _cx as Number = 130;
    private var _cy as Number = 130;
    private var _r as Number = 130;

    private var _utcX as Number = 0;
    private var _utcY as Number = 0;
    private var _stdX as Number = 0;
    private var _dateRight as Number = 0;
    private var _dateX as Number = 0;

    private var _bigFonts as Array<Graphics.FontType> = [Graphics.FONT_NUMBER_MILD] as Array<Graphics.FontType>;
    private var _timeFont as Graphics.FontType = Graphics.FONT_TINY;

    // Fixed geometry, computed once in onLayout
    private var _tick12 as Array<[Numeric, Numeric]> = [] as Array<[Numeric, Numeric]>;
    private var _ringRad as Number = 123;
    private var _arcFrom as Array<Float> = [] as Array<Float>;   // per sector, drawArc degrees
    private var _arcTo as Array<Float> = [] as Array<Float>;

    // Off-screen frame, redrawn once per minute
    private var _cacheRef as Graphics.BufferedBitmapReference? = null;
    private var _cacheValid as Boolean = false;

    // True between onExitSleep and onEnterSleep: onUpdate runs every second
    private var _awake as Boolean = false;

    // Manual STD, seconds after midnight UTC (null: not set)
    private var _stdSecs as Number? = null;
    // Fetched from the server (Application.Storage): STD epoch, "LX1234 LSGG"
    private var _srvStd as Number? = null;
    private var _flightStr as String = "";
    private var _fetch as Number = 0;         // FETCH_OK / _PENDING / _ERR
    private var _fetchAt as Number = 0;       // when the fetch was asked
    private var _fetchMark as String = "";    // ".." pending, "?" failed

    // ---- cached data, refreshed once per minute
    private var _lastMin as Number = -1;      // epoch minute of the last refresh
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
    private var _toStdStr as String = "";     // minutes to STD, e.g. T-42
    private var _battery as Float = 0.0;
    private var _dateStr as String = "";
    private var _utcStr as String = "";

    // ---- what the slow texts were built from (rebuilt only on change)
    private var _dayKey as Number = -1;       // local day number of _dateStr
    private var _kStd as Number? = null;      // STD, step and UTC offset of the
    private var _kStep as Number = -1;        // step texts
    private var _kTz as Number = 0;

    // ---- text measurements, redone only when the text changes
    private var _dateW as Number = -1;        // -1: measure again
    private var _prevKey as String = "";
    private var _prevFont as Graphics.FontType = Graphics.FONT_TINY;
    private var _nextKey as String = "";
    private var _nextFont as Graphics.FontType = Graphics.FONT_MEDIUM;
    private var _cdText as String = "";
    private var _cdFont as Graphics.FontType = Graphics.FONT_NUMBER_MILD;
    private var _cdW as Number = 0;

    // ---- ring pointer shapes for _ptrDeg (recomputed when it moves)
    private var _ptrDeg as Float = -1.0;
    private var _ptrIn as Array<[Numeric, Numeric]> = [] as Array<[Numeric, Numeric]>;
    private var _ptrOut as Array<[Numeric, Numeric]> = [] as Array<[Numeric, Numeric]>;

    function initialize() {
        WatchFace.initialize();
        loadSettings();
    }

    function loadSettings() as Void {
        var idx = getNum("AccentColor", 0);
        if (idx < 0 || idx >= ACCENTS.size()) {
            idx = 0;
        }
        _accent = ACCENTS[idx];
        _stdSecs = PreflightPlan.hhmmToSecs(getNum("StdTime", -1));
        var std = Application.Storage.getValue("srvStd");
        // Whole minute: every step then falls on a minute boundary, where
        // the once-a-minute redraw happens
        _srvStd = (std instanceof Number) ? ((std + 30) / 60) * 60 : null;
        var flt = Application.Storage.getValue("flt");
        var dest = Application.Storage.getValue("dest");
        _flightStr = pfTrim(((flt instanceof String) ? flt : "") + " " + ((dest instanceof String) ? dest : ""));
        var f = Application.Storage.getValue("fetch");
        _fetch = (f instanceof Number) ? f : FETCH_OK;
        var at = Application.Storage.getValue("fetchAt");
        _fetchAt = (at instanceof Number) ? at : 0;
        _lastMin = -1;
        _kStd = null;   // the flight line may have changed
        _cacheValid = false;
    }

    private function getNum(key as String, def as Number) as Number {
        try {
            var v = Application.Properties.getValue(key);
            if (v instanceof Number) {
                return v;
            }
        } catch (e) {
        }
        return def;
    }

    function onLayout(dc as Dc) as Void {
        _cx = dc.getWidth() / 2;
        _cy = dc.getHeight() / 2;
        _r = _cx;
        var du = (_r * 0.68).toNumber();
        _utcX = _cx + (du * 0.574).toNumber();
        _utcY = _cy - (du * 0.819).toNumber();
        _stdX = _cx - (du * 0.574).toNumber();   // mirrors UTC
        _dateRight = _cx + _r - 24;   // 8 px further in than Dok Analog: clears the ring pointer at 3 o'clock
        _dateX = _dateRight - 60;

        _tick12 = tickRect(0.0, 1.0, _r - 0.5, _r - 12.5, TICK_W_12 / 2.0);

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
        _timeFont = WatchUi.loadResource(Rez.Fonts.Utc28) as Graphics.FontType;
        _cdText = "";
        _cacheValid = false;
    }

    // Wrist turn: onUpdate now runs every second, so the counter can show m:ss
    function onExitSleep() as Void {
        _awake = true;
        WatchUi.requestUpdate();
    }

    // Back to once a minute: replace m:ss by whole minutes at once
    function onEnterSleep() as Void {
        _awake = false;
        WatchUi.requestUpdate();
    }

    function onUpdate(dc as Dc) as Void {
        var now = Time.now().value();
        var t = System.getClockTime();
        // Epoch minute, not t.min: tells 10:42 from 11:42 after the face was
        // hidden, so coming back within the same minute reuses the frame
        var min = now / 60;
        if (min != _lastMin) {
            refreshData(now, t);
            _lastMin = min;
            _cacheValid = false;
        }
        var frame = getFrame();
        if (frame == null) {
            renderFrame(dc, t);
        } else {
            if (!_cacheValid) {
                renderFrame(frame.getDc(), t);
                _cacheValid = true;
            }
            dc.drawBitmap(0, 0, frame);
        }
        drawCountdown(dc, now);
    }

    private function getFrame() as Graphics.BufferedBitmap? {
        if (!(Graphics has :createBufferedBitmap)) {
            return null;
        }
        for (var attempt = 0; attempt < 2; attempt++) {
            var ref = _cacheRef;
            if (ref == null) {
                try {
                    // No palette: anti-aliased system fonts can't go into one
                    ref = Graphics.createBufferedBitmap({:width => _cx * 2, :height => _cy * 2});
                } catch (e) {
                    return null;
                }
                _cacheRef = ref;
                _cacheValid = false;
            }
            var bmp = ref.get();
            if (bmp != null) {
                return bmp as Graphics.BufferedBitmap;
            }
            _cacheRef = null;
        }
        return null;
    }

    // Tap on the date opens the calendar
    function hitTest(x as Number, y as Number) as Number? {
        if (x > _dateX - 4 && x < _cx + _r && y > _cy - 18 && y < _cy + 32) {
            return Complications.COMPLICATION_TYPE_CALENDAR_EVENTS;
        }
        return null;
    }

    // ---------------------------------------------------------------- data

    private function refreshData(now as Number, t as System.ClockTime) as Void {
        var tzOff = t.timeZoneOffset;
        _battery = System.getSystemStats().battery;

        // Date: once a day (or when the time zone moves the local day)
        var day = (now + tzOff) / PreflightPlan.DAY;
        if (day != _dayKey) {
            var g = Gregorian.info(new Time.Moment(now), Time.FORMAT_MEDIUM);
            var dow = (g.day_of_week as String).toUpper();
            if (dow.length() > 3) {
                dow = dow.substring(0, 3) as String;
            }
            _dateStr = dow + " " + (g.day as Number).toString();
            _dayKey = day;
            _dateW = -1;
        }
        _utcStr = hhmm(now);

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

        if (std == null) {
            _phase = PH_NONE;
            _stdStr = "--:--";
            _markerDeg = 0.0;
            _toStdStr = "";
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

        if (d <= 0) {
            // Departed: the counter counts up from STD for 5 h. The pointer
            // (green) carries on past 12 for one lap, then waits at 12.
            _phase = PH_LATE;
            _next = last;
            _markerDeg = (-d < 3600) ? ((-d) / 10.0).toFloat() : 0.0;   // 6 deg per minute
            _toStdStr = "";   // the big counter already shows +N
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

        // Minutes to STD (h:mm from 2 h)
        var toStd = (d + 59) / 60;
        _toStdStr = "T-" + ((toStd < 120) ? toStd.toString()
            : (toStd / 60).toString() + ":" + (toStd % 60).format("%02d"));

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
        _stdStr = hhmm(std);
        _nextStr = names[i];
        _nextLtStr = hhmm(_cdTarget + tzOff) + "LT";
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

    // "HH:MM" of an epoch time (add the UTC offset for local time)
    private function hhmm(epoch as Number) as String {
        var s = epoch % PreflightPlan.DAY;
        return (s / 3600).format("%02d") + ":" + ((s % 3600) / 60).format("%02d");
    }

    // ---------------------------------------------------------------- frame

    private function renderFrame(dc as Dc, t as System.ClockTime) as Void {
        if (dc has :setAntiAlias) {
            dc.setAntiAlias(false);
        }
        dc.setColor(Graphics.COLOR_BLACK, Graphics.COLOR_BLACK);
        dc.clear();

        drawRing(dc);
        drawDate(dc);
        drawLabel(dc, _utcX, _utcY - 13, "UTC");
        drawLabel(dc, _stdX, _utcY - 13, "STD");
        if (_fetchMark.length() > 0) {
            drawText(dc, _stdX + 21, _utcY - 13, Graphics.FONT_XTINY, _fetchMark, COLOR_LIGHT);
        }
        drawText(dc, _stdX, _utcY + 9, _timeFont, _stdStr, (_phase == PH_NONE) ? COLOR_DARK : COLOR_TEXT);
        if (_toStdStr.length() > 0) {
            drawText(dc, _stdX, _utcY + 33, Graphics.FONT_XTINY, _toStdStr,
                (_phase == PH_LATE) ? COLOR_DEP : COLOR_LIGHT);
        }
        drawInfo(dc);

        // Hands
        var minAngle = (t.min / 60.0 * 2 * Math.PI).toFloat();
        var hourAngle = (((t.hour % 12) + t.min / 60.0) / 12.0 * 2 * Math.PI).toFloat();
        drawHand(dc, minAngle, (_r * 0.84).toNumber(), 14, 13, COLOR_MINUTE);
        drawHand(dc, hourAngle, (_r * 0.52).toNumber(), 14, 10, COLOR_TEXT);
        dc.setColor(Graphics.COLOR_BLACK, Graphics.COLOR_TRANSPARENT);
        dc.fillCircle(_cx, _cy, 8);
        dc.setColor(_accent, Graphics.COLOR_TRANSPARENT);
        dc.fillCircle(_cx, _cy, 6);
        dc.setColor(Graphics.COLOR_BLACK, Graphics.COLOR_TRANSPARENT);
        dc.fillCircle(_cx, _cy, 4);

        // Readable above the hands: UTC time, the counter's label (the counter
        // itself is drawn over the frame in onUpdate)
        drawPillText(dc, _utcX, _utcY + 9, _timeFont, _utcStr, COLOR_TEXT, 26,
            dc.getTextWidthInPixels(_utcStr, _timeFont));
        if (_bigUnit.length() > 0) {
            dc.setColor(COLOR_LIGHT, Graphics.COLOR_TRANSPARENT);
            dc.drawText(_cx - 70, _cy + 22, Graphics.FONT_XTINY, _bigUnit,
                Graphics.TEXT_JUSTIFY_CENTER | Graphics.TEXT_JUSTIFY_VCENTER);
        }
    }

    // ---------------------------------------------------------------- rim

    // Rectangle along the radius from r1 to r2, half-width hw; corners on
    // pixel edges so odd widths fill exactly that many pixels.
    private function tickRect(sa as Float, ca as Float, r1 as Float, r2 as Float, hw as Float) as Array<[Numeric, Numeric]> {
        var cx = _cx + 0.5;
        var cy = _cy + 0.5;
        return [
            [cx + r1 * sa - hw * ca, cy - r1 * ca - hw * sa],
            [cx + r1 * sa + hw * ca, cy - r1 * ca + hw * sa],
            [cx + r2 * sa + hw * ca, cy - r2 * ca + hw * sa],
            [cx + r2 * sa - hw * ca, cy - r2 * ca - hw * sa]
        ] as Array<[Numeric, Numeric]>;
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

    // Pointer as on the Dok Analog gauges, scaled up: a pentagon on the ring,
    // tip pointing out to the ring's outer edge, with a 1 px black outline
    // that cuts it out of the ring. Both shapes are kept until it moves.
    private function drawPointer(dc as Dc, deg as Float, color as Number) as Void {
        if (deg != _ptrDeg) {
            var a = Math.toRadians(deg);
            var ux = Math.sin(a).toFloat();     // radial unit (screen coords)
            var uy = -Math.cos(a).toFloat();
            var tip = _ringRad + RING_PEN / 2.0;
            // Outline: every edge pushed out by 1 px. The tip edges run at
            // 45 degrees, so the tip moves out sqrt(2), the shoulders sqrt(2)-1.
            _ptrIn = pentagon(ux, uy, tip, tip - 6.0, _ringRad - 14.0, 6.0);
            _ptrOut = pentagon(ux, uy, tip + 1.414, tip - 6.0 + 0.414, _ringRad - 15.0, 7.0);
            _ptrDeg = deg;
        }
        dc.setColor(Graphics.COLOR_BLACK, Graphics.COLOR_TRANSPARENT);
        dc.fillPolygon(_ptrOut);
        dc.setColor(color, Graphics.COLOR_TRANSPARENT);
        dc.fillPolygon(_ptrIn);
    }

    // Pentagon along the radial unit (ux, uy): tip, shoulders, base corners
    private function pentagon(ux as Float, uy as Float, tip as Float, shoulder as Float, base as Float,
            hw as Float) as Array<[Numeric, Numeric]> {
        var tx = -uy;                       // tangent
        var ty = ux;
        var x = _cx + 0.5;
        var y = _cy + 0.5;
        return [
            [x + ux * tip, y + uy * tip],
            [x + ux * shoulder + tx * hw, y + uy * shoulder + ty * hw],
            [x + ux * base + tx * hw, y + uy * base + ty * hw],
            [x + ux * base - tx * hw, y + uy * base - ty * hw],
            [x + ux * shoulder - tx * hw, y + uy * shoulder - ty * hw]
        ] as Array<[Numeric, Numeric]>;
    }

    // ---------------------------------------------------------------- info

    // Bottom block (below the hands): previous step in grey, next step as
    // the main element, then the next step's local time (hh:mmLT). The font
    // that fits is looked up only when the text changes.
    private function drawInfo(dc as Dc) as Void {
        if (_prevStr.length() > 0) {
            if (!_prevStr.equals(_prevKey)) {
                _prevFont = fitFont(dc, PREV_FONTS, _prevStr, 150);
                _prevKey = _prevStr;
            }
            drawText(dc, _cx, _cy + 44, _prevFont, _prevStr, COLOR_LIGHT);
        }
        if (!_nextStr.equals(_nextKey)) {
            _nextFont = fitFont(dc, NEXT_FONTS, _nextStr, 170);
            _nextKey = _nextStr;
        }
        drawText(dc, _cx, _cy + 72, _nextFont, _nextStr, (_phase == PH_LATE) ? COLOR_DEP : COLOR_TEXT);
        if (_nextLtStr.length() > 0) {
            drawText(dc, _cx, _cy + 97, Graphics.FONT_XTINY, _nextLtStr, COLOR_LIGHT);
        }
    }

    // The first (largest) font in which text fits maxW
    private function fitFont(dc as Dc, fonts as Array<Graphics.FontType>, text as String,
            maxW as Number) as Graphics.FontType {
        for (var i = 0; i < fonts.size() - 1; i++) {
            if (dc.getTextWidthInPixels(text, fonts[i]) <= maxW) {
                return fonts[i];
            }
        }
        return fonts[fonts.size() - 1];
    }

    private function drawText(dc as Dc, x as Number, y as Number, font as Graphics.FontType, text as String,
            color as Number) as Void {
        dc.setColor(color, Graphics.COLOR_TRANSPARENT);
        dc.drawText(x, y, font, text, Graphics.TEXT_JUSTIFY_CENTER | Graphics.TEXT_JUSTIFY_VCENTER);
    }

    // Big counter at 9 o'clock, level with the date, in the accent colour,
    // above the hands. Its label (UNTIL / SINCE) sits below it like the
    // battery under the date. Counting down: minutes (rounded up), h:mm from
    // 1 h, whole days ("6d") from 24 h; from 5:00 m:ss in 10 s steps while
    // the watch is awake. After STD: +minutes, +h:mm from 1 h.
    private function drawCountdown(dc as Dc, now as Number) as Void {
        var text = "--";
        var color = COLOR_DARK;
        if (_cdMode != CD_NONE) {
            color = _accent;
            if (_cdMode == CD_UNTIL) {
                var rem = _cdTarget - now;
                if (rem < 0) {
                    rem = 0;
                }
                if (_awake && rem <= SEC_SECS) {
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
            _cdFont = fitFont(dc, _bigFonts, text, 78);
            _cdW = dc.getTextWidthInPixels(text, _cdFont);
            _cdText = text;
        }
        drawPillText(dc, _cx - 70, _cy, _cdFont, text, color, 34, _cdW);
    }

    // Text (tw px wide) on a black rounded backing so it stays readable over the hands
    private function drawPillText(dc as Dc, x as Number, y as Number, font as Graphics.FontType, text as String,
            color as Number, ph as Number, tw as Number) as Void {
        dc.setColor(Graphics.COLOR_BLACK, Graphics.COLOR_TRANSPARENT);
        dc.fillRoundedRectangle(x - tw / 2 - 3, y - ph / 2, tw + 6, ph, 4);
        dc.setColor(color, Graphics.COLOR_TRANSPARENT);
        dc.drawText(x, y, font, text, Graphics.TEXT_JUSTIFY_CENTER | Graphics.TEXT_JUSTIFY_VCENTER);
    }

    private function drawLabel(dc as Dc, x as Number, y as Number, text as String) as Void {
        dc.setColor(_accent, Graphics.COLOR_TRANSPARENT);
        dc.drawText(x, y, Graphics.FONT_XTINY, text, Graphics.TEXT_JUSTIFY_CENTER | Graphics.TEXT_JUSTIFY_VCENTER);
    }

    // ---------------------------------------------------------------- date

    private function drawDate(dc as Dc) as Void {
        if (_dateW < 0) {
            _dateW = dc.getTextWidthInPixels(_dateStr, Graphics.FONT_SMALL);
            _dateX = _dateRight - _dateW;
        }
        var bx = _dateRight - _dateW / 2 - 11;
        var by = _cy + 22;
        dc.setColor(_accent, Graphics.COLOR_TRANSPARENT);
        dc.drawRectangle(bx, by - 6, 20, 12);
        dc.fillRectangle(bx + 20, by - 3, 2, 6);
        var fill = (_battery / 100.0 * 16).toNumber();
        if (fill > 16) {
            fill = 16;
        }
        if (fill > 0) {
            dc.fillRectangle(bx + 2, by - 4, fill, 8);
        }
        dc.setColor(COLOR_TEXT, Graphics.COLOR_TRANSPARENT);
        dc.drawText(_dateRight, _cy, Graphics.FONT_SMALL, _dateStr,
            Graphics.TEXT_JUSTIFY_RIGHT | Graphics.TEXT_JUSTIFY_VCENTER);
    }

    // ---------------------------------------------------------------- hands

    private function drawHand(dc as Dc, angle as Float, length as Number, tail as Number, width as Number,
            color as Number) as Void {
        var s = Math.sin(angle).toFloat();
        var c = Math.cos(angle).toFloat();
        var h = width / 2.0;
        dc.setColor(Graphics.COLOR_BLACK, Graphics.COLOR_TRANSPARENT);
        dc.fillPolygon(handPoly(s, c, h + 2, length + 3, tail + 2));
        dc.setColor(color, Graphics.COLOR_TRANSPARENT);
        dc.fillPolygon(handPoly(s, c, h, length, tail));
    }

    // Hand outline: tail corners, shoulders, tip, rotated by (s, c) about the centre
    private function handPoly(s as Float, c as Float, h as Float, length as Number, tail as Number) as Array<[Numeric, Numeric]> {
        var b = length - h * 2;   // shoulders
        return [
            [_cx - tail * s - h * c, _cy + tail * c - h * s],
            [_cx - tail * s + h * c, _cy + tail * c + h * s],
            [_cx + b * s + h * c, _cy - b * c + h * s],
            [_cx + length * s, _cy - length * c],
            [_cx + b * s - h * c, _cy - b * c - h * s]
        ] as Array<[Numeric, Numeric]>;
    }
}
