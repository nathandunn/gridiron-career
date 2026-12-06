# HANDOFF: Arena + Gridiron Career on it - build, test, deploy

From a cloud session with no Godot and no hub shell: the GDScript here is uncompiled. Arena itself
(Python) is tested (9 tests: league logic, service + runner end to end with a stand-in game).

## Order on the hub
1. **Arena** (`nathandunn/arena`, once it exists and is pushed):
   `mkdir -p /workspace/data/arena && /opt/scripts/deploy.sh arena nathandunn/arena 8080`
   -> https://arena.apps.precogsoftwareservices.com shows the Arena page; `/api/arena/games` lists gridiron-career.
2. **Gridiron Career**: `cd /workspace/apps/gridiron-career && git pull`
   - `godot --headless --import >/dev/null 2>&1; godot --headless --path . -s tests/comp_test.gd` -> `OK`
   - `tests/arena_cmd_test.sh` -> `arena commands OK`
   - re-run `tests/season_test.gd`, `tests/schema_test.gd`, `tests/cloud_test.gd` (the lab code paths are shared now)
   - fix any parse errors in `scripts/comp.gd`, `scripts/career.gd`, `scripts/hud.gd`, `scripts/cloud.gd`, `tools/arena.gd`
     keeping the behaviour in README "AI Competition"
   - `./build.sh`, commit `dist/` as "Build", push
   - `/opt/scripts/deploy.sh gridiron-career nathandunn/gridiron-career` (builds `gridiron-career-arena`; a leftover
     `gridiron-career-league` container from the first version can be removed)
3. **Check**: `docker logs gridiron-career-arena` says `watching /data/jobs/gridiron-career`. In the game:
   menu -> AI COMPETITION -> "just me" -> SEND MY ENTRY IN -> within a few minutes the league shows Played,
   and "Full results on Arena" opens its page. Then a 2-player league from two browsers.
4. Add gridiron-career and arena to `/opt/hooks/apps.json` (and hub-orchestrator `hooks/apps.json`);
   add Arena to the apps dashboard.
5. Google sign-in fix (still pending): `curl -sI .../signin.html | grep -i cross-origin` prints nothing.

## Next (held for Nathan's word): Life Path Simulator on Arena (tables of 2-6).
