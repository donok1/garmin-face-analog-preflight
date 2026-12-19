import Toybox.Application;
import Toybox.Complications;
import Toybox.Graphics;
import Toybox.Lang;
import Toybox.Math;
import Toybox.System;
import Toybox.Time;
import Toybox.WatchUi;

// Dok Pilot: Dok Analog and Dok Preflight in one face for the fenix 8 Solar
// 47mm (260x260 MIP). Hands, UTC (top right) and date + battery (3 o'clock)
// are shared; the rest is one of two layouts:
//  - Analog (AnalogPart): dial ticks, three data rings, next briefing, and
//    the alarm bell beside the battery;
//  - Preflight (FlightPart): timeline rim, STD block, countdown, steps.
// Layout setting: Auto (Preflight from STD - 2 h to STD + 1 h, Analog
// otherwise), or always Analog / always Preflight.
//
// Low power (Dok Preflight v1.6 rules, both layouts):
//  - no per-second code at all (no onPartialUpdate);
//  - data once a minute (keyed on the epoch minute); only the shown
//    layout's data is read;
//  - the whole face is drawn once a minute into an off-screen bitmap and
//    only copied to the screen in between; nothing anti-aliased;
//  - in Preflight the countdown is drawn over that copy: whole minutes while
//    the watch sleeps, m:ss in 10-second steps in the last 5 minutes before
//    a step while it is awake (onUpdate runs every second then anyway);
//  - texts, widths and shapes are rebuilt only when what they show changes.
class PilotView extends WatchUi.WatchFace {

    private const ACCENTS = [
        0xFF5500, 0xFF0000, 0xFFFF00, 0x00FF00, 0x00FFFF, 0x00AAFF, 0xFF00FF
    ] as Array<Number>;

    private const COLOR_TEXT = 0xFFFFFF;
    private const COLOR_MINUTE = 0xAAAAAA;

    private const BELL_W = 15;   // alarm bell beside the battery

    // Layout setting (FaceMode)
    private const MODE_AUTO = 0;
    private const MODE_ANALOG = 1;
    private const MODE_PREFLIGHT = 2;

    private var _flight as FlightPart = new FlightPart();
    private var _analog as AnalogPart = new AnalogPart();

    private var _accent as Number = 0xFF5500;
    private var _mode as Number = MODE_AUTO;
    private var _pre as Boolean = false;      // Preflight layout on screen

    private var _cx as Number = 130;
    private var _cy as Number = 130;
    private var _r as Number = 130;
    private var _utcX as Number = 0;
    private var _utcY as Number = 0;
    private var _dateRight as Number = 0;     // per layout (clears the rim pointer)
    private var _dateX as Number = 0;         // left edge of the date (touch)
    private var _timeFont as Graphics.FontType = Graphics.FONT_TINY;

    // Off-screen frame, redrawn once per minute
    private var _cacheRef as Graphics.BufferedBitmapReference? = null;
    private var _cacheValid as Boolean = false;

    // True between onExitSleep and onEnterSleep: onUpdate runs every second
    private var _awake as Boolean = false;

    // ---- cached data, refreshed once per minute
    private var _lastMin as Number = -1;      // epoch minute of the last refresh
    private var _battery as Float = 0.0;
    private var _alarms as Number = 0;
    private var _phone as Boolean? = null;    // phone link at the last refresh
    private var _utcStr as String = "";
    private var _dateStr as String = "";
    private var _dayKey as Number = -1;       // local day number of _dateStr
    private var _dateW as Number = -1;        // -1: measure again

    function initialize() {
        WatchFace.initialize();
        loadSettings();
    }

    function loadSettings() as Void {
        var idx = pfGet("AccentColor", 0);
        if (idx < 0 || idx >= ACCENTS.size()) {
            idx = 0;
        }
        _accent = ACCENTS[idx];
        _mode = pfGet("FaceMode", MODE_AUTO);
        _flight.loadSettings(_accent);
        _analog.loadSettings(_accent);
        _lastMin = -1;
        _cacheValid = false;
    }

    function onLayout(dc as Dc) as Void {
        _cx = dc.getWidth() / 2;
        _cy = dc.getHeight() / 2;
        _r = _cx;
        var du = (_r * 0.68).toNumber();
        _utcX = _cx + (du * 0.574).toNumber();
        _utcY = _cy - (du * 0.819).toNumber();
        _timeFont = WatchUi.loadResource(Rez.Fonts.Utc28) as Graphics.FontType;
        _flight.layout(_cx, _cy, _r, _cx - (du * 0.574).toNumber(), _utcY, _timeFont);   // STD mirrors UTC
        _analog.layout(_cx, _cy, _r, _utcX - 8);
        setDateRight();
        _cacheValid = false;
    }

    // The date sits 8 px further in on the Preflight layout: clears the rim
    // pointer at 3 o'clock
    private function setDateRight() as Void {
        _dateRight = _cx + _r - (_pre ? 24 : 16);
        _dateX = _dateRight - 60;
        _dateW = -1;
    }

    // Wrist turn: onUpdate now runs every second, so the counter can show
    // m:ss. Nothing else on the face changes per second: redraw only in
    // the Preflight layout.
    function onExitSleep() as Void {
        _awake = true;
        if (_pre) {
            WatchUi.requestUpdate();
        }
    }

    // Back to once a minute: replace m:ss by whole minutes at once
    function onEnterSleep() as Void {
        _awake = false;
        if (_pre) {
            WatchUi.requestUpdate();
        }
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
        if (_pre) {
            _flight.drawCountdown(dc, now, _awake);
        }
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
            // Evicted from the graphics pool: its pixels are gone, make a new one
            _cacheRef = null;
        }
        return null;
    }

    // Complication under (x, y): a ring (Analog layout), or the date (calendar)
    function hitTest(x as Number, y as Number) as Number? {
        if (!_pre) {
            var type = _analog.hitTest(x, y);
            if (type != null) {
                return type;
            }
        }
        if (x > _dateX - 4 && x < _cx + _r && y > _cy - 33 && y < _cy + 18) {
            return Complications.COMPLICATION_TYPE_CALENDAR_EVENTS;
        }
        return null;
    }

    // ---------------------------------------------------------------- data

    private function refreshData(now as Number, t as System.ClockTime) as Void {
        var tzOff = t.timeZoneOffset;
        var stats = System.getSystemStats();
        _battery = stats.battery;
        var settings = System.getDeviceSettings();

        // Phone back after being away: retry a failed fetch once (the app
        // decides). Not on the first refresh: the face start has its own rule.
        var phone = settings.phoneConnected;
        if (phone && _phone == false) {
            (Application.getApp() as PilotApp).onPhoneLink();
        }
        _phone = phone;

        // Date: once a day (or when the time zone moves the local day)
        var day = (now + tzOff) / 86400;
        if (day != _dayKey) {
            _dateStr = PilotDraw.dayStr(now + tzOff);
            _dayKey = day;
            _dateW = -1;
        }
        _utcStr = PilotDraw.hhmm(now);

        // The flight's STD picks the layout (Auto) and gives the briefing
        _flight.refresh(now, tzOff);
        var pre = (_mode == MODE_PREFLIGHT);
        if (_mode == MODE_AUTO) {
            var std = _flight.std();
            pre = (std != null && now >= std - PreflightPlan.AUTO_BEFORE
                && now < std + PreflightPlan.AUTO_AFTER);
        }
        if (pre != _pre) {
            _pre = pre;
            setDateRight();
            _flight.resetCounter();
        }

        // The rings, briefing and alarms only while they are shown
        if (!_pre) {
            var alarms = settings.alarmCount;
            _alarms = (alarms != null) ? alarms : 0;
            _analog.refresh(t, day, stats, settings);
            _analog.refreshBriefing(now, tzOff, _flight.std(), _flight.dest());
        }
    }

    // ---------------------------------------------------------------- frame

    private function renderFrame(dc as Dc, t as System.ClockTime) as Void {
        if (dc has :setAntiAlias) {
            dc.setAntiAlias(false);
        }
        dc.setColor(Graphics.COLOR_BLACK, Graphics.COLOR_BLACK);
        dc.clear();

        if (_pre) {
            _flight.drawBelow(dc);
        } else {
            _analog.drawBelow(dc);
        }
        drawDate(dc);
        dc.setColor(_accent, Graphics.COLOR_TRANSPARENT);
        dc.drawText(_utcX, _utcY - 13, Graphics.FONT_XTINY, "UTC",
            Graphics.TEXT_JUSTIFY_CENTER | Graphics.TEXT_JUSTIFY_VCENTER);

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

        // Readable above the hands: UTC time, the counter's label
        PilotDraw.pill(dc, _utcX, _utcY + 9, _timeFont, _utcStr, COLOR_TEXT, 26,
            dc.getTextWidthInPixels(_utcStr, _timeFont));
        if (_pre) {
            _flight.drawAbove(dc);
        }
    }

    // Date "THU 17" right-aligned at _dateRight, battery icon centred above.
    // Analog layout with an alarm set: bell (and the number of alarms, from
    // 2) left of the battery, the group centred above the date.
    private function drawDate(dc as Dc) as Void {
        if (_dateW < 0) {
            _dateW = dc.getTextWidthInPixels(_dateStr, Graphics.FONT_SMALL);
            _dateX = _dateRight - _dateW;
        }
        var bx = _dateRight - _dateW / 2 - 11;
        var by = _cy - 23;
        if (!_pre && _alarms > 0) {
            var num = (_alarms > 1) ? _alarms.toString() : "";
            var numW = (_alarms > 1) ? dc.getTextWidthInPixels(num, Graphics.FONT_XTINY) + 3 : 0;
            var lead = BELL_W + numW + 6;     // bell, number, gap to the battery
            bx += lead / 2;
            var ax = bx - lead;               // left edge of the bell
            drawBell(dc, ax + BELL_W / 2, by);
            if (numW > 0) {
                dc.setColor(COLOR_TEXT, Graphics.COLOR_TRANSPARENT);
                dc.drawText(ax + BELL_W + 3, by, Graphics.FONT_XTINY, num,
                    Graphics.TEXT_JUSTIFY_LEFT | Graphics.TEXT_JUSTIFY_VCENTER);
            }
        }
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

    // Alarm bell, BELL_W wide, as tall as the battery icon, centred at (x, y)
    private function drawBell(dc as Dc, x as Number, y as Number) as Void {
        dc.setColor(_accent, Graphics.COLOR_TRANSPARENT);
        dc.fillCircle(x, y - 2, 4);
        dc.fillPolygon([[x - 4, y - 2], [x + 4, y - 2], [x + 7, y + 4], [x - 7, y + 4]]);
        dc.fillCircle(x, y + 5, 2);
    }

    // Straight hand (rectangle + triangular tip) with a black halo
    private function drawHand(dc as Dc, angle as Float, length as Number, tail as Number, width as Number,
            color as Number) as Void {
        var s = Math.sin(angle).toFloat();
        var c = Math.cos(angle).toFloat();
        var h = width / 2.0;
        dc.setColor(Graphics.COLOR_BLACK, Graphics.COLOR_TRANSPARENT);
        dc.fillPolygon(PilotDraw.handPoly(_cx, _cy, s, c, h + 2, length + 3, tail + 2));
        dc.setColor(color, Graphics.COLOR_TRANSPARENT);
        dc.fillPolygon(PilotDraw.handPoly(_cx, _cy, s, c, h, length, tail));
    }
}
