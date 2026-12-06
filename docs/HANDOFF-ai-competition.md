# HANDOFF: AI Competition (step 1 of the new modes) - build, test, deploy

Written from a cloud session that has no Godot and no hub shell, so none of the GDScript below has
been compiled or run yet. The Python (save server endpoints, league poller) was tested locally.

## What changed
- `scripts/comp.gd` (new, `Comp`): league draft from a seed, spend check, computer clubs,
  `play_league` (8 clubs, round robin, final), and the client calls (create/join/submit/refresh/leave).
- `scripts/career.gd`: mode `"comp"` - the sim lab's code paths, keyed by `lab_key()` ("sim"/"comp");
  `new_comp_lab(seed)`. No schema change (a new optional `comp` key).
- `scripts/cloud.gd`: `CloudSave.api(method, path, body, done)`.
- `scripts/hud.gd`: menu button AI COMPETITION; `_comp_section` / `_comp_results` on the lab's set-up panel.
- `saves/server.py`: `/api/save/league` endpoints. `tools/league_run.gd`, `tools/league_runner.py`,
  `Dockerfile.league`, `docker-compose.yml` service `league`.
- `tests/comp_test.gd`.

## Steps on the hub
1. `cd /workspace/apps/gridiron-career && git pull`
2. `godot --headless --import >/dev/null 2>&1; godot --headless --path . -s tests/comp_test.gd` -> ends `OK`.
   Also re-run `tests/season_test.gd`, `tests/schema_test.gd`, `tests/cloud_test.gd` (the lab code paths moved).
   Fix any parse errors in the files above (untested here); keep behaviour as described in README "AI Competition".
3. `./build.sh`, commit `dist/` as "Build", push.
4. `/opt/scripts/deploy.sh gridiron-career nathandunn/gridiron-career` (builds the new league container;
   it downloads Godot 4.7.2 at image build).
5. Verify: `docker logs gridiron-career-league` says `watching /data/leagues`; in the game: menu ->
   AI COMPETITION -> New league for 2 players -> SEND MY ENTRY IN; from a second browser (other save
   code) join with the code and send in -> within a minute or two the league shows Played with a champion.
   `curl -sI .../signin.html | grep -i cross-origin` should print nothing (Google sign-in fix).
6. Add `"nathandunn/gridiron-career": ["gridiron-career", "nathandunn/gridiron-career"]` to
   `/opt/hooks/apps.json` (and hub-orchestrator `hooks/apps.json`) so pushes deploy themselves.

## Next (held for Nathan's word): Versus - live, 15 s play clock, fresh even draft, invite code.
