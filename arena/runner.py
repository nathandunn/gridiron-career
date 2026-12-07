# Copy of nathandunn/arena arena/runner.py (83468fe). Keep in step with Arena; stdlib only.
#!/usr/bin/env python3
"""Arena's generic game runner: plays one game's jobs. Runs in that game's own container.

    ARENA_GAME=gridiron-career GAME_CMD='["godot","--headless","--path","/app","-s","tools/arena.gd","--"]' \
    ARENA_DATA=/data python3 runner.py

It takes jobs the Arena service queued for this game (DATA/jobs/<game>/queue/<id>.json), claims
one by moving it to running/, and runs the game:

    <GAME_CMD...> <kind> --in=<job.json> --out=<result.json>

kind is "check" (is this entry playable, and what did it spend?), "computer" (make a computer
side) or "play" (a match: job["seats"] are the entries, seat 0 first). The game writes its
result as JSON (see README "Game contract"). The runner files {"status": "done", "result"} or,
after TRIES attempts, {"status": "failed", "error"} in done/<id>.json for the service.
A job cut off by a restart goes back to the queue.
"""
import glob
import json
import os
import subprocess
import sys
import tempfile
import time

DATA = os.environ.get("ARENA_DATA", "/data")
GAME = os.environ.get("ARENA_GAME", "")
CMD = json.loads(os.environ.get("GAME_CMD", "[]"))
EVERY = float(os.environ.get("ARENA_POLL", "2"))
TIMEOUT = int(os.environ.get("ARENA_JOB_TIMEOUT", "900"))
TRIES = int(os.environ.get("ARENA_TRIES", "2"))
KINDS = {"check": "check", "computer": "computer", "match": "play"}


def log(msg):
    print(time.strftime("%Y-%m-%dT%H:%M:%SZ", time.gmtime()), GAME, msg, flush=True)


def write_json(path, obj):
    os.makedirs(os.path.dirname(path), exist_ok=True)
    fd, tmp = tempfile.mkstemp(dir=os.path.dirname(path))
    with os.fdopen(fd, "w") as f:
        json.dump(obj, f)
    os.replace(tmp, path)


def run_job(path):
    job = json.load(open(path))
    kind = KINDS.get(job.get("kind"), "")
    if not kind:
        return {"status": "failed", "error": "unknown job kind %r" % job.get("kind")}
    err = ""
    for attempt in range(TRIES):
        out = path + ".out"
        try:
            r = subprocess.run(CMD + [kind, "--in=" + path, "--out=" + out],
                               capture_output=True, text=True, timeout=TIMEOUT)
            if r.returncode == 0 and os.path.exists(out):
                return {"status": "done", "result": json.load(open(out))}
            err = "exit %d: %s" % (r.returncode, (r.stderr or r.stdout or "")[-500:])
        except subprocess.TimeoutExpired:
            err = "timed out after %d s" % TIMEOUT
        except Exception as e:  # noqa: BLE001
            err = repr(e)
        finally:
            if os.path.exists(out):
                os.remove(out)
        log("%s attempt %d failed: %s" % (os.path.basename(path), attempt + 1, err))
    return {"status": "failed", "error": err}


def once(base):
    q, running, done = (os.path.join(base, d) for d in ("queue", "running", "done"))
    worked = False
    for p in sorted(glob.glob(os.path.join(q, "*.json"))):
        mine = os.path.join(running, os.path.basename(p))
        os.makedirs(running, exist_ok=True)
        try:
            os.rename(p, mine)                 # claim it (another runner may have)
        except OSError:
            continue
        t0 = time.time()
        res = run_job(mine)
        write_json(os.path.join(done, os.path.basename(p)), res)
        os.remove(mine)
        log("%s %s in %.1f s" % (os.path.basename(p), res["status"], time.time() - t0))
        worked = True
    return worked


def main():
    if not GAME or not CMD:
        sys.exit("set ARENA_GAME and GAME_CMD")
    base = os.path.join(DATA, "jobs", GAME)
    for p in glob.glob(os.path.join(base, "running", "*.json")):
        os.rename(p, os.path.join(base, "queue", os.path.basename(p)))
        log("back to the queue: " + os.path.basename(p))
    log("watching " + base)
    while True:
        try:
            if not once(base):
                time.sleep(EVERY)
        except Exception as e:  # noqa: BLE001
            log("error: %r" % e)
            time.sleep(EVERY)


if __name__ == "__main__":
    main()
