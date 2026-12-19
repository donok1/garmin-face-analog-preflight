import Toybox.Graphics;
import Toybox.Lang;
import Toybox.Math;
import Toybox.Time;
import Toybox.Time.Gregorian;

// Drawing helpers shared by both layouts (pure functions, no state).
module PilotDraw {

    // Centred text
    function text(dc as Dc, x as Number, y as Number, font as Graphics.FontType, s as String,
            color as Number) as Void {
        dc.setColor(color, Graphics.COLOR_TRANSPARENT);
        dc.drawText(x, y, font, s, Graphics.TEXT_JUSTIFY_CENTER | Graphics.TEXT_JUSTIFY_VCENTER);
    }

    // Text (tw px wide) on a black rounded backing so it stays readable over the hands
    function pill(dc as Dc, x as Number, y as Number, font as Graphics.FontType, s as String,
            color as Number, ph as Number, tw as Number) as Void {
        dc.setColor(Graphics.COLOR_BLACK, Graphics.COLOR_TRANSPARENT);
        dc.fillRoundedRectangle(x - tw / 2 - 3, y - ph / 2, tw + 6, ph, 4);
        dc.setColor(color, Graphics.COLOR_TRANSPARENT);
        dc.drawText(x, y, font, s, Graphics.TEXT_JUSTIFY_CENTER | Graphics.TEXT_JUSTIFY_VCENTER);
    }

    // The first (largest) font in which s fits maxW
    function fitFont(dc as Dc, fonts as Array<Graphics.FontType>, s as String,
            maxW as Number) as Graphics.FontType {
        for (var i = 0; i < fonts.size() - 1; i++) {
            if (dc.getTextWidthInPixels(s, fonts[i]) <= maxW) {
                return fonts[i];
            }
        }
        return fonts[fonts.size() - 1];
    }

    // "HH:MM" of an epoch time (add the UTC offset for local time)
    function hhmm(epoch as Number) as String {
        var s = epoch % 86400;
        return (s / 3600).format("%02d") + ":" + ((s % 3600) / 60).format("%02d");
    }

    // "THU 17" of an epoch time (add the UTC offset for the local day)
    function dayStr(epoch as Number) as String {
        var g = Gregorian.utcInfo(new Time.Moment(epoch), Time.FORMAT_MEDIUM);
        var dow = (g.day_of_week as String).toUpper();
        if (dow.length() > 3) {
            dow = dow.substring(0, 3) as String;
        }
        return dow + " " + (g.day as Number).toString();
    }

    // Rectangle along the radius (sa, -ca) from r1 to r2, half-width hw, about
    // (cx, cy). Corners on pixel edges so odd widths fill exactly that many pixels.
    function tickRect(cx as Number, cy as Number, sa as Float, ca as Float, r1 as Float, r2 as Float,
            hw as Float) as Array<[Numeric, Numeric]> {
        var x = cx + 0.5;
        var y = cy + 0.5;
        return [
            [x + r1 * sa - hw * ca, y - r1 * ca - hw * sa],
            [x + r1 * sa + hw * ca, y - r1 * ca + hw * sa],
            [x + r2 * sa + hw * ca, y - r2 * ca + hw * sa],
            [x + r2 * sa - hw * ca, y - r2 * ca - hw * sa]
        ] as Array<[Numeric, Numeric]>;
    }

    // Gauge pointer (Dok Analog / Analogue 001 style): pentagon along the
    // radial unit (ux, uy) from origin (ox, oy): tip, shoulders, base corners.
    function pentagon(ox as Float, oy as Float, ux as Float, uy as Float, tip as Float, shoulder as Float,
            base as Float, hw as Float) as Array<[Numeric, Numeric]> {
        var tx = -uy;   // tangent
        var ty = ux;
        return [
            [ox + ux * tip, oy + uy * tip],
            [ox + ux * shoulder + tx * hw, oy + uy * shoulder + ty * hw],
            [ox + ux * base + tx * hw, oy + uy * base + ty * hw],
            [ox + ux * base - tx * hw, oy + uy * base - ty * hw],
            [ox + ux * shoulder - tx * hw, oy + uy * shoulder - ty * hw]
        ] as Array<[Numeric, Numeric]>;
    }

    // The same pentagon with every edge pushed out by 1 px: its black outline.
    // The tip edges slope by a = (tip - shoulder) / hw, so the tip moves out
    // k = sqrt(1 + a^2) and the shoulders k - a (k = sqrt 2 at 45 degrees).
    function outline(ox as Float, oy as Float, ux as Float, uy as Float, tip as Float, shoulder as Float,
            base as Float, hw as Float) as Array<[Numeric, Numeric]> {
        var a = (tip - shoulder) / hw;
        var k = Math.sqrt(1.0 + a * a).toFloat();
        return pentagon(ox, oy, ux, uy, tip + k, shoulder + k - a, base - 1.0, hw + 1.0);
    }

    // Hand outline: tail corners, shoulders, tip, rotated by (s, c) about (cx, cy)
    function handPoly(cx as Number, cy as Number, s as Float, c as Float, h as Float, length as Number,
            tail as Number) as Array<[Numeric, Numeric]> {
        var b = length - h * 2;   // shoulders
        return [
            [cx - tail * s - h * c, cy + tail * c - h * s],
            [cx - tail * s + h * c, cy + tail * c + h * s],
            [cx + b * s + h * c, cy - b * c + h * s],
            [cx + length * s, cy - length * c],
            [cx + b * s - h * c, cy - b * c - h * s]
        ] as Array<[Numeric, Numeric]>;
    }
}
