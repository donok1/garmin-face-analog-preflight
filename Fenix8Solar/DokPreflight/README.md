# Dok Preflight

Watch face for the A320 preflight, fenix 8 Solar 47mm. Hands, date and UTC as
Dok Analog v1.6; the rest of the face follows the briefing timeline.

## Reading it

- **Rim:** a progress ring of the 60-minute preflight, **STD at 12 o'clock**
  (accent tick). One sector per period between two steps, like the Dok
  Analog gauges: the gaps are the steps, the current period is lit, and an
  accent pointer moves round. Briefing (STD-60) is also at 12, so the pointer
  does one lap counting down to briefing, then one lap through the steps to
  STD. More than 1 h before briefing it waits at 12 (grey). After STD it
  turns green and carries on past 12 for one lap. The face counts up from
  STD for 5 h, then switches to the next flight (19 h before its STD).
- **9 o'clock:** countdown to the next step in the accent colour (minutes,
  h:mm above 1 h; in the last 5 minutes m:ss in 10-second steps while the
  watch is awake after a wrist turn, whole minutes while it sleeps), UNTIL
  below it; after STD
  +minutes (+h:mm) and SINCE. Level with the date, drawn above the hands
  like the UTC time.
- **Bottom:** previous step (grey) above the next step (main). Before
  briefing the grey line shows the fetched flight and destination
  (LX1234 LSGG). Short step
  names from A320_timeline.csv (column 3), and the next step's local time
  (hh:mmLT).
- **Top left:** STD, and below it the minutes to STD (T-42; h:mm from
  2 h; hidden after STD, when the big counter shows +N in green).
- All times are **UTC**, like the UTC clock top right.

## Getting the STD from your server (v1.5)

- The face fetches the next flight (STD, flight number, destination) from
  your server **once, when the face starts** (when you select it, but also
  after an activity, a settings sync or a reboot), and skips that fetch if
  the last answer is less than 12 hours old or a request is still on its
  way. Face settings > **Fetch STD now** always fetches (useful after a
  delay). Nothing is fetched periodically. A fetched STD is rounded to the
  minute.
- The request goes through the Garmin Connect app on the phone. It runs at
  once, or up to 5 minutes later if a fetch ran in the last 5 minutes
  (Connect IQ minimum).
- Next to "STD": grey **..** while waiting, grey **?** if the fetch failed
  or no answer came within 10 minutes (the last flight is kept).
- The server interface is in [SERVER_API.md](SERVER_API.md). For testing:
  `../tools/std_server.py` (simulator only; turn off Settings > Use Device
  HTTPS Requirements in the simulator, and fire the fetch with
  Simulation > Background Events).
- The last STD set wins: a fetched STD replaces a manual one, and setting
  the STD by hand (or Clear STD) replaces the fetched flight.

## Setting the STD by hand (UTC)

- **On the watch:** face settings > STD time (UTC) > hour > minute (5-minute
  steps). "Clear STD" removes it.
- **Garmin Connect app:** STD as HHMM UTC (any minute); only for a face installed from the Connect IQ Store, not a sideloaded one.

## Battery (v1.6)

- No per-second code while the watch sleeps: the face wakes once a minute,
  draws into an off-screen copy, and m:ss is shown only while the watch is
  awake (it redraws every second then anyway).
- Within a minute only the copy and the counter are drawn; texts, text
  widths, the ring pointer and other shapes are rebuilt only when what they
  show changes.
- Background answers are written to storage, and the face redrawn, only
  when something changed.

## Timeline

`source/PreflightPlan.mc`, `OFFSETS` and `NAMES` (from A320_timeline.csv).

## Build

Before the watch build, put your server's URL and token in
`source/ServerConfig.mc` (git-ignored, as it holds the token; copy
`source/ServerConfig.mc.example` to start). They are compiled in: a
sideloaded face can't be configured from Garmin Connect, and a stored
setting would survive an update.

    monkeyc -d fenix8solar47mm -f monkey.jungle -y <developer_key> -r -o bin/DokPreflight-v1.6.prg

Fonts: `../tools/make_fonts.py <RobotoCondensed-Regular.ttf> resources/fonts preflight`
