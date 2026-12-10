#!/usr/bin/env python3
"""Local test server for Dok Preflight (same interface as SERVER_API.md).

The Connect IQ simulator allows plain http to 127.0.0.1, so this needs no
certificate. The face's default ServerUrl / ApiToken point here.

    python3 std_server.py                 # STD = now + 70 min, LX1234 LSGG
    python3 std_server.py --in 150        # STD = now + 150 min
    python3 std_server.py --none          # {"std": null}
    python3 std_server.py --status 401    # always answer 401

While it runs, change the answer without restarting (from the same Mac):

    curl "http://127.0.0.1:8765/control?in=30&flt=LX99&dest=EGLL"
    curl "http://127.0.0.1:8765/control?none=1"
    curl "http://127.0.0.1:8765/control?status=500"
"""

import argparse
import json
import time
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
from urllib.parse import parse_qs, urlparse

STATE = {"std": None, "flt": "LX1234", "dest": "LSGG", "status": 200, "token": "dev-token"}


class Handler(BaseHTTPRequestHandler):
    def _send(self, code, body=None):
        data = b"" if body is None else json.dumps(body, separators=(",", ":")).encode()
        self.send_response(code)
        self.send_header("Content-Type", "application/json")
        self.send_header("Content-Length", str(len(data)))
        self.send_header("Cache-Control", "no-store")
        self.end_headers()
        self.wfile.write(data)

    def do_GET(self):
        url = urlparse(self.path)
        if url.path == "/control":
            q = {k: v[0] for k, v in parse_qs(url.query).items()}
            if "in" in q:
                STATE["std"] = int(time.time()) + int(q["in"]) * 60
            if q.get("none"):
                STATE["std"] = None
            for k in ("flt", "dest"):
                if k in q:
                    STATE[k] = q[k]
            if "status" in q:
                STATE["status"] = int(q["status"])
            return self._send(200, STATE)

        if url.path != "/next-std":
            return self._send(404, {"error": "not_found"})
        if self.headers.get("Authorization") != "Bearer " + STATE["token"]:
            return self._send(401, {"error": "unauthorized"})
        if STATE["status"] != 200:
            return self._send(STATE["status"], {"error": "test"})
        if STATE["std"] is None:
            return self._send(200, {"std": None})
        return self._send(200, {"std": STATE["std"], "flt": STATE["flt"], "dest": STATE["dest"]})


def main():
    p = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    p.add_argument("--in", dest="mins", type=int, default=70, help="STD in N minutes (default 70)")
    p.add_argument("--none", action="store_true", help='answer {"std": null}')
    p.add_argument("--status", type=int, default=200, help="HTTP status to answer")
    p.add_argument("--flt", default="LX1234")
    p.add_argument("--dest", default="LSGG")
    p.add_argument("--token", default="dev-token")
    p.add_argument("--port", type=int, default=8765)
    a = p.parse_args()
    STATE.update(std=None if a.none else int(time.time()) + a.mins * 60,
                 flt=a.flt, dest=a.dest, status=a.status, token=a.token)
    print(f"Dok Preflight test server on http://127.0.0.1:{a.port}/next-std  {STATE}")
    ThreadingHTTPServer(("127.0.0.1", a.port), Handler).serve_forever()


if __name__ == "__main__":
    main()
