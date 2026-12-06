#!/usr/bin/env python3
"""Cloud saves for Gridiron Career: one JSON career per save code.

    GET  /api/save/<CODE>   -> the newest save (404 if none)
    PUT  /api/save/<CODE>   -> store it (a JSON career, up to 8 MB)
    POST /api/save/auth/google {"credential": <Google ID token>, "code": <this device's code>}
         -> {"email", "code"}: the save code that belongs to that Google account. The first
         sign-in links the device's code to the account; every sign-in after (any device)
         gets that code back, so the career follows the account. The token is checked with
         Google (aud must be our client id); only the account's id and email are kept.

AI Competition leagues (scripts/comp.gd; played by tools/league_runner.py):
    POST   /api/save/league                     {"by": <save code>, "players": 2..8, "name"}
           -> the new league: {"code", "seed", "budget", "players", "size", ...}
    GET    /api/save/league/<LEAGUE>            -> the league: who has entered (team names only)
           and, once it has been played, the results
    PUT    /api/save/league/<LEAGUE>/entry/<CODE>   an entry (team, coach, defense, brains);
           again to change it, while the league is open. The last one it waits for makes it
           "ready", and the runner plays it.
    DELETE /api/save/league/<LEAGUE>/entry/<CODE>   withdraw, while it is open
A league is DATA/leagues/<LEAGUE>.json; status open -> ready -> running -> done (or failed).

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
import random
import tempfile
import threading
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
LEAGUES = os.path.join(DATA, "leagues")
LEAGUE = re.compile(r"^/api/save/league/([A-Z2-9]{6})$")
LEAGUE_ENTRY = re.compile(r"^/api/save/league/([A-Z2-9]{6})/entry/([A-Z2-9]{4}-[A-Z2-9]{4}-[A-Z2-9]{4})$")
ALPHA = "ABCDEFGHJKLMNPQRSTUVWXYZ23456789"
LEAGUE_SIZE = 8           # clubs in a league: the entries, and computer clubs to make it up
LEAGUE_BUDGET = 5000      # what every entry (and every computer club) has to spend on its draft
ENTRY_MAX = 1024 * 1024
_league_lock = threading.Lock()


def _write_json(path, obj):
    d = os.path.dirname(path)
    os.makedirs(d, exist_ok=True)
    fd, tmp = tempfile.mkstemp(dir=d)
    with os.fdopen(fd, "w") as f:
        json.dump(obj, f)
    os.replace(tmp, path)


def _league_path(code):
    return os.path.join(LEAGUES, code + ".json")


def _read_league(code):
    p = _league_path(code)
    if not os.path.exists(p):
        return None
    with open(p) as f:
        return json.load(f)


def league_view(lg):
    """What anyone with the code sees: no one's entry itself (their schemes stay theirs)."""
    out = {k: v for k, v in lg.items() if k not in ("entries", "by")}   # save codes are keys: never shown
    out["entries"] = [{"team": e.get("team", "?"), "at": e.get("at", 0), "you": c}
                      for c, e in sorted(lg.get("entries", {}).items(), key=lambda kv: kv[1].get("at", 0))]
    return out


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

    def _path(self):
        return self.path.split("?")[0]

    def _body(self, limit):
        n = int(self.headers.get("Content-Length") or 0)
        if n <= 0 or n > limit:
            return None
        try:
            return json.loads(self.rfile.read(n))
        except Exception:
            return None

    def _league_out(self, lg, me=""):
        v = league_view(lg)
        # "you": only the asker learns which entry is theirs; the others' save codes stay private
        for e in v["entries"]:
            e["you"] = e["you"] == me
        self._send(200, json.dumps(v).encode())

    def do_GET(self):
        m = LEAGUE.match(self._path())
        if m:
            lg = _read_league(m.group(1))
            if lg is None:
                return self._send(404, b'{"error":"no such league"}')
            me = urllib.parse.parse_qs(urllib.parse.urlparse(self.path).query).get("me", [""])[0]
            return self._league_out(lg, me)
        c = self._code()
        if not c:
            return self._send(400, b'{"error":"bad code"}')
        p = os.path.join(DATA, c + ".json")
        if not os.path.exists(p):
            return self._send(404, b'{"error":"no save"}')
        with open(p, "rb") as f:
            self._send(200, f.read())

    def do_PUT(self):
        m = LEAGUE_ENTRY.match(self._path())
        if m:
            return self._put_entry(m.group(1), m.group(2))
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

    def _put_entry(self, lc, who):
        e = self._body(ENTRY_MAX)
        if not (isinstance(e, dict) and isinstance(e.get("team"), dict) and isinstance(e["team"].get("starters"), dict)):
            return self._send(400, b'{"error":"not an entry"}')
        with _league_lock:
            lg = _read_league(lc)
            if lg is None:
                return self._send(404, b'{"error":"no such league"}')
            if lg.get("status") != "open":
                return self._send(409, b'{"error":"this league has closed its entries"}')
            if int(e.get("seed", -1)) != int(lg["seed"]):
                return self._send(409, b'{"error":"that team was drafted for another league"}')
            ents = lg.setdefault("entries", {})
            if who not in ents and len(ents) >= int(lg["players"]):
                return self._send(409, b'{"error":"this league is full"}')
            name = str(e["team"].get("name", "") or "Entry")[:40]
            ents[who] = {"team": name, "at": int(time.time()), "entry": e}
            if len(ents) >= int(lg["players"]):
                lg["status"] = "ready"            # the runner plays it from here
                lg["ready_at"] = int(time.time())
            _write_json(_league_path(lc), lg)
        self._league_out(lg, who)

    def do_DELETE(self):
        m = LEAGUE_ENTRY.match(self._path())
        if not m:
            return self._send(404, b'{"error":"no such thing"}')
        lc, who = m.group(1), m.group(2)
        with _league_lock:
            lg = _read_league(lc)
            if lg is None:
                return self._send(404, b'{"error":"no such league"}')
            if lg.get("status") != "open":
                return self._send(409, b'{"error":"this league has closed its entries"}')
            lg.get("entries", {}).pop(who, None)
            _write_json(_league_path(lc), lg)
        self._league_out(lg, who)

    def _new_league(self):
        req = self._body(4096)
        if not isinstance(req, dict) or not CODE_ONLY.match(str(req.get("by", ""))):
            return self._send(400, b'{"error":"bad request"}')
        try:
            players = int(req.get("players", 2))
        except Exception:
            players = 2
        players = max(2, min(LEAGUE_SIZE, players))
        rng = random.SystemRandom()
        with _league_lock:
            for _ in range(50):
                code = "".join(rng.choice(ALPHA) for _ in range(6))
                if not os.path.exists(_league_path(code)):
                    break
            lg = {"code": code, "name": str(req.get("name", "") or "League %s" % code)[:40],
                  "seed": rng.randrange(1, 2 ** 31 - 1), "budget": LEAGUE_BUDGET, "players": players,
                  "size": LEAGUE_SIZE, "status": "open", "created": int(time.time()),
                  "by": str(req["by"]), "entries": {}}
            _write_json(_league_path(code), lg)
        self._league_out(lg, str(req["by"]))

    def do_POST(self):
        if self._path() == "/api/save/league":
            return self._new_league()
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
