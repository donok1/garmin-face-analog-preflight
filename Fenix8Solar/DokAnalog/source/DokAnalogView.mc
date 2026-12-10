import Toybox.ActivityMonitor;
import Toybox.Application;
import Toybox.Complications;
import Toybox.Graphics;
import Toybox.Lang;
import Toybox.Math;
import Toybox.System;
import Toybox.Time;
import Toybox.Time.Gregorian;
import Toybox.WatchUi;

// Analog watchface for the fenix 8 Solar 47mm (260x260 MIP), laid out like
// the default fenix 8 Solar face: three rings on the left, UTC ring top right,
// date at 3 o'clock, analog hands on top.
//
// Low power (v1.6):
//  - all data is read once per minute and cached;
//  - the whole face (hands included) is drawn once per minute into an
//    off-screen bitmap. Every other onUpdate (each second while the face is
//    awake after a wrist raise) only copies that bitmap to the screen;
//  - nothing is anti-aliased: on the 64-colour MIP panel AA only adds grey
//    fringes, and it costs CPU.
class DokAnalogView extends WatchUi.WatchFace {

    // Accent palette: pure MIP colors (channels 00/55/AA/FF only)
    private const ACCENTS = [
        0xFF5500, // Orange
        0xFF0000, // Red
        0xFFFF00, // Yellow
        0x00FF00, // Green
        0x00FFFF, // Cyan
        0x00AAFF, // Blue
        0xFF00FF  // Magenta
    ] as Array<Number>;

    private const COLOR_TEXT = 0xFFFFFF;
    private const COLOR_LIGHT = 0xAAAAAA;
    private const COLOR_DARK = 0x555555;
    private const COLOR_MINUTE = 0xAAAAAA;

    // Ring geometry
    private const RING_R = 34;   // gauge radius (as on Analogue 001)
    private const RING_PEN = 3;  // gauge thickness

    // Dial ticks. Hour ticks (and the accent tick at 12) are filled
    // rectangles of odd width, so they centre on a pixel column/row and keep
    // square ends at every angle (a thick drawLine gets round, blobby caps).
    private const TICK_W_12 = 5;
    private const TICK_W_HOUR = 3;
    private const TICK_PEN_MIN = 2;

    // Sunrise/sunset is re-read at most this often while unknown (minutes)
    private const SUN_RETRY_MIN = 5;

    private var _accent as Number = 0xFF5500;
    private var _cx as Number = 130;
    private var _cy as Number = 130;
    private var _r as Number = 130;

    // Ring slots: 0 top left, 1 middle left, 2 bottom left (set in onLayout)
    private var _slotX as Array<Number> = [0, 0, 0] as Array<Number>;
    private var _slotY as Array<Number> = [0, 0, 0] as Array<Number>;
    // Data shown in each slot (DokData.* ids), chosen on the watch or phone
    private var _slotType as Array<Number> = [DokData.BODY_BATTERY, DokData.SUN, DokData.STEPS] as Array<Number>;
    private var _utcX as Number = 0;   // UTC (top right)
    private var _utcY as Number = 0;

    // Date at 3 o'clock: "TUE 8" right-aligned at _dateRight; _dateX is its
    // left edge (updated when drawn, used for touch).
    private var _dateRight as Number = 0;
    private var _dateX as Number = 0;

    // 1-bit bitmap fonts (resources/fonts): UTC time and ring values,
    // largest first. System fonts only as a fallback.
    private var _utcFont as Graphics.FontType = Graphics.FONT_TINY;
    private var _valueFonts as Array<Graphics.FontType> = [Graphics.FONT_TINY, Graphics.FONT_XTINY] as Array<Graphics.FontType>;

    // Dial ticks, computed once in onLayout: minute ticks as x1, y1, x2, y2
    // per tick (index = minute), hour ticks as polygons (index = hour, 0 = 12)
    private var _ticks as Array<Number> = [] as Array<Number>;
    private var _hourTicks as Array<Array<[Numeric, Numeric]> > = [] as Array<Array<[Numeric, Numeric]> >;

    // Off-screen frame, redrawn once per minute
    private var _cacheRef as Graphics.BufferedBitmapReference? = null;
    private var _cacheValid as Boolean = false;

    // ---- cached data, refreshed once per minute
    private var _lastMin as Number = -1;
    private var _slotVal as Array<String> = ["--", "--", "--"] as Array<String>;
    private var _slotFrac as Array<Float or Null> = [null, null, null] as Array<Float or Null>;
    // Index into _valueFonts per slot; -1 = measure again (value changed)
    private var _slotFont as Array<Number> = [-1, -1, -1] as Array<Number>;
    private var _sunRise as Number? = null;     // secs since local midnight
    private var _sunSet as Number? = null;
    private var _sunDay as Number = -1;         // day of month the times are for
    private var _sunHour as Number = -1;        // hour they were last read
    private var _sunTry as Number = -SUN_RETRY_MIN; // minute of day of the last attempt
    private var _nextSunEvent as Number? = null;
    private var _nextIsSunrise as Boolean = true;
    private var _sunStr as String = "--:--";
    private var _nowSecs as Number = 0;
    private var _battery as Float = 0.0;
    private var _alarms as Number = 0;
    private var _dateStr as String = "";
    private var _utcStr as String = "";

    function initialize() {
        WatchFace.initialize();
        loadSettings();
    }

    function loadSettings() as Void {
        var idx = 0;
        try {
            var v = Application.Properties.getValue("AccentColor");
            if (v instanceof Number) {
                idx = v;
            }
        } catch (e) {
            idx = 0;
        }
        if (idx < 0 || idx >= ACCENTS.size()) {
            idx = 0;
        }
        _accent = ACCENTS[idx];

        var keys = ["Ring1", "Ring2", "Ring3"] as Array<String>;
        var defaults = [DokData.BODY_BATTERY, DokData.SUN, DokData.STEPS] as Array<Number>;
        for (var i = 0; i < 3; i++) {
            var t = defaults[i];
            try {
                var v = Application.Properties.getValue(keys[i]);
                if (v instanceof Number && v >= 0 && v < DokData.COUNT) {
                    t = v;
                }
            } catch (e) {
            }
            _slotType[i] = t;
            _slotFont[i] = -1;
        }
        _lastMin = -1;    // re-read data for the new selection
        _sunDay = -1;     // and the sun times, if now shown
        _cacheValid = false; // redraw the frame with the new settings
    }

    function onLayout(dc as Dc) as Void {
        _cx = dc.getWidth() / 2;
        _cy = dc.getHeight() / 2;
        _r = _cx;

        // Left rings sit on an arc ~83px from the centre (9 o'clock +/- 55 deg)
        var d = (_r * 0.64).toNumber();
        var dx = (d * 0.574).toNumber();  // cos 55
        var dy = (d * 0.819).toNumber();  // sin 55
        _slotX = [_cx - dx, _cx - d, _cx - dx] as Array<Number>;
        _slotY = [_cy - dy, _cy, _cy + dy] as Array<Number>;
        // UTC keeps its original spot (~88px arc)
        var du = (_r * 0.68).toNumber();
        _utcX = _cx + (du * 0.574).toNumber();
        _utcY = _cy - (du * 0.819).toNumber();
        _dateRight = _cx + _r - 16;
        _dateX = _dateRight - 60;

        layoutTicks();

        _valueFonts = [
            WatchUi.loadResource(Rez.Fonts.Value21) as Graphics.FontType,
            WatchUi.loadResource(Rez.Fonts.Value19) as Graphics.FontType,
            WatchUi.loadResource(Rez.Fonts.Value17) as Graphics.FontType,
            WatchUi.loadResource(Rez.Fonts.Value15) as Graphics.FontType
        ] as Array<Graphics.FontType>;
        _utcFont = WatchUi.loadResource(Rez.Fonts.Utc28) as Graphics.FontType;
        for (var i = 0; i < 3; i++) {
            _slotFont[i] = -1;
        }
        _cacheValid = false;
    }

    function onShow() as Void {
        _lastMin = -1; // force a data refresh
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
            // No graphics memory: draw straight to the screen
            renderFrame(dc, t);
            return;
        }
        if (!_cacheValid) {
            renderFrame(frame.getDc(), t);
            _cacheValid = true;
        }
        dc.drawBitmap(0, 0, frame);
    }

    // The off-screen frame (graphics pool, not app memory), created on first
    // use. Returns null if it can't be had.
    private function getFrame() as Graphics.BufferedBitmap? {
        if (!(Graphics has :createBufferedBitmap)) {
            return null;
        }
        for (var attempt = 0; attempt < 2; attempt++) {
            var ref = _cacheRef;
            if (ref == null) {
                try {
                    // Native colour format, no palette: the system fonts are
                    // anti-aliased and can't be drawn into a paletted bitmap.
                    ref = Graphics.createBufferedBitmap({
                        :width => _cx * 2,
                        :height => _cy * 2
                    });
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
            // Evicted from the graphics pool: its pixels are gone, make a new one
            _cacheRef = null;
        }
        return null;
    }

    private function renderFrame(dc as Dc, t as System.ClockTime) as Void {
        if (dc has :setAntiAlias) {
            dc.setAntiAlias(false);
        }
        dc.setColor(Graphics.COLOR_BLACK, Graphics.COLOR_BLACK);
        dc.clear();

        drawDial(dc);
        for (var i = 0; i < 3; i++) {
            drawSlot(dc, i);
        }
        drawUtcLabel(dc);
        drawDate(dc);
        drawAlarm(dc);

        // Hands
        var minAngle = (t.min / 60.0 * 2 * Math.PI).toFloat();
        var hourAngle = (((t.hour % 12) + t.min / 60.0) / 12.0 * 2 * Math.PI).toFloat();
        drawHand(dc, minAngle, (_r * 0.84).toNumber(), 14, 13, COLOR_MINUTE);
        drawHand(dc, hourAngle, (_r * 0.52).toNumber(), 14, 10, COLOR_TEXT);

        // Hub
        dc.setColor(Graphics.COLOR_BLACK, Graphics.COLOR_TRANSPARENT);
        dc.fillCircle(_cx, _cy, 8);
        dc.setColor(_accent, Graphics.COLOR_TRANSPARENT);
        dc.fillCircle(_cx, _cy, 6);
        dc.setColor(Graphics.COLOR_BLACK, Graphics.COLOR_TRANSPARENT);
        dc.fillCircle(_cx, _cy, 4);

        // UTC time stays readable above the hands
        drawUtcTime(dc);
    }

    // Returns the Complication type under (x, y), or null.
    function hitTest(x as Number, y as Number) as Number? {
        for (var i = 0; i < 3; i++) {
            if (inRing(x, y, _slotX[i], _slotY[i])) {
                return DokData.complicationFor(_slotType[i], _nextIsSunrise);
            }
        }
        if (x > _dateX - 4 && x < _cx + _r && y > _cy - 18 && y < _cy + 32) {
            return Complications.COMPLICATION_TYPE_CALENDAR_EVENTS;
        }
        return null;
    }

    private function inRing(x as Number, y as Number, rx as Number, ry as Number) as Boolean {
        var dx = x - rx;
        var dy = y - ry;
        return dx * dx + dy * dy <= (RING_R + 4) * (RING_R + 4);
    }

    // ---------------------------------------------------------------- data

    private function refreshData(t as System.ClockTime) as Void {
        _nowSecs = t.hour * 3600 + t.min * 60;

        var stats = System.getSystemStats();
        var settings = System.getDeviceSettings();
        _battery = stats.battery;

        // Only the data shown in a slot is read; ActivityMonitor only if needed
        var info = null as ActivityMonitor.Info?;
        var hasSun = false;
        for (var i = 0; i < 3; i++) {
            var type = _slotType[i];
            if (type == DokData.SUN) {
                hasSun = true;
                continue;
            }
            if (info == null && (type == DokData.STEPS || type == DokData.FLOORS
                    || type == DokData.INTENSITY || type == DokData.CALORIES)) {
                info = ActivityMonitor.getInfo();
            }
            readSlot(i, stats, settings, info);
        }

        var alarms = settings.alarmCount;
        _alarms = (alarms != null) ? alarms : 0;

        var now = Time.now();
        var g = Gregorian.info(now, Time.FORMAT_MEDIUM);
        _dateStr = dowText(g.day_of_week as String) + " " + (g.day as Number).toString();

        var u = Gregorian.utcInfo(now, Time.FORMAT_SHORT);
        _utcStr = Lang.format("$1$:$2$", [(u.hour as Number).format("%02d"), (u.min as Number).format("%02d")]);

        if (hasSun) {
            refreshSun(t, g.day as Number, settings.is24Hour);
            for (var i = 0; i < 3; i++) {
                if (_slotType[i] == DokData.SUN) {
                    setSlotVal(i, _sunStr);
                }
            }
        }
    }

    private function setSlotVal(i as Number, text as String) as Void {
        if (!text.equals(_slotVal[i])) {
            _slotVal[i] = text;
            _slotFont[i] = -1;   // width changed: pick the font again
        }
    }

    // Value text and gauge fraction (0..1, or null for no pointer) of a slot
    private function readSlot(i as Number, stats as System.Stats, settings as System.DeviceSettings,
            info as ActivityMonitor.Info?) as Void {
        var type = _slotType[i];
        var val = null as Numeric?;
        var frac = null as Float?;
        var text = null as String?;

        if (type == DokData.BODY_BATTERY) {
            val = numberOrNull(readComplication(Complications.COMPLICATION_TYPE_BODY_BATTERY));
            frac = ratio(val, 100);
        } else if (type == DokData.STEPS) {
            if (info != null) {
                val = info.steps;
                frac = ratio(val, info.stepGoal);
            }
        } else if (type == DokData.HEART_RATE) {
            val = numberOrNull(readComplication(Complications.COMPLICATION_TYPE_HEART_RATE));
            frac = (val != null) ? ratio(val - 40, 140) : null;   // 40..180 bpm
        } else if (type == DokData.STRESS) {
            val = numberOrNull(readComplication(Complications.COMPLICATION_TYPE_STRESS));
            frac = ratio(val, 100);
        } else if (type == DokData.FLOORS) {
            if (info != null && info has :floorsClimbed) {
                val = info.floorsClimbed;
                frac = ratio(val, info.floorsClimbedGoal);
            }
        } else if (type == DokData.INTENSITY) {
            if (info != null && info has :activeMinutesWeek) {
                var am = info.activeMinutesWeek;
                if (am != null) {
                    val = am.total;
                    frac = ratio(val, info.activeMinutesWeekGoal);
                }
            }
        } else if (type == DokData.CALORIES) {
            if (info != null) {
                val = info.calories;       // no goal: value only
            }
        } else if (type == DokData.BATTERY) {
            val = stats.battery.toNumber();
            frac = ratio(val, 100);
        } else if (type == DokData.SOLAR) {
            val = numberOrNull(readComplication(Complications.COMPLICATION_TYPE_SOLAR_INPUT));
            if (val == null && stats has :solarIntensity) {
                val = stats.solarIntensity;
            }
            frac = ratio(val, 100);
        } else if (type == DokData.RECOVERY) {
            var mins = numberOrNull(readComplication(Complications.COMPLICATION_TYPE_RECOVERY_TIME));
            if (mins != null) {
                var h = (mins + 59) / 60;
                text = h.toString() + "h";
                frac = ratio(h, 96);           // gauge up to 4 days
            }
        } else if (type == DokData.ALTITUDE) {
            var m = readComplication(Complications.COMPLICATION_TYPE_ALTITUDE);
            if (m instanceof Number || m instanceof Float || m instanceof Double) {
                var alt = m.toFloat();
                if (settings.elevationUnits == System.UNIT_STATUTE) {
                    alt = alt * 3.28084;
                }
                val = alt.toNumber();
            }
        } else if (type == DokData.TEMPERATURE) {
            var c = readComplication(Complications.COMPLICATION_TYPE_CURRENT_TEMPERATURE);
            if (c instanceof Number || c instanceof Float || c instanceof Double) {
                var deg = c.toFloat();
                if (settings.temperatureUnits == System.UNIT_STATUTE) {
                    deg = deg * 1.8 + 32;
                }
                text = Math.round(deg).toNumber().toString() + "°";
            }
        }

        if (text == null) {
            text = (val != null) ? val.toNumber().toString() : "--";
        }
        setSlotVal(i, text);
        _slotFrac[i] = frac;
    }

    private function numberOrNull(v as Complications.Value or Null) as Number? {
        if (v instanceof Number) {
            return v;
        }
        if (v instanceof Float || v instanceof Double) {
            return v.toNumber();
        }
        return null;
    }

    private function ratio(v as Numeric?, max as Numeric?) as Float? {
        if (v == null || max == null || max <= 0) {
            return null;
        }
        return v.toFloat() / max.toFloat();
    }

    // Sunrise/sunset come from the system (it already knows the location).
    // They are read once per hour (catches travel and the new day); while
    // unknown, retried every SUN_RETRY_MIN minutes. The next event and its
    // text are worked out every minute from the cached times.
    private function refreshSun(t as System.ClockTime, day as Number, is24 as Boolean) as Void {
        var minOfDay = t.hour * 60 + t.min;
        var known = (_sunRise != null && _sunSet != null);
        var stale = (day != _sunDay || t.hour != _sunHour);
        var retry = !known && (minOfDay - _sunTry >= SUN_RETRY_MIN || minOfDay < _sunTry);
        if ((known && stale) || retry) {
            _sunTry = minOfDay;
            var rise = readComplication(Complications.COMPLICATION_TYPE_SUNRISE);
            var set = readComplication(Complications.COMPLICATION_TYPE_SUNSET);
            if (rise instanceof Number && set instanceof Number) {
                _sunRise = rise;
                _sunSet = set;
                _sunDay = day;
                _sunHour = t.hour;
            } else if (day != _sunDay) {
                _sunRise = null;   // yesterday's times are no use today
                _sunSet = null;
            }
        }

        var r = _sunRise;
        var s = _sunSet;
        var next = null as Number?;
        if (r != null && s != null) {
            if (_nowSecs < r) {
                _nextIsSunrise = true;
                next = r;
            } else if (_nowSecs < s) {
                _nextIsSunrise = false;
                next = s;
            } else {
                _nextIsSunrise = true;
                next = r;   // tomorrow's sunrise is within minutes of today's
            }
        }
        _nextSunEvent = next;
        _sunStr = (next != null) ? formatTimeOfDay(next, is24) : "--:--";
    }

    private function readComplication(type as Complications.Type) as Complications.Value or Null {
        try {
            return Complications.getComplication(new Complications.Id(type)).value;
        } catch (e) {
        }
        return null;
    }

    private function formatTimeOfDay(secs as Number, is24 as Boolean) as String {
        var h = (secs / 3600) % 24;
        var m = (secs % 3600) / 60;
        if (!is24) {
            h = h % 12;
            if (h == 0) {
                h = 12;
            }
            return Lang.format("$1$:$2$", [h, m.format("%02d")]);
        }
        return Lang.format("$1$:$2$", [h.format("%02d"), m.format("%02d")]);
    }

    // ---------------------------------------------------------------- dial

    // Tick geometry, once. Minute ticks copy Analogue 001: dark grey, 2 px,
    // 6 px long at the rim. Hour ticks light grey; accent tick at 12.
    private function layoutTicks() as Void {
        var ticks = [] as Array<Number>;
        var hours = [] as Array<Array<[Numeric, Numeric]> >;
        for (var i = 0; i < 60; i++) {
            var a = i / 60.0 * 2 * Math.PI;
            var sa = Math.sin(a);
            var ca = Math.cos(a);
            if (i % 5 == 0) {
                ticks.addAll([0, 0, 0, 0]);   // keeps index = minute
                var inner = (i == 0) ? _r - 11 : _r - 8;
                var hw = ((i == 0) ? TICK_W_12 : TICK_W_HOUR) / 2.0;
                hours.add(tickRect(sa, ca, _r - 0.5, inner - 0.5, hw));
            } else {
                var outer = _r - 1;
                var inner = _r - 7;
                ticks.add(_cx + Math.round(outer * sa).toNumber());
                ticks.add(_cy - Math.round(outer * ca).toNumber());
                ticks.add(_cx + Math.round(inner * sa).toNumber());
                ticks.add(_cy - Math.round(inner * ca).toNumber());
            }
        }
        _ticks = ticks;
        _hourTicks = hours;
    }

    // Rectangle along the radius (sa, -ca) from r1 to r2, half-width hw.
    // Corners sit on pixel edges (centre +/- 0.5) so an odd width fills
    // exactly that many pixel columns on the cardinal ticks.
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

    private function drawDial(dc as Dc) as Void {
        dc.setColor(COLOR_DARK, Graphics.COLOR_TRANSPARENT);
        dc.setPenWidth(TICK_PEN_MIN);
        for (var i = 1; i < 60; i++) {
            if (i % 5 != 0) {
                var k = i * 4;
                dc.drawLine(_ticks[k], _ticks[k + 1], _ticks[k + 2], _ticks[k + 3]);
            }
        }
        dc.setPenWidth(1);
        dc.setColor(COLOR_LIGHT, Graphics.COLOR_TRANSPARENT);
        for (var h = 1; h < 12; h++) {
            dc.fillPolygon(_hourTicks[h]);
        }
        dc.setColor(_accent, Graphics.COLOR_TRANSPARENT);
        dc.fillPolygon(_hourTicks[0]);
    }

    // ---------------------------------------------------------------- rings
    //
    // Gauges copied from the Analogue 001 face: an open arc from 8 o'clock to
    // 4 o'clock made of 5 sectors. The sector holding the current value is
    // light grey, the others dark grey, and an accent pointer marks the value.
    // Value (regular font, light grey) in the middle, icon below it.

    private const ARC_START = 210;  // degrees, 0 = 3 o'clock, counter-clockwise
    private const ARC_SPAN = 240;   // clockwise from ARC_START to 4 o'clock
    private const SECTORS = 5;
    private const SECTOR_GAP = 10;  // degrees between sectors

    // Black disc so the dial ticks don't show through the gauge
    private function clearRing(dc as Dc, x as Number, y as Number) as Void {
        dc.setColor(Graphics.COLOR_BLACK, Graphics.COLOR_TRANSPARENT);
        dc.fillCircle(x, y, RING_R + 5);
    }

    // Angle (degrees) on the arc for a fraction 0..1
    private function arcAngle(fraction as Float) as Float {
        if (fraction < 0.0) {
            fraction = 0.0;
        } else if (fraction > 1.0) {
            fraction = 1.0;
        }
        return ARC_START - ARC_SPAN * fraction;
    }

    // Draws the 5 sectors; the one containing `angle` is light.
    // angle == null: no sector highlighted.
    private function drawSectors(dc as Dc, x as Number, y as Number, angle as Float?) as Void {
        var step = ARC_SPAN / SECTORS;            // 48
        var len = step - SECTOR_GAP + SECTOR_GAP / SECTORS; // 40
        var lit = -1;
        if (angle != null) {
            lit = ((ARC_START - angle) / step).toNumber();
            if (lit > SECTORS - 1) {
                lit = SECTORS - 1;
            }
            if (lit < 0) {
                lit = 0;
            }
        }
        dc.setPenWidth(RING_PEN);
        for (var i = 0; i < SECTORS; i++) {
            var s = ARC_START - i * (len + SECTOR_GAP);
            dc.setColor(i == lit ? COLOR_LIGHT : COLOR_DARK, Graphics.COLOR_TRANSPARENT);
            dc.drawArc(x, y, RING_R, Graphics.ARC_CLOCKWISE, s, s - len);
        }
        dc.setPenWidth(1);
    }

    // Marker copied from Analogue 001: a small accent pentagon inside the
    // arc, tip pointing outward and reaching the arc's outer edge, with a
    // 1 px black outline that cuts it out of the arc.
    private function drawPointer(dc as Dc, x as Number, y as Number, angle as Float) as Void {
        var rad = Math.toRadians(angle);
        var ux = Math.cos(rad).toFloat();   // radial unit (screen coords)
        var uy = -Math.sin(rad).toFloat();
        var tx = -uy;                       // tangent
        var ty = ux;
        var tip = RING_R + 1.5;             // outer edge of the 3 px arc
        var m = markerPoly(x, y, ux, uy, tx, ty, tip, tip - 4.5, RING_R - 9, 4.6);
        // Outline: the marker grown by 1 px in every direction (the convex
        // hull of its corners moved by +/-1 px), filled once in black.
        dc.setColor(Graphics.COLOR_BLACK, Graphics.COLOR_TRANSPARENT);
        dc.fillPolygon(grow1(m));
        dc.setColor(_accent, Graphics.COLOR_TRANSPARENT);
        dc.fillPolygon(m);
    }

    // Convex hull (monotone chain) of every corner of p moved by (+/-1, +/-1):
    // the outline shape of a convex polygon expanded by one pixel.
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
        // Insertion sort by x, then y (20 points)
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
                    var cross = (b[0] - a[0]) * (q[1] - a[1]) - (b[1] - a[1]) * (q[0] - a[0]);
                    if (cross > 0) {
                        break;
                    }
                    hull = hull.slice(0, hull.size() - 1);
                }
                hull.add(q);
            }
            hull = hull.slice(0, hull.size() - 1);   // last point starts the other chain
        }
        return hull;
    }

    private function markerPoly(x as Number, y as Number, ux as Float, uy as Float, tx as Float, ty as Float,
            tip as Float, shoulder as Float, base as Numeric, hw as Float) as Array<[Numeric, Numeric]> {
        return [
            [x + ux * tip, y + uy * tip],
            [x + ux * shoulder + tx * hw, y + uy * shoulder + ty * hw],
            [x + ux * base + tx * hw, y + uy * base + ty * hw],
            [x + ux * base - tx * hw, y + uy * base - ty * hw],
            [x + ux * shoulder - tx * hw, y + uy * shoulder - ty * hw]
        ] as Array<[Numeric, Numeric]>;
    }

    // Value in the largest font that fits inside the ring. The choice is
    // remembered per slot until the value text changes.
    private function drawRingValue(dc as Dc, i as Number, x as Number, y as Number) as Void {
        var value = _slotVal[i];
        var idx = _slotFont[i];
        if (idx < 0 || idx >= _valueFonts.size()) {
            var maxW = (RING_R - 8) * 2;
            idx = _valueFonts.size() - 1;
            for (var k = 0; k < _valueFonts.size(); k++) {
                if (dc.getTextWidthInPixels(value, _valueFonts[k]) <= maxW) {
                    idx = k;
                    break;
                }
            }
            _slotFont[i] = idx;
        }
        dc.setColor(COLOR_LIGHT, Graphics.COLOR_TRANSPARENT);
        dc.drawText(x, y - 2, _valueFonts[idx], value, Graphics.TEXT_JUSTIFY_CENTER | Graphics.TEXT_JUSTIFY_VCENTER);
    }

    private function drawSlot(dc as Dc, i as Number) as Void {
        var x = _slotX[i];
        var y = _slotY[i];
        var type = _slotType[i];
        clearRing(dc, x, y);
        var a = null as Float?;
        if (type == DokData.SUN) {
            a = sunAngle();
        } else {
            var f = _slotFrac[i];
            a = (f != null) ? arcAngle(f) : null;
        }
        drawSectors(dc, x, y, a);
        if (a != null) {
            drawPointer(dc, x, y, a);
        }
        drawRingValue(dc, i, x, y);
        drawIcon(dc, type, x, y + 16);
    }

    // Sun gauge: the arc is the day (sunrise at 8 o'clock, solar noon at the
    // top, sunset at 4 o'clock). After sunset no pointer and no lit sector.
    private function sunAngle() as Float? {
        var rise = _sunRise;
        var set = _sunSet;
        if (rise != null && set != null && set > rise) {
            var now = _nowSecs;
            if (now >= rise && now < set) {
                return arcAngle((now - rise).toFloat() / (set - rise));
            }
        }
        return null;
    }

    // Small light-grey icon centred at (x, iy) below the value
    private function drawIcon(dc as Dc, type as Number, x as Number, iy as Number) as Void {
        dc.setColor(COLOR_LIGHT, Graphics.COLOR_TRANSPARENT);
        if (type == DokData.BODY_BATTERY) {
            // battery with a bolt
            dc.drawRectangle(x - 9, iy - 5, 16, 10);
            dc.fillRectangle(x + 7, iy - 2, 2, 4);
            dc.fillPolygon([[x, iy - 4], [x - 4, iy + 1], [x - 1, iy + 1], [x - 2, iy + 4], [x + 3, iy - 1], [x, iy - 1]]);
        } else if (type == DokData.STEPS) {
            // footprints
            dc.fillEllipse(x - 4, iy - 1, 3, 5);
            dc.fillCircle(x - 4, iy + 6, 2);
            dc.fillEllipse(x + 4, iy - 3, 3, 5);
            dc.fillCircle(x + 4, iy + 4, 2);
        } else if (type == DokData.SUN) {
            // half sun on the horizon with an up/down arrow
            iy -= 3;
            dc.setPenWidth(2);
            dc.drawLine(x - 13, iy + 4, x + 7, iy + 4);
            dc.setPenWidth(1);
            dc.fillCircle(x - 3, iy + 4, 6);
            dc.setColor(Graphics.COLOR_BLACK, Graphics.COLOR_TRANSPARENT);
            dc.fillRectangle(x - 10, iy + 5, 15, 7);
            dc.setColor(COLOR_LIGHT, Graphics.COLOR_TRANSPARENT);
            var ax = x + 12;
            dc.setPenWidth(2);
            dc.drawLine(ax, iy - 4, ax, iy + 6);
            dc.setPenWidth(1);
            if (_nextIsSunrise) {
                dc.fillPolygon([[ax - 4, iy - 2], [ax + 4, iy - 2], [ax, iy - 7]]);
            } else {
                dc.fillPolygon([[ax - 4, iy + 4], [ax + 4, iy + 4], [ax, iy + 9]]);
            }
        } else if (type == DokData.HEART_RATE) {
            dc.fillCircle(x - 3, iy - 2, 3);
            dc.fillCircle(x + 3, iy - 2, 3);
            dc.fillPolygon([[x - 6, iy - 1], [x + 6, iy - 1], [x, iy + 6]]);
        } else if (type == DokData.STRESS) {
            dc.setPenWidth(2);
            dc.drawLine(x - 8, iy + 3, x - 4, iy - 3);
            dc.drawLine(x - 4, iy - 3, x, iy + 3);
            dc.drawLine(x, iy + 3, x + 4, iy - 3);
            dc.drawLine(x + 4, iy - 3, x + 8, iy + 3);
            dc.setPenWidth(1);
        } else if (type == DokData.FLOORS) {
            dc.fillPolygon([[x - 8, iy + 6], [x - 8, iy + 2], [x - 3, iy + 2], [x - 3, iy - 2],
                [x + 2, iy - 2], [x + 2, iy - 6], [x + 8, iy - 6], [x + 8, iy + 6]]);
        } else if (type == DokData.INTENSITY) {
            dc.fillPolygon([[x + 2, iy - 7], [x - 5, iy + 1], [x - 1, iy + 1], [x - 3, iy + 7], [x + 5, iy - 1], [x + 1, iy - 1]]);
        } else if (type == DokData.CALORIES) {
            dc.fillCircle(x, iy + 2, 5);
            dc.fillPolygon([[x - 5, iy + 1], [x + 5, iy + 1], [x + 1, iy - 8]]);
            dc.setColor(Graphics.COLOR_BLACK, Graphics.COLOR_TRANSPARENT);
            dc.fillCircle(x, iy + 4, 2);
        } else if (type == DokData.BATTERY) {
            dc.drawRectangle(x - 9, iy - 5, 16, 10);
            dc.fillRectangle(x + 7, iy - 2, 2, 4);
            var w = (_battery / 100.0 * 12).toNumber();
            if (w > 0) {
                dc.fillRectangle(x - 7, iy - 3, (w > 12) ? 12 : w, 6);
            }
        } else if (type == DokData.SOLAR) {
            dc.fillCircle(x, iy, 3);
            dc.setPenWidth(2);
            for (var k = 0; k < 8; k++) {
                var r = Math.toRadians(k * 45);
                var c = Math.cos(r);
                var sn = Math.sin(r);
                dc.drawLine(x + (c * 5).toNumber(), iy + (sn * 5).toNumber(),
                            x + (c * 8).toNumber(), iy + (sn * 8).toNumber());
            }
            dc.setPenWidth(1);
        } else if (type == DokData.RECOVERY) {
            dc.fillPolygon([[x - 5, iy - 6], [x + 5, iy - 6], [x, iy]]);
            dc.fillPolygon([[x, iy], [x + 5, iy + 6], [x - 5, iy + 6]]);
        } else if (type == DokData.ALTITUDE) {
            dc.fillPolygon([[x - 9, iy + 6], [x - 3, iy - 3], [x, iy + 1], [x + 3, iy - 6], [x + 9, iy + 6]]);
        } else if (type == DokData.TEMPERATURE) {
            dc.setPenWidth(3);
            dc.drawLine(x, iy - 6, x, iy + 2);
            dc.setPenWidth(1);
            dc.fillCircle(x, iy + 4, 3);
        }
    }

    // UTC: no ring. Label drawn below the hands, time on top of them.
    private function drawUtcLabel(dc as Dc) as Void {
        dc.setColor(_accent, Graphics.COLOR_TRANSPARENT);
        dc.drawText(_utcX, _utcY - 13, Graphics.FONT_XTINY, "UTC",
            Graphics.TEXT_JUSTIFY_CENTER | Graphics.TEXT_JUSTIFY_VCENTER);
    }

    private function drawUtcTime(dc as Dc) as Void {
        var y = _utcY + 9;
        var tw = dc.getTextWidthInPixels(_utcStr, _utcFont);
        var ph = 26;
        dc.setColor(Graphics.COLOR_BLACK, Graphics.COLOR_TRANSPARENT);
        dc.fillRoundedRectangle(_utcX - tw / 2 - 3, y - ph / 2, tw + 6, ph, 4);
        dc.setColor(COLOR_TEXT, Graphics.COLOR_TRANSPARENT);
        dc.drawText(_utcX, y, _utcFont, _utcStr,
            Graphics.TEXT_JUSTIFY_CENTER | Graphics.TEXT_JUSTIFY_VCENTER);
    }

    // ---------------------------------------------------------------- date, alarm

    private function dowText(dow as String) as String {
        dow = dow.toUpper();
        if (dow.length() > 3) {
            dow = dow.substring(0, 3) as String;
        }
        return dow;
    }

    private function drawDate(dc as Dc) as Void {
        // Dynamic width, right-aligned; battery icon centred below the text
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

    // Small bell in the lower right, only when an alarm is set
    private function drawAlarm(dc as Dc) as Void {
        if (_alarms <= 0) {
            return;
        }
        var bx = _cx + 52;
        var by = _cy + 60;
        dc.setColor(_accent, Graphics.COLOR_TRANSPARENT);
        dc.fillCircle(bx, by - 3, 5);
        dc.fillPolygon([[bx - 5, by - 3], [bx + 5, by - 3], [bx + 8, by + 5], [bx - 8, by + 5]]);
        dc.fillCircle(bx, by + 7, 2);
        if (_alarms > 1) {
            dc.setColor(COLOR_TEXT, Graphics.COLOR_TRANSPARENT);
            dc.drawText(bx + 12, by + 1, Graphics.FONT_XTINY, _alarms.toString(),
                Graphics.TEXT_JUSTIFY_LEFT | Graphics.TEXT_JUSTIFY_VCENTER);
        }
    }

    // ---------------------------------------------------------------- hands

    // Straight hand (rectangle + triangular tip) with a black halo.
    // angle: radians clockwise from 12 o'clock.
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
