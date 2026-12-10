import Toybox.Lang;

// A320 preflight timeline (A320_timeline.csv) and the STD (UTC) it counts
// down to.
module PreflightPlan {

    // Minutes before STD of each step, latest last. Edit here (keep in sync
    // with NAMES). STD itself must stay the last entry (0).
    const OFFSETS = [60, 50, 45, 40, 30, 27, 25, 15, 9, 5, 0] as Array<Number>;
    // Short step descriptions shown on the face (A320_timeline.csv column 3)
    const NAMES = [
        "BRIEFING",     // Briefing
        "CAB BRIEF",    // Cabin-Briefing + Fuel
        "BUS",          // Bus departure
        "AT A/C",       // At A/C
        "PRELIM LS",    // Prelim Loadsheet
        "PREBOARD",     // Preboarding
        "BOARDING",     // Boarding
        "FUEL END",     // Fuelling End
        "FINAL LS",     // Final Loadsheet
        "APU",          // APU
        "DEP"           // Departure
    ] as Array<String>;

    // The marker starts moving this long before briefing (one lap of the dial)
    const LEAD_SECS = 3600;
    // How long after STD the face keeps counting up from the departure. The
    // next flight (same STD tomorrow) takes over after that, i.e. 19 h
    // before its STD.
    const POST_SECS = 5 * 3600;
    const BRIEFING_SECS = 3600; // briefing is STD - 60 min

    // Dok Pilot "Auto" layout: the preflight layout from when the rim pointer
    // starts moving (1 h before briefing) until 1 h after STD
    const AUTO_BEFORE = BRIEFING_SECS + LEAD_SECS;
    const AUTO_AFTER = 3600;

    const DAY = 86400;

    // HHMM -> seconds after midnight, or null if not a valid time
    function hhmmToSecs(hhmm as Number) as Number? {
        if (hhmm < 0) {
            return null;
        }
        var h = hhmm / 100;
        var m = hhmm % 100;
        if (h > 23 || m > 59) {
            return null;
        }
        return h * 3600 + m * 60;
    }

    // The STD instant (epoch secs) for a UTC time of day. Picks the
    // occurrence in [now - POST, now - POST + 24 h): today's flight until
    // 5 h after it left, then the same time tomorrow.
    function stdFromTimeOfDay(secs as Number, now as Number) as Number {
        var std = now - (now % DAY) + secs;
        while (std < now - POST_SECS) {
            std += DAY;
        }
        while (std >= now - POST_SECS + DAY) {
            std -= DAY;
        }
        return std;
    }
}
