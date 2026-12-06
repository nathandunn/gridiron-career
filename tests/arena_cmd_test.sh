#!/usr/bin/env bash
## The three commands Arena's runner calls (tools/arena.gd), headless:
## two computer sides, a check of one, and a final between them (which can't end level).
set -euo pipefail
cd "$(dirname "$0")/.."
GODOT="${GODOT:-godot}"
T=$(mktemp -d)
run() { "$GODOT" --headless --path . -s tools/arena.gd -- "$@" >/dev/null 2>"$T/err" || { cat "$T/err"; exit 1; }; }
for i in 0 1; do
  echo "{\"seed\": 777, \"budget\": 5000, \"args\": {\"index\": $i}}" > "$T/c$i.json"
  run computer --in="$T/c$i.json" --out="$T/r$i.json"
done
python3 - "$T" <<'PY'
import json, sys
t = sys.argv[1]
a, b = (json.load(open("%s/r%d.json" % (t, i))) for i in (0, 1))
assert a["name"] != b["name"] and a["entry"]["team"]["starters"], "two computer sides"
assert 0 < a["spent"] <= 5000, a["spent"]
json.dump({"seed": 777, "budget": 5000, "entry": a["entry"]}, open(t + "/chk.json", "w"))
json.dump({"seed": 777, "match_seed": 99, "seats": [a["entry"], b["entry"]], "names": [a["name"], b["name"]], "args": {"final": True}}, open(t + "/play.json", "w"))
json.dump({"seed": 777, "budget": 5000, "entry": {"team": {"starters": {"QB": 1}}}}, open(t + "/bad.json", "w"))
PY
run check --in="$T/chk.json" --out="$T/chk.out"
run check --in="$T/bad.json" --out="$T/bad.out"
run play --in="$T/play.json" --out="$T/play.out"
python3 - "$T" <<'PY'
import json, sys
t = sys.argv[1]
c, bad, p = (json.load(open("%s/%s.out" % (t, n))) for n in ("chk", "bad", "play"))
assert c["ok"] and c["problems"] == [] and 0 < c["spent"] <= 5000, c
assert not bad["ok"], bad
assert len(p["scores"]) == 2 and p["scores"][0] != p["scores"][1] and sorted(p["places"]) == [1, 2], p
print("arena commands OK:", p["summary"], "| spent", c["spent"])
PY
