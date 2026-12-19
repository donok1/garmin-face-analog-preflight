import Toybox.ActivityMonitor;
import Toybox.Application;
import Toybox.Complications;
import Toybox.Graphics;
import Toybox.Lang;
import Toybox.Math;
import Toybox.System;
import Toybox.WatchUi;

// Analog layout (Dok Analog v1.6), laid out like the default fenix 8 Solar
// face: minute/hour ticks on the rim, three data rings on the left, next
// briefing lower right: its local time, the flight's destination and the
// date (unless it is tomorrow); empty without an STD. Hands, UTC, date,
// battery and alarm bell are drawn by the view.
//
// refresh() runs only while this layout is shown: only the data of the
// three rings is read (ActivityMonitor only if a ring needs it; sunrise/
// sunset once an hour). Ring fonts and pointer shapes are kept until the
// value or angle changes.
class AnalogPart {

    private const COLOR_LIGHT = 0xAAAAAA;
    private const COLOR_DARK = 0x555555;

    private const BR_ROW = 19;   // briefing block: row spacing

    // Ring geometry
    private const RING_R = 34;   // gauge radius (as on Analogue 001)
    private const RING_PEN = 3;  // gauge thickness

    // Dial ticks. Hour ticks (and the accent tick at 12) are filled
    // rectangles of odd width, so they centre on a pixel column/row.
    private const TICK_W_12 = 5;
    private const TICK_W_HOUR = 3;
    private const TICK_PEN_MIN = 2;

    // Sunrise/sunset is re-read at most this often while unknown (minutes)
    private const SUN_RETRY_MIN = 5;

    // Gauges: an open arc from 8 o'clock to 4 o'clock made of 5 sectors
    private const ARC_START = 210;  // degrees, 0 = 3 o'clock, counter-clockwise
    private const ARC_SPAN = 240;   // clockwise from ARC_START to 4 o'clock
    private const SECTORS = 5;
    private const SECTOR_GAP = 10;  // degrees between sectors

    // Default data per ring (top, middle, bottom); any DokData id can be set
    private const DEFAULTS = [DokData.HEART_RATE, DokData.SUN, DokData.STEPS] as Array<Number>;
    private const KEYS = ["Ring1", "Ring2", "Ring3"] as Array<String>;

    private var _accent as Number = 0xFF5500;
    private var _cx as Number = 130;
    private var _cy as Number = 130;
    private var _r as Number = 130;

    // Ring slots: 0 top left, 1 middle left, 2 bottom left
    private var _slotX as Array<Number> = [0, 0, 0] as Array<Number>;
    private var _slotY as Array<Number> = [0, 0, 0] as Array<Number>;
    private var _slotType as Array<Number> = [DokData.HEART_RATE, DokData.SUN, DokData.STEPS] as Array<Number>;

    // 1-bit ring value fonts, largest first
    private var _valueFonts as Array<Graphics.FontType> = [Graphics.FONT_TINY, Graphics.FONT_XTINY] as Array<Graphics.FontType>;

    // Dial ticks, computed once: minute ticks as x1, y1, x2, y2 per tick
    // (index = minute), hour ticks as polygons (index = hour, 0 = 12)
    private var _ticks as Array<Number> = [] as Array<Number>;
    private var _hourTicks as Array<Array<[Numeric, Numeric]> > = [] as Array<Array<[Numeric, Numeric]> >;

    // ---- cached data, refreshed once per minute
    private var _slotVal as Array<String> = ["--", "--", "--"] as Array<String>;
    private var _slotFrac as Array<Float or Null> = [null, null, null] as Array<Float or Null>;
    // Index into _valueFonts per slot; -1 = measure again (value changed)
    private var _slotFont as Array<Number> = [-1, -1, -1] as Array<Number>;
    private var _sunRise as Number? = null;     // secs since local midnight
    private var _sunSet as Number? = null;
    private var _sunDay as Number = -1;         // local day number the times are for
    private var _sunHour as Number = -1;        // hour they were last read
    private var _sunTry as Number = -SUN_RETRY_MIN; // minute of day of the last attempt
    private var _nextIsSunrise as Boolean = true;
    private var _sunStr as String = "--:--";
    private var _nowSecs as Number = 0;
    private var _battery as Float = 0.0;

    // ---- next briefing, lower right ("" = nothing shown)
    private var _brX as Number = 172;
    private var _brY as Number = 182;           // middle row
    private var _dayFont as Graphics.FontType = Graphics.FONT_XTINY;
    private var _brDay as String = "";          // "FRI 18"
    private var _brTime as String = "";         // local time
    private var _brDest as String = "";
    private var _brShowDay as Boolean = false;  // not tomorrow
    private var _brKey as Number? = null;       // local epoch the texts are for

    // ---- gauge pointer shapes per slot, for the angle in _ptrAng
    private var _ptrAng as Array<Float> = [-999.0, -999.0, -999.0] as Array<Float>;
    private var _ptrIn as Array<Array<[Numeric, Numeric]> > = [[], [], []] as Array<Array<[Numeric, Numeric]> >;
    private var _ptrOut as Array<Array<[Numeric, Numeric]> > = [[], [], []] as Array<Array<[Numeric, Numeric]> >;

    function initialize() {
    }

    function loadSettings(accent as Number) as Void {
        _accent = accent;
        for (var i = 0; i < 3; i++) {
            var t = pfGet(KEYS[i], DEFAULTS[i]);
            _slotType[i] = (t >= 0 && t < DokData.COUNT) ? t : DEFAULTS[i];
            _slotFont[i] = -1;
        }
        _sunDay = -1;     // re-read the sun times, if now shown
    }

    function layout(cx as Number, cy as Number, r as Number, brX as Number) as Void {
        _cx = cx;
        _cy = cy;
        _r = r;
        _brX = brX;
        _brY = _cy + 52;
        _dayFont = WatchUi.loadResource(Rez.Fonts.Day18) as Graphics.FontType;
        // Left rings sit on an arc ~83px from the centre (9 o'clock +/- 55 deg)
        var d = (_r * 0.64).toNumber();
        var dx = (d * 0.574).toNumber();  // cos 55
        var dy = (d * 0.819).toNumber();  // sin 55
        _slotX = [_cx - dx, _cx - d, _cx - dx] as Array<Number>;
        _slotY = [_cy - dy, _cy, _cy + dy] as Array<Number>;
        layoutTicks();
        _valueFonts = [
            WatchUi.loadResource(Rez.Fonts.Value21) as Graphics.FontType,
            WatchUi.loadResource(Rez.Fonts.Value19) as Graphics.FontType,
            WatchUi.loadResource(Rez.Fonts.Value17) as Graphics.FontType,
            WatchUi.loadResource(Rez.Fonts.Value15) as Graphics.FontType
        ] as Array<Graphics.FontType>;
        for (var i = 0; i < 3; i++) {
            _slotFont[i] = -1;
            _ptrAng[i] = -999.0;
        }
    }

    // Complication under (x, y) (one of the rings), or null
    function hitTest(x as Number, y as Number) as Number? {
        for (var i = 0; i < 3; i++) {
            var dx = x - _slotX[i];
            var dy = y - _slotY[i];
            if (dx * dx + dy * dy <= (RING_R + 4) * (RING_R + 4)) {
                return DokData.complicationFor(_slotType[i], _nextIsSunrise);
            }
        }
        return null;
    }

    // ---------------------------------------------------------------- data

    // day: local day number (changes at local midnight); stats and device
    // settings are read once a minute by the view and shared
    function refresh(t as System.ClockTime, day as Number, stats as System.Stats,
            settings as System.DeviceSettings) as Void {
        _nowSecs = t.hour * 3600 + t.min * 60;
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

        if (hasSun) {
            refreshSun(t, day, settings.is24Hour);
            for (var i = 0; i < 3; i++) {
                if (_slotType[i] == DokData.SUN) {
                    setSlotVal(i, _sunStr);
                }
            }
        }
    }

    // Next briefing (STD - 60 min) in local time; shown until STD, empty
    // without one. The date is left out when the briefing is tomorrow. Texts
    // are rebuilt only when the briefing or the time zone changes.
    function refreshBriefing(now as Number, tzOff as Number, std as Number?, dest as String) as Void {
        if (std == null || now >= std) {
            _brKey = null;
            return;
        }
        _brDest = dest;
        var local = std - PreflightPlan.BRIEFING_SECS + tzOff;
        _brShowDay = (local / 86400 != (now + tzOff) / 86400 + 1);
        if (local != _brKey) {
            _brKey = local;
            _brDay = PilotDraw.dayStr(local);
            _brTime = PilotDraw.hhmm(local);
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
    // Read once per hour (catches travel and the new day); while unknown,
    // retried every SUN_RETRY_MIN minutes. The next event and its text are
    // worked out every minute from the cached times.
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
            return h.toString() + ":" + m.format("%02d");
        }
        return h.format("%02d") + ":" + m.format("%02d");
    }

    // ---------------------------------------------------------------- frame

    // Below the hands: dial, rings, next briefing
    function drawBelow(dc as Dc) as Void {
        drawDial(dc);
        for (var i = 0; i < 3; i++) {
            drawSlot(dc, i);
        }
        if (_brKey != null) {
            // FONT_XTINY is Roboto Condensed Bold; _dayFont the same size, Regular
            PilotDraw.text(dc, _brX, _brY - BR_ROW, Graphics.FONT_XTINY, _brTime, COLOR_LIGHT);
            PilotDraw.text(dc, _brX, _brY, Graphics.FONT_XTINY, _brDest, _accent);
            if (_brShowDay) {
                PilotDraw.text(dc, _brX, _brY + BR_ROW, _dayFont, _brDay, COLOR_LIGHT);
            }
        }
    }

    // Tick geometry, once. Minute ticks dark grey, 2 px, 6 px long at the
    // rim. Hour ticks light grey; accent tick at 12.
    private function layoutTicks() as Void {
        var ticks = [] as Array<Number>;
        var hours = [] as Array<Array<[Numeric, Numeric]> >;
        for (var i = 0; i < 60; i++) {
            var a = i / 60.0 * 2 * Math.PI;
            var sa = Math.sin(a).toFloat();
            var ca = Math.cos(a).toFloat();
            if (i % 5 == 0) {
                ticks.addAll([0, 0, 0, 0]);   // keeps index = minute
                var inner = (i == 0) ? _r - 11 : _r - 8;
                var hw = ((i == 0) ? TICK_W_12 : TICK_W_HOUR) / 2.0;
                hours.add(PilotDraw.tickRect(_cx, _cy, sa, ca, _r - 0.5, inner - 0.5, hw));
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

    // Angle (degrees) on the arc for a fraction 0..1
    private function arcAngle(fraction as Float) as Float {
        if (fraction < 0.0) {
            fraction = 0.0;
        } else if (fraction > 1.0) {
            fraction = 1.0;
        }
        return ARC_START - ARC_SPAN * fraction;
    }

    private function drawSlot(dc as Dc, i as Number) as Void {
        var x = _slotX[i];
        var y = _slotY[i];
        var type = _slotType[i];
        // Black disc so the dial ticks don't show through the gauge
        dc.setColor(Graphics.COLOR_BLACK, Graphics.COLOR_TRANSPARENT);
        dc.fillCircle(x, y, RING_R + 5);
        var f = _slotFrac[i];
        var goal = hasGoal(type);
        if (goal && f != null && f >= 1.0) {
            drawGoalDone(dc, x, y);
        } else {
            var a = null as Float?;
            if (type == DokData.SUN) {
                a = sunAngle();
            } else if (f != null) {
                a = arcAngle(f);
            }
            drawSectors(dc, x, y, a, goal);
            if (a != null) {
                drawPointer(dc, i, x, y, a);
            }
        }
        drawRingValue(dc, i, x, y);
        drawIcon(dc, type, x, y + 16);
    }

    // Data counted towards a daily or weekly goal
    private function hasGoal(type as Number) as Boolean {
        return type == DokData.STEPS || type == DokData.FLOORS || type == DokData.INTENSITY;
    }

    // Goal reached: one unbroken accent arc, no sectors, no pointer
    private function drawGoalDone(dc as Dc, x as Number, y as Number) as Void {
        dc.setPenWidth(RING_PEN);
        dc.setColor(_accent, Graphics.COLOR_TRANSPARENT);
        dc.drawArc(x, y, RING_R, Graphics.ARC_CLOCKWISE, ARC_START, ARC_START - ARC_SPAN);
        dc.setPenWidth(1);
    }

    // The 5 sectors; the one containing `angle` is light (null: none). With
    // a goal, the completed sectors before it stay light too.
    private function drawSectors(dc as Dc, x as Number, y as Number, angle as Float?,
            goal as Boolean) as Void {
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
            dc.setColor((i == lit || (goal && i < lit)) ? COLOR_LIGHT : COLOR_DARK, Graphics.COLOR_TRANSPARENT);
            dc.drawArc(x, y, RING_R, Graphics.ARC_CLOCKWISE, s, s - len);
        }
        dc.setPenWidth(1);
    }

    // Accent pentagon inside the arc, tip on the arc's outer edge, with a
    // 1 px black outline that cuts it out of the arc. Shapes kept per slot
    // until the angle changes.
    private function drawPointer(dc as Dc, i as Number, x as Number, y as Number, angle as Float) as Void {
        if (angle != _ptrAng[i]) {
            var rad = Math.toRadians(angle);
            var ux = Math.cos(rad).toFloat();   // radial unit (screen coords)
            var uy = -Math.sin(rad).toFloat();
            var tip = RING_R + 1.5;             // outer edge of the 3 px arc
            var base = (RING_R - 9).toFloat();
            _ptrIn[i] = PilotDraw.pentagon(x.toFloat(), y.toFloat(), ux, uy, tip, tip - 4.5, base, 4.6);
            _ptrOut[i] = PilotDraw.outline(x.toFloat(), y.toFloat(), ux, uy, tip, tip - 4.5, base, 4.6);
            _ptrAng[i] = angle;
        }
        dc.setColor(Graphics.COLOR_BLACK, Graphics.COLOR_TRANSPARENT);
        dc.fillPolygon(_ptrOut[i]);
        dc.setColor(_accent, Graphics.COLOR_TRANSPARENT);
        dc.fillPolygon(_ptrIn[i]);
    }

    // Value in the largest font that fits inside the ring, remembered per
    // slot until the value text changes
    private function drawRingValue(dc as Dc, i as Number, x as Number, y as Number) as Void {
        var value = _slotVal[i];
        var idx = _slotFont[i];
        if (idx < 0 || idx >= _valueFonts.size()) {
            var maxW = (RING_R - 8) * 2;
            idx = _valueFonts.size() - 1;
            for (var k = 0; k < _valueFonts.size() - 1; k++) {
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
}
