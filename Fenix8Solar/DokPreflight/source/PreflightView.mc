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
// Left (9 o'clock, level with the date): big countdown to the next step
// (m:ss in the last 5 minutes), drawn above the hands like the UTC time.
// Bottom: previous step (grey), next step (main), its local time. Top left:
// STD and minutes to STD. STD is UTC. After STD the counter counts up for
// 5 h; 19 h before the next STD the face switches back to it.
//
// Low power (as Dok Analog v1.6): data once a minute, the face drawn once a
// minute into an off-screen bitmap and only copied to the screen in between;
// nothing anti-aliased. The big counter is drawn on top of that copy, and in
// the last 5 minutes before a step it is redrawn every second by
// onPartialUpdate, inside a small clip.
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
    private const SEC_SECS = 300;    // m:ss below 5 min

    // Phases
    private const PH_NONE = 0;       // no STD
    private const PH_IDLE = 1;       // more than 1 h before briefing
    private const PH_LEAD = 2;       // last hour before briefing
    private const PH_STEPS = 3;      // briefing .. STD
    private const PH_LATE = 4;       // up to 30 min after STD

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

    // STD tick at 12, computed once
    private var _tick12 as Array<[Numeric, Numeric]> = [] as Array<[Numeric, Numeric]>;

    // Off-screen frame, redrawn once per minute
    private var _cacheRef as Graphics.BufferedBitmapReference? = null;
    private var _cacheValid as Boolean = false;

    // STD, seconds after midnight UTC (null: not set)
    private var _stdSecs as Number? = null;

    // ---- cached data, refreshed once per minute
    private var _lastMin as Number = -1;
    private var _phase as Number = PH_NONE;
    private var _next as Number = 0;          // index of the next step
    private var _markerDeg as Float = 0.0;    // clockwise from 12
    private var _cdMode as Number = CD_NONE;  // big counter
    private var _cdTarget as Number = 0;      // epoch it counts to / from
    private var _secMode as Boolean = false;  // m:ss due this minute
    private var _secAllowed as Boolean = true; // false once the watch reports the
                                               // per-second budget exceeded
    private var _bigUnit as String = "";
    private var _nextLtStr as String = "";    // next step, local time
    private var _prevStr as String = "";      // previous step (grey)
    private var _nextStr as String = "";      // next step (main)
    private var _stdStr as String = "--:--";
    private var _toStdStr as String = "";     // minutes to STD, e.g. T-42
    private var _battery as Float = 0.0;
    private var _dateStr as String = "";
    private var _utcStr as String = "";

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
        _lastMin = -1;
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

        _bigFonts = [
            WatchUi.loadResource(Rez.Fonts.Count40) as Graphics.FontType,
            WatchUi.loadResource(Rez.Fonts.Count34) as Graphics.FontType
        ] as Array<Graphics.FontType>;
        _timeFont = WatchUi.loadResource(Rez.Fonts.Utc28) as Graphics.FontType;
        _cacheValid = false;
    }

    function onShow() as Void {
        _lastMin = -1;
    }

    function onUpdate(dc as Dc) as Void {
        var t = System.getClockTime();
        if (t.min != _lastMin) {
            refreshData(t);
            _lastMin = t.min;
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
        drawCountdown(dc);
    }

    // Called by the delegate if onPartialUpdate went over the power budget:
    // the watch stops calling it, so show whole minutes instead of a frozen m:ss.
    function disableSeconds() as Void {
        _secAllowed = false;
        WatchUi.requestUpdate();
    }

    // Every second in low power: only in the last 5 minutes before a step,
    // and only the counter's box (frame copied back, then the new value).
    function onPartialUpdate(dc as Dc) as Void {
        if (!_secMode || !_cacheValid) {
            return;
        }
        var frame = getFrame();
        if (frame == null) {
            return;
        }
        dc.setClip(_cx - 70 - 42, _cy - 18, 84, 36);
        dc.drawBitmap(0, 0, frame);
        drawCountdown(dc);
        dc.clearClip();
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

    private function refreshData(t as System.ClockTime) as Void {
        var nowM = Time.now();
        var now = nowM.value();
        var tzOff = t.timeZoneOffset;
        _battery = System.getSystemStats().battery;

        var g = Gregorian.info(nowM, Time.FORMAT_MEDIUM);
        var dow = (g.day_of_week as String).toUpper();
        if (dow.length() > 3) {
            dow = dow.substring(0, 3) as String;
        }
        _dateStr = dow + " " + (g.day as Number).toString();
        _utcStr = hhmm(now);

        var secs = _stdSecs;
        var std = (secs != null) ? PreflightPlan.stdFromTimeOfDay(secs, now) : null;

        if (std == null) {
            _phase = PH_NONE;
            _stdStr = "--:--";
            _markerDeg = 0.0;
            _toStdStr = "";
            _cdMode = CD_NONE;
            _secMode = false;
            _bigUnit = "";
            _prevStr = "NO FLIGHT";
            _nextStr = "SET STD";
            _nextLtStr = "";
            return;
        }
        _stdStr = hhmm(std);

        var offs = PreflightPlan.OFFSETS;
        var names = PreflightPlan.NAMES;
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
            _secMode = false;
            _bigUnit = "SINCE";
            _prevStr = names[last - 1];
            _nextStr = names[last];
            _nextLtStr = hhmm(std + tzOff) + "LT";
            return;
        }

        // Next step: the first one still ahead
        var i = 0;
        while (i < last && d <= offs[i] * 60) {
            i++;
        }
        _next = i;
        var rem = d - offs[i] * 60;   // seconds to the next step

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
        _secMode = (rem <= SEC_SECS);
        _bigUnit = "UNTIL";
        _nextLtStr = hhmm(_cdTarget + tzOff) + "LT";
        // Previous step only once the steps have started (not before briefing)
        _prevStr = (_phase == PH_STEPS && i > 0) ? names[i - 1] : "";
        _nextStr = names[i];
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
        drawPillText(dc, _utcX, _utcY + 9, _timeFont, _utcStr, COLOR_TEXT, 26);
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
        var offs = PreflightPlan.OFFSETS;
        var rad = _r - RING_INSET;
        var half = RING_GAP / 2.0;
        var lit = (_phase == PH_STEPS) ? _next - 1 : -1;
        dc.setPenWidth(RING_PEN);
        for (var k = 0; k < offs.size() - 1; k++) {
            var a0 = (60 - offs[k]) * 6 + half;        // clockwise from 12
            var a1 = (60 - offs[k + 1]) * 6 - half;
            dc.setColor((k == lit) ? COLOR_LIGHT : COLOR_DARK, Graphics.COLOR_TRANSPARENT);
            dc.drawArc(_cx, _cy, rad, Graphics.ARC_CLOCKWISE, 90 - a0, 90 - a1);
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
            drawPointer(dc, rad, _markerDeg, c);
        }
    }

    // Pointer as on the Dok Analog gauges, scaled up: a pentagon on the ring,
    // tip pointing out to the ring's outer edge, with a 1 px black outline
    // that cuts it out of the ring.
    private function drawPointer(dc as Dc, rad as Number, deg as Float, color as Number) as Void {
        var a = Math.toRadians(deg);
        var ux = Math.sin(a).toFloat();     // radial unit (screen coords)
        var uy = -Math.cos(a).toFloat();
        var tx = -uy;                       // tangent
        var ty = ux;
        var x = _cx + 0.5;
        var y = _cy + 0.5;
        var tip = rad + RING_PEN / 2.0;
        var shoulder = tip - 6.0;
        var base = rad - 14.0;
        var hw = 6.0;
        var m = [
            [x + ux * tip, y + uy * tip],
            [x + ux * shoulder + tx * hw, y + uy * shoulder + ty * hw],
            [x + ux * base + tx * hw, y + uy * base + ty * hw],
            [x + ux * base - tx * hw, y + uy * base - ty * hw],
            [x + ux * shoulder - tx * hw, y + uy * shoulder - ty * hw]
        ] as Array<[Numeric, Numeric]>;
        dc.setColor(Graphics.COLOR_BLACK, Graphics.COLOR_TRANSPARENT);
        dc.fillPolygon(grow1(m));
        dc.setColor(color, Graphics.COLOR_TRANSPARENT);
        dc.fillPolygon(m);
    }

    // Convex hull of every corner of p moved by +/-1 px: the outline of a
    // convex polygon grown by one pixel, filled once.
    private function grow1(p as Array<[Numeric, Numeric]>) as Array<[Numeric, Numeric]> {
        var pts = [] as Array<[Float, Float]>;
        for (var i = 0; i < p.size(); i++) {
            var px = p[i][0].toFloat();
            var py = p[i][1].toFloat();
            pts.add([px - 1, py - 1]);
            pts.add([px + 1, py - 1]);
            pts.add([px - 1, py + 1]);
            pts.add([px + 1, py + 1]);
        }
        for (var i = 1; i < pts.size(); i++) {
            var cur = pts[i];
            var j = i - 1;
            while (j >= 0 && (pts[j][0] > cur[0] || (pts[j][0] == cur[0] && pts[j][1] > cur[1]))) {
                pts[j + 1] = pts[j];
                j--;
            }
            pts[j + 1] = cur;
        }
        var hull = [] as Array<[Numeric, Numeric]>;
        for (var pass = 0; pass < 2; pass++) {
            var start = hull.size();
            for (var k = 0; k < pts.size(); k++) {
                var q = (pass == 0) ? pts[k] : pts[pts.size() - 1 - k];
                while (hull.size() >= start + 2) {
                    var a = hull[hull.size() - 2];
                    var b = hull[hull.size() - 1];
                    if ((b[0] - a[0]) * (q[1] - a[1]) - (b[1] - a[1]) * (q[0] - a[0]) > 0) {
                        break;
                    }
                    hull = hull.slice(0, hull.size() - 1);
                }
                hull.add(q);
            }
            hull = hull.slice(0, hull.size() - 1);
        }
        return hull;
    }

    // ---------------------------------------------------------------- info

    // Bottom block (below the hands): previous step in grey, next step as
    // the main element, then the next step's local time (hh:mmLT).
    private function drawInfo(dc as Dc) as Void {
        if (_prevStr.length() > 0) {
            var fonts = [Graphics.FONT_TINY, Graphics.FONT_XTINY] as Array<Graphics.FontType>;
            drawFitted(dc, _cx, _cy + 44, fonts, _prevStr, 150, COLOR_LIGHT);
        }
        var c = (_phase == PH_LATE) ? COLOR_DEP : COLOR_TEXT;
        var fonts = [Graphics.FONT_MEDIUM, Graphics.FONT_SMALL, Graphics.FONT_TINY] as Array<Graphics.FontType>;
        drawFitted(dc, _cx, _cy + 72, fonts, _nextStr, 170, c);
        if (_nextLtStr.length() > 0) {
            drawText(dc, _cx, _cy + 97, Graphics.FONT_XTINY, _nextLtStr, COLOR_LIGHT);
        }
    }

    // Text in the first (largest) font that fits maxW
    private function drawFitted(dc as Dc, x as Number, y as Number, fonts as Array<Graphics.FontType>,
            text as String, maxW as Number, color as Number) as Void {
        var font = fonts[fonts.size() - 1];
        for (var i = 0; i < fonts.size(); i++) {
            if (dc.getTextWidthInPixels(text, fonts[i]) <= maxW) {
                font = fonts[i];
                break;
            }
        }
        drawText(dc, x, y, font, text, color);
    }

    private function drawText(dc as Dc, x as Number, y as Number, font as Graphics.FontType, text as String,
            color as Number) as Void {
        dc.setColor(color, Graphics.COLOR_TRANSPARENT);
        dc.drawText(x, y, font, text, Graphics.TEXT_JUSTIFY_CENTER | Graphics.TEXT_JUSTIFY_VCENTER);
    }

    // Big counter at 9 o'clock, level with the date, in the accent colour,
    // above the hands. Its label (UNTIL / SINCE) sits below it like the
    // battery under the date. Counting down: minutes (rounded up), h:mm from
    // 1 h, m:ss in the last 5 minutes. After STD: +minutes, +h:mm from 1 h.
    private function drawCountdown(dc as Dc) as Void {
        var text = "--";
        var color = COLOR_DARK;
        if (_cdMode != CD_NONE) {
            color = _accent;
            var now = Time.now().value();
            if (_cdMode == CD_UNTIL) {
                var rem = _cdTarget - now;
                if (rem < 0) {
                    rem = 0;
                }
                if (rem < SEC_SECS && _secAllowed) {
                    text = (rem / 60).toString() + ":" + (rem % 60).format("%02d");
                } else {
                    var mins = (rem + 59) / 60;   // reaches 0 at the step
                    text = (mins < 60) ? mins.toString()
                        : (mins / 60).toString() + ":" + (mins % 60).format("%02d");
                }
            } else {
                var mins = (now - _cdTarget) / 60;
                text = "+" + ((mins < 60) ? mins.toString()
                    : (mins / 60).toString() + ":" + (mins % 60).format("%02d"));
            }
        }
        var font = _bigFonts[_bigFonts.size() - 1];
        for (var i = 0; i < _bigFonts.size(); i++) {
            if (dc.getTextWidthInPixels(text, _bigFonts[i]) <= 78) {
                font = _bigFonts[i];
                break;
            }
        }
        drawPillText(dc, _cx - 70, _cy, font, text, color, 34);
    }

    // Text on a black rounded backing so it stays readable over the hands
    private function drawPillText(dc as Dc, x as Number, y as Number, font as Graphics.FontType, text as String,
            color as Number, ph as Number) as Void {
        var tw = dc.getTextWidthInPixels(text, font);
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
        var tw = dc.getTextWidthInPixels(_dateStr, Graphics.FONT_SMALL);
        _dateX = _dateRight - tw;
        var bx = _dateRight - tw / 2 - 11;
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

    private function handPoly(s as Float, c as Float, h as Float, length as Number, tail as Number) as Array<[Numeric, Numeric]> {
        var local = [
            [-h, -tail],
            [h, -tail],
            [h, length - h * 2],
            [0, length],
            [-h, length - h * 2]
        ];
        var pts = [] as Array<[Numeric, Numeric]>;
        for (var i = 0; i < local.size(); i++) {
            var lx = local[i][0];
            var ly = local[i][1];
            pts.add([_cx + ly * s + lx * c, _cy - ly * c + lx * s]);
        }
        return pts;
    }
}
