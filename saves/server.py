#!/usr/bin/env python3
"""Cloud saves for Gridiron Career: one JSON career per save code.

    GET  /api/save/<CODE>   -> the newest save (404 if none)
    PUT  /api/save/<CODE>   -> store it (a JSON career, up to 8 MB)
    POST /api/save/auth/google {"credential": <Google ID token>, "code": <this device's code>}
         -> {"email", "code"}: the save code that belongs to that Google account. The first
         sign-in links the device's code to the account; every sign-in after (any device)
         gets that code back, so the career follows the account. The token is checked with
         Google (aud must be our client id); only the account's id and email are kept.

A save code is three groups of four letters/digits (see scripts/cloud.gd); it is the only key
and nothing about the player is kept. Saves live in DATA (a host folder, so they outlive
redeploys): <CODE>.json is the newest, and the last KEEP versions before it are kept as
<CODE>.<unix time>.json in case a bad save ever overwrites a good one.

Standard library only; nginx in the game's container proxies /api/save/ here.
"""
import glob
import json
import os
import re
import tempfile
import time
import urllib.parse
import urllib.request
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer

DATA = os.environ.get("SAVES_DIR", "/data")
KEEP = 10
MAX = 8 * 1024 * 1024
CLIENT_ID = os.environ.get("GOOGLE_CLIENT_ID", "654629507592-9mbfnndsh18ojvmeusc39uvje7legdjd.apps.googleusercontent.com")
ACCOUNTS = os.path.join(DATA, "accounts.json")
CODE_ONLY = re.compile(r"^[A-Z2-9]{4}-[A-Z2-9]{4}-[A-Z2-9]{4}$")
CODE = re.compile(r"^/api/save/([A-Z2-9]{4}-[A-Z2-9]{4}-[A-Z2-9]{4})$")


class Handler(BaseHTTPRequestHandler):
    server_version = "gridiron-saves/1"

    def _code(self):
        m = CODE.match(self.path.split("?")[0])
        return m.group(1) if m else None

    def _send(self, code, body=b"", ctype="application/json"):
        self.send_response(code)
        self.send_header("Content-Type", ctype)
        self.send_header("Content-Length", str(len(body)))
        self.send_header("Cache-Control", "no-store")
        self.end_headers()
        if body:
            self.wfile.write(body)

    def do_GET(self):
        c = self._code()
        if not c:
            return self._send(400, b'{"error":"bad code"}')
        p = os.path.join(DATA, c + ".json")
        if not os.path.exists(p):
            return self._send(404, b'{"error":"no save"}')
        with open(p, "rb") as f:
            self._send(200, f.read())

    def do_PUT(self):
        c = self._code()
        if not c:
            return self._send(400, b'{"error":"bad code"}')
        n = int(self.headers.get("Content-Length") or 0)
        if n <= 0 or n > MAX:
            return self._send(413, b'{"error":"too big"}')
        body = self.rfile.read(n)
        try:
            d = json.loads(body)
            assert isinstance(d, dict) and "teams" in d
        except Exception:
            return self._send(400, b'{"error":"not a career"}')
        os.makedirs(DATA, exist_ok=True)
        p = os.path.join(DATA, c + ".json")
        # keep the one before as a dated version, and only the last KEEP of those
        if os.path.exists(p):
            os.replace(p, os.path.join(DATA, "%s.%d.json" % (c, int(time.time() * 1000))))
            old = sorted(glob.glob(os.path.join(DATA, c + ".*.json")))
            for q in old[:-KEEP]:
                os.remove(q)
        fd, tmp = tempfile.mkstemp(dir=DATA)
        with os.fdopen(fd, "wb") as f:
            f.write(body)
        os.replace(tmp, p)
        self._send(200, json.dumps({"ok": True, "at": int(time.time())}).encode())

    def do_POST(self):
        if self.path.split("?")[0] != "/api/save/auth/google":
            return self._send(404, b'{"error":"no such thing"}')
        n = int(self.headers.get("Content-Length") or 0)
        if n <= 0 or n > 16384:
            return self._send(400, b'{"error":"bad request"}')
        try:
            req = json.loads(self.rfile.read(n))
            cred = str(req.get("credential", ""))
            dev_code = str(req.get("code", ""))
        except Exception:
            return self._send(400, b'{"error":"bad request"}')
        who = google_identity(cred)
        if who is None:
            return self._send(401, b'{"error":"sign-in not accepted"}')
        sub, email = who
        if not approved(sub):
            return self._send(403, b'{"error":"waiting for the admin\'s approval","need":"approval"}')
        accts = {}
        if os.path.exists(ACCOUNTS):
            with open(ACCOUNTS) as f:
                accts = json.load(f)
        a = accts.get(sub, {})
        if not a.get("code") and CODE_ONLY.match(dev_code):
            a["code"] = dev_code            # the first device to sign in brings its career
        a["email"] = email
        accts[sub] = a
        os.makedirs(DATA, exist_ok=True)
        fd, tmp = tempfile.mkstemp(dir=DATA)
        with os.fdopen(fd, "w") as f:
            json.dump(accts, f)
        os.replace(tmp, ACCOUNTS)
        self._send(200, json.dumps({"email": email, "code": a.get("code", "")}).encode())

    def log_message(self, fmt, *args):
        pass


def approved(sub):
    """Has the admin approved this Google account on Arena? (Arena writes its approved list where this
    container can read it: ARENA_APPROVED. Without the file - Arena not set up - nothing is held back.)"""
    p = os.environ.get("ARENA_APPROVED", "")
    if not p or not os.path.exists(p):
        return True
    try:
        with open(p) as f:
            return sub in json.load(f).get("subs", [])
    except Exception:
        return False


def google_identity(cred):
    """(sub, email) if Google vouches for this ID token and it was issued to our client."""
    if not cred or len(cred) > 4096:
        return None
    try:
        url = "https://oauth2.googleapis.com/tokeninfo?id_token=" + urllib.parse.quote(cred)
        with urllib.request.urlopen(url, timeout=10) as r:
            t = json.loads(r.read())
    except Exception:
        return None
    if t.get("aud") != CLIENT_ID or t.get("iss") not in ("accounts.google.com", "https://accounts.google.com"):
        return None
    if int(t.get("exp", 0)) < time.time() or not t.get("sub"):
        return None
    return t["sub"], t.get("email", "")


if __name__ == "__main__":
    ThreadingHTTPServer(("0.0.0.0", int(os.environ.get("PORT", "8080"))), Handler).serve_forever()
