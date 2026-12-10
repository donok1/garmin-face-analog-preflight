# Dok Preflight — server interface ("next STD")

This is the API your server must provide so the Dok Preflight watch face can
fetch the next flight on its own. It has one endpoint: a GET request that
returns small JSON.

## How the watch uses it

- The face asks for the next flight **once, when you select the face**. You
  can ask again with **face settings > Fetch STD now**. Nothing is fetched
  periodically.
- The request is made by the **Garmin Connect app on your phone**, over
  Bluetooth from the watch. The phone needs internet access and the app must
  be running (it may run in the background).
- The answer arrives within a few seconds. If a background request ran less
  than 5 minutes earlier, the system waits until those 5 minutes are up
  (Connect IQ minimum).

## Endpoint

```
GET <ServerUrl>
Authorization: Bearer <ApiToken>
Accept: application/json
```

- `ServerUrl`: the full URL you choose, e.g.
  `https://api.example.net/garmin/next-std`. Any path works; it is
  compiled into the face.
- `ApiToken`: a secret you choose, also compiled into the face (see
  Security). It is sent as `Authorization: Bearer <ApiToken>`.
- No request body, no query parameters, no cookies.
- Don't rely on the `User-Agent` header: it is set by the phone app and
  differs between iOS and Android.

## Response

**HTTP 200**, `Content-Type: application/json`, body under 1 KB:

```json
{"std": 1765380300, "flt": "LX1234", "dest": "LSGG"}
```

| Field  | Type                  | Required | Meaning |
|--------|-----------------------|----------|---------|
| `std`  | integer or `null`     | yes      | Scheduled time of departure (off-blocks), **Unix epoch seconds, UTC**. `null` = no upcoming flight. |
| `flt`  | string                | no       | Flight number as you want it shown, e.g. `LX1234`. Up to 8 characters; longer is cut, lower case is made upper case. |
| `dest` | string                | no       | Destination ICAO code, e.g. `LSGG`. |

- `std` must be a JSON **number**, not a string, and not ISO 8601. Seconds,
  not milliseconds.
- Extra fields are ignored, so you can add your own.
- `flt` and `dest` may be missing or `""`. The face then shows only what is
  there.
- No flight: `{"std": null}` with status 200. Don't use 404 for this, it
  counts as an error.

### Which flight to return

Return **the first flight whose STD is later than "now minus 5 hours"**
(compare in UTC):

```
next = min(f for f in flights if f.std > now - 5*3600, key=std)
```

The face keeps counting up after departure for 5 hours ("+1:25 SINCE"), so
the flight you are on stays the answer until 5 h after its STD. After that
the next one is returned.

Examples, with flights at 06:10Z (LX1234 → LSGG) and 14:35Z (LX1235 → LSZH)
the same day:

| Request at (UTC) | Answer |
|------------------|--------|
| 04:30            | 06:10Z, LX1234, LSGG (briefing at 05:10Z) |
| 07:00            | 06:10Z, LX1234 (departed 50 min ago, still the current flight) |
| 11:30            | 14:35Z, LX1235, LSZH (06:10Z + 5 h has passed) |
| 20:00            | the next day's first flight, or `{"std": null}` if none |

If a flight is delayed, return the **new** STD; it is the time the face
counts down to. Select Fetch STD now on the watch to pick up the change.

### Errors

| Status | When |
|--------|------|
| 401    | Missing or wrong token. |
| 5xx    | Your server can't answer (calendar unreachable, etc.). |

Any status other than 200, a body that isn't JSON, or a `std` that isn't a
number counts as an error. The face then shows a grey **?** next to "STD" and
keeps the flight it had. A pending request shows a grey **..**; if no answer
comes within 10 minutes it turns into **?**.

## Transport requirements

The phone apps enforce these, iOS especially. A request that breaks one of
them fails before it reaches your server, and the face only shows **?**.

- **HTTPS only.** Plain `http://` is refused (only the simulator allows
  it).
- **A certificate from a public CA** (Let's Encrypt is fine), not expired,
  matching the host name. Self-signed and private-CA certificates are
  refused.
- **The full certificate chain** sent by the server (fullchain.pem with
  Let's Encrypt). A missing intermediate works in browsers but fails on
  phones.
- **TLS 1.2 or later.**
- **A DNS name**, not an IP address.
- **No redirects.** Answer the URL directly, without a 301/302 (for
  example from http to https, or for a missing trailing slash).
- **Respond within ~10 s.**
- Reachable from the internet (the phone may be on mobile data), or at
  least from the networks your phone uses.

## Security

- Use a long random token (32+ characters), e.g.
  `python3 -c "import secrets; print(secrets.token_urlsafe(32))"`.
- The token is compiled into the face. To change it, change it on the
  server and in `source/ServerConfig.mc`, rebuild and sideload
  the face.
- Compare the token in constant time (`hmac.compare_digest`).
- The answer only holds a time, a flight number and an airport: keep it
  that way, without crew lists, names or the like.
- Consider rate limiting the endpoint (the watch asks at most a few times
  a day).

## Testing your server

```bash
curl -i -H "Authorization: Bearer YOUR_TOKEN" https://api.example.net/garmin/next-std
```

You should see `HTTP/2 200` (or `HTTP/1.1 200`),
`content-type: application/json`, and a body like
`{"std":1765380300,"flt":"LX1234","dest":"LSGG"}`.

Check the STD: `date -u -r 1765380300` (macOS) or `date -u -d @1765380300`
(Linux) must print the departure time in UTC.

Check the certificate chain: `openssl s_client -connect api.example.net:443
-servername api.example.net </dev/null | grep -E "Verify return code"` must
say `0 (ok)`.

## Reference implementation (Python, standard library)

A template to adapt: replace `load_flights()` with your calendar lookup.
Run it behind your HTTPS reverse proxy (nginx, Caddy, …), which handles
the certificate.

```python
#!/usr/bin/env python3
import hmac, json, os, time
from datetime import datetime, timezone
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer

TOKEN = os.environ["DOK_TOKEN"]     # the ApiToken compiled into the face
POST = 5 * 3600                     # keep the current flight 5 h after STD

def load_flights():
    """Return [(std_epoch_utc, "LX1234", "LSGG"), ...] from your calendar."""
    def utc(s):  # "2026-12-10T14:35Z"
        return int(datetime.strptime(s, "%Y-%m-%dT%H:%MZ")
                   .replace(tzinfo=timezone.utc).timestamp())
    return [(utc("2026-12-10T06:10Z"), "LX1234", "LSGG"),
            (utc("2026-12-10T14:35Z"), "LX1235", "LSZH")]

def next_flight(now):
    ahead = [f for f in load_flights() if f[0] > now - POST]
    return min(ahead, default=None)

class Handler(BaseHTTPRequestHandler):
    def send_json(self, code, body):
        data = json.dumps(body, separators=(",", ":")).encode()
        self.send_response(code)
        self.send_header("Content-Type", "application/json")
        self.send_header("Content-Length", str(len(data)))
        self.send_header("Cache-Control", "no-store")
        self.end_headers()
        self.wfile.write(data)

    def do_GET(self):
        if self.path != "/garmin/next-std":
            return self.send_json(404, {"error": "not_found"})
        auth = self.headers.get("Authorization", "")
        if not hmac.compare_digest(auth, "Bearer " + TOKEN):
            return self.send_json(401, {"error": "unauthorized"})
        try:
            f = next_flight(int(time.time()))
        except Exception:
            return self.send_json(503, {"error": "calendar_unavailable"})
        if f is None:
            return self.send_json(200, {"std": None})
        std, flt, dest = f
        return self.send_json(200, {"std": std, "flt": flt, "dest": dest})

ThreadingHTTPServer(("127.0.0.1", 8080), Handler).serve_forever()
```

Example nginx location in front of it:

```nginx
location = /garmin/next-std {
    proxy_pass http://127.0.0.1:8080;
}
```

## Configuring the face

In `Fenix8Solar/DokPreflight/source/ServerConfig.mc` (git-ignored, as it
holds the token; copy `ServerConfig.mc.example` to start):

```
module ServerConfig {
    const URL = "https://api.example.net/garmin/next-std";
    const TOKEN = "YOUR_TOKEN";
}
```

Then rebuild the release and sideload it (see README.md). They are compiled
in, not app settings: a sideloaded face can't be configured from the Garmin
Connect app, and a stored setting would survive an update.
