#!/usr/bin/env python3
"""Plays AI Competition leagues on the hub (the gridiron-career-league container).

Every few seconds it looks in DATA/leagues for a league the save server has marked "ready"
(its last entry is in), marks it "running", plays it with headless Godot
(tools/league_run.gd -> Comp.play_league) and files the results: status "done", or "failed"
with the reason. A league left "running" by a restart goes back to "ready" and is played again.

The save server only writes a league while it is "open", and this only once it isn't, so the
two never write the same league at once.
"""
import glob
import json
import os
import subprocess
import tempfile
import time

DATA = os.environ.get("SAVES_DIR", "/data")
LEAGUES = os.path.join(DATA, "leagues")
APP = os.environ.get("APP_DIR", "/app")
GODOT = os.environ.get("GODOT", "godot")
EVERY = float(os.environ.get("LEAGUE_POLL", "5"))
TIMEOUT = int(os.environ.get("LEAGUE_TIMEOUT", "3600"))


def log(msg):
    print(time.strftime("%Y-%m-%dT%H:%M:%SZ", time.gmtime()), msg, flush=True)


def read(p):
    with open(p) as f:
        return json.load(f)


def write(p, obj):
    fd, tmp = tempfile.mkstemp(dir=os.path.dirname(p))
    with os.fdopen(fd, "w") as f:
        json.dump(obj, f)
    os.replace(tmp, p)


def play(p):
    lg = read(p)
    lg["status"] = "running"
    lg["started_at"] = int(time.time())
    write(p, lg)
    log("playing %s (%d entries)" % (lg["code"], len(lg.get("entries", {}))))
    out = p + ".results"
    try:
        r = subprocess.run([GODOT, "--headless", "--path", APP, "-s", "tools/league_run.gd", "--",
                            "--in=" + p, "--out=" + out],
                           capture_output=True, text=True, timeout=TIMEOUT)
        if r.returncode != 0 or not os.path.exists(out):
            raise RuntimeError("godot exited %d: %s" % (r.returncode, (r.stderr or r.stdout)[-600:]))
        res = read(out)
        lg = read(p)
        lg["results"] = res
        lg["status"] = "done"
        lg["done_at"] = int(time.time())
        log("%s: champion %s" % (lg["code"], res.get("champion")))
    except Exception as e:      # noqa: BLE001 - whatever went wrong, the league says so
        lg = read(p)
        lg["status"] = "failed"
        lg["error"] = str(e)[-600:]
        log("%s failed: %s" % (lg["code"], lg["error"]))
    finally:
        if os.path.exists(out):
            os.remove(out)
    write(p, lg)


def main():
    os.makedirs(LEAGUES, exist_ok=True)
    for p in glob.glob(os.path.join(LEAGUES, "*.json")):
        try:
            lg = read(p)
            if lg.get("status") == "running":
                lg["status"] = "ready"
                write(p, lg)
                log("%s was cut off: playing it again" % lg.get("code"))
        except Exception:
            pass
    log("watching %s" % LEAGUES)
    while True:
        for p in sorted(glob.glob(os.path.join(LEAGUES, "*.json"))):
            try:
                if read(p).get("status") == "ready":
                    play(p)
            except Exception as e:  # noqa: BLE001
                log("%s: %s" % (p, e))
        time.sleep(EVERY)


if __name__ == "__main__":
    main()
