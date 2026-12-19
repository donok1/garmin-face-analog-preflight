# Dok Pilot

Dok Analog and Dok Preflight in one watch face for the fēnix 8 Solar 47mm.
Hands, UTC (top right) and the date with the battery (3 o'clock) are always
there; the rest of the face is one of two layouts.

## Version 1.8

Analog layout: the next briefing (local time, destination, date) at the
bottom right, and the alarm bell beside the battery. The battery is now above
the date, in both layouts. Rings with a
goal (steps, floors, intensity minutes) keep completed sectors lit; once the
goal is reached the ring is a single arc in the accent colour, no pointer.

## Version 1.7

Same appearance as v1.0. Fewer server requests and background runs: a failed
fetch is retried when the phone comes back rather than at every face start,
and the 03:00 run is not started on nights when it would have nothing to do.

## Layouts

- **Analog** (as Dok Analog v1.6): dial ticks, three data rings on the left,
  next briefing at the bottom right, alarm bell (with the number of alarms,
  from 2) beside the battery. The briefing block shows the local time
  of STD - 60 min, the destination, and the date unless it is tomorrow. It
  stays until STD, passes below the hands, is empty without an STD, and has
  no destination when the STD was set by hand. Ring defaults:
  **heart rate** (top), **next sunrise/sunset** (middle), **steps** (bottom).
  Each ring can show any of: Body Battery, steps, sunrise/sunset, heart rate, stress, floors, intensity minutes,
  calories, watch battery, solar intensity, recovery time, altitude,
  temperature. Tap a ring to open its native screen.
- **Preflight** (as Dok Preflight v1.6): the rim is the 60-minute briefing
  timeline to STD (UTC), STD and T- top left, countdown to the next step at
  9 o'clock (m:ss in 10 s steps in the last 5 minutes while the watch is
  awake), previous / next step and its local time at the bottom. See the
  [Dok Preflight README](../DokPreflight/README.md) for how to read it.

**Layout setting:** Auto (default) shows Preflight from **STD − 2 h** (when
the rim pointer starts moving, 1 h before briefing) to **STD + 1 h**, Analog
otherwise. It can also be set to always Analog or always Preflight.

## Getting the STD

Same server interface as Dok Preflight ([SERVER_API.md](../DokPreflight/SERVER_API.md)),
plus a nightly check:

Every automatic fetch needs the last answer to be at least 12 hours old and
no request on its way. The STD normally changes at most once a day, so the
face never polls:

| Trigger | Fetches when |
|---|---|
| 03:00 local, background | booked only if the last answer will be stale by then (else the night after); with the phone not connected it ends without a web request |
| Face start (selected, after an activity, a settings sync or a reboot) | the last attempt did not fail, or failed at least 2 h ago |
| Phone connected again (checked once a minute) | the last attempt failed at least 30 min ago |

While the phone is out of reach (e.g. airplane mode for a flight): no
attempts; one when it reconnects. A request with no answer after 10 minutes
counts as failed.
- **Face settings > Fetch STD now** always fetches.
- Next to "STD" (Preflight layout): ".." while waiting, "?" if the last
  fetch failed (the last flight is kept).
- STD by hand: face settings > STD time (UTC), or Garmin Connect (HHMM). The
  last set wins.

## Fetch log

The face writes one line per fetch decision, with the local date and time,
to `GARMIN/Apps/LOGS/DOKPILOT.TXT` on the watch, but only if that file
exists. To turn it on, copy an empty `DOKPILOT.TXT` there (over USB/MTP);
delete it to turn logging off. Example:

    12.12 03:00 bg 03:00: fetching
    12.12 03:00 bg: http 200
    12.12 03:00 answer: ok WK220 SVQ STD 17.12 09:35
    12.12 03:00 booked 13.12 03:00

Lines: `start:` / `phone back:` (fetch, or why not), `request booked`,
`bg:` / `bg 03:00:` (background run: skip, no phone, fetching, HTTP code),
`answer:` (ok with flight and STD, skipped, or error code; -104 = phone not
connected), `booked` (next 03:00 run).

## Battery

Dok Preflight v1.6 rules, for both layouts:

- No per-second code while the watch sleeps (no onPartialUpdate): the face
  wakes once a minute, draws everything into an off-screen copy, and only
  copies it to the screen in between.
- Only the shown layout's data is read: the rings (heart rate, steps, sun,
  ...) are not read while the Preflight layout is up. The flight's
  position is worked out every minute (integer arithmetic) to pick the layout
  and give the Analog layout its next briefing.
- In the Analog layout a wrist turn causes no extra drawing; in Preflight
  only the countdown is drawn over the copy.
- System stats and device settings are read once a minute and shared by
  the rings and the phone-link check.
- Texts, text widths, pointer and hand shapes are rebuilt only when what
  they show changes; dial and rim geometry once at start.
- Background answers are written to storage, and the face redrawn, only
  when something changed.

## Code

| File | What |
| --- | --- |
| `source/PilotView.mc` | the face: once-a-minute data, layout choice, frame copy, hands, UTC, date, battery, alarm |
| `source/AnalogPart.mc` | Analog layout: dial, rings, next briefing |
| `source/FlightPart.mc` | Preflight layout: rim, STD block, steps, countdown |
| `source/PilotDraw.mc` | shared drawing helpers (text, pills, pointers, hands) |
| `source/PreflightPlan.mc` | step timings (`OFFSETS`, `NAMES`) and the Auto window |
| `source/PilotApp.mc`, `PilotService.mc` | fetch at start, 03:00 run, server request |
| `source/PilotSettings.mc` | on-watch settings |

## Build

Put your server's URL and token in `source/ServerConfig.mc` (git-ignored;
copy `source/ServerConfig.mc.example`).

    monkeyc -d fenix8solar47mm -f monkey.jungle -y <developer_key> -r -o bin/DokPilot-v1.8.prg

Own app ID: installs next to Dok Analog and Dok Preflight. Sideload as
`DOKPILOT.PRG`.
