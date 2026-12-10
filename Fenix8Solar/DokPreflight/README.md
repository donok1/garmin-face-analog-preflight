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
  h:mm above 1 h, m:ss in the last 5 minutes), UNTIL below it; after STD
  +minutes (+h:mm) and SINCE. Level with the date, drawn above the hands
  like the UTC time.
- **Bottom:** previous step (grey) above the next step (main). Short step
  names from A320_timeline.csv (column 3), and the next step's local time
  (hh:mmLT).
- **Top left:** STD, and below it the minutes to STD (T-42; h:mm from
  2 h; hidden after STD, when the big counter shows +N in green).
- All times are **UTC**, like the UTC clock top right.

## Setting the STD (UTC)

- **On the watch:** face settings > STD time (UTC) > hour > minute (5-minute
  steps). "Clear STD" removes it.
- **Garmin Connect app:** STD as HHMM UTC (any minute).

## Timeline

`source/PreflightPlan.mc`, `OFFSETS` and `NAMES` (from A320_timeline.csv).

## Build

    monkeyc -d fenix8solar47mm -f monkey.jungle -y <developer_key> -r -o bin/DokPreflight-v1.4.prg

Fonts: `../tools/make_fonts.py <RobotoCondensed-Regular.ttf> resources/fonts preflight`
