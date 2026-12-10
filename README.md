# Dok watch faces

Connect IQ watch faces for the fēnix 8 Solar 47mm (`fenix8solar47mm`,
260×260 MIP). Both are built for low power: data is read once a minute and
the face is drawn into an off-screen bitmap, so the per-second updates only
copy that bitmap.

| Face | What it is |
| --- | --- |
| [Dok Analog](Fenix8Solar/DokAnalog) | Analog face laid out like the stock fēnix 8 face: three data rings on the left (Body Battery, steps, sun, HR, stress, …, set per ring), UTC top right, date at 3 o'clock, accent colour setting. |
| [Dok Preflight](Fenix8Solar/DokPreflight) | A320 preflight face on the Dok Analog base: the rim is a progress ring of the 60-minute briefing timeline to STD (UTC), with a countdown to the next step. See its [README](Fenix8Solar/DokPreflight/README.md). |
| [Dok Pilot](Fenix8Solar/DokPilot) | Both in one face: Dok Analog normally, Dok Preflight automatically from STD − 2 h to STD + 1 h (or either layout always). Fetches the STD at start and at 03:00 if the last answer is over 12 h old. See its [README](Fenix8Solar/DokPilot/README.md). |

![Dok Analog](docs/screenshots/dokanalog_v1.6_sim_x3.png)
![Dok Preflight](docs/screenshots/preflight_v1.3_departed_x3.png)

## Layout

```
Fenix8Solar/
  DokAnalog/      source, resources, manifest.xml, monkey.jungle
                  side.jungle + manifest-side.xml: side-by-side test build (own app ID)
  DokPreflight/   source, resources, A320_timeline.csv (step timings)
  DokPilot/       both faces in one (AnalogPart + FlightPart, shared view)
  tools/
    make_fonts.py   generates the 1-bit BMFont fonts (needs Pillow + RobotoCondensed TTF)
    mtpput.c        minimal libmtp uploader for sideloading over USB
docs/screenshots/ simulator captures
```

## Build

Needs the Connect IQ SDK and a Java runtime, plus your own developer key
(not in this repo — generate one with the SDK).

```bash
cd Fenix8Solar/DokAnalog
monkeyc -d fenix8solar47mm -f monkey.jungle -y <developer_key> -r -o bin/DokAnalog.prg
```

```bash
cd Fenix8Solar/DokPreflight
monkeyc -d fenix8solar47mm -f monkey.jungle -y <developer_key> -r -o bin/DokPreflight.prg
```

Drop `-r` for a debug build to run in the simulator (`monkeydo bin/<name>.prg fenix8solar47mm`).

## Sideloading

The fēnix 8 does not work with `mtp-sendfile` (PTP error 2002). Build the
uploader and send the `.prg` to `GARMIN/Apps` (find its folder id with
`mtp-folders`):

```bash
cc Fenix8Solar/tools/mtpput.c -o Fenix8Solar/tools/mtpput $(pkg-config --cflags --libs libmtp)
```

```bash
Fenix8Solar/tools/mtpput bin/DokAnalog.prg <GARMIN/Apps id> DOKANALG.PRG
```

If the `.prg` stays in `GARMIN/Apps` after unplugging, the watch did not
install it (large custom maps in `GARMIN/CustomMaps` can block this).
