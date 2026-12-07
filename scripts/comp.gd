class_name Comp
extends RefCounted
## AI Competition: whose set-up wins - the buys, the coach, the defensive scheme and the brains.
##
## Leagues run on Arena (nathandunn/arena), shared by the app suite. A league has a seed. Every entry is drafted from
## that seed, so every entry - and every computer club that makes the league up to SIZE - starts
## with the very same robots and BUDGET to spend. A player fits his draft out in the competition
## lab (Career mode "comp", practising against drafted opponents like the sim lab) and sends it
## in. When the last entry the league waits for is in, Arena plays it, asking this game through
## tools/arena.gd (check an entry, make a computer side, play a match): everyone plays everyone
## once, the top two play the final.
## A computer club can take the title; every player can lose.
##
## This file is the part both sides share: the draft, the spend check and playing a league.

const SIZE := 8
const BUDGET := 5000
const QLEN := 300.0           # the length of a quarter, as in a game you watch
const OT_QLEN := 120.0
const FOCUSES := ["", "win", "off", "def", "run", "pass", "rund", "passd"]


## The league's draft. The names come from their own random stream afterwards, so the robots
## (and their parts) are the same wherever it is drafted, and the names still differ.
static func draft(seed_v: int) -> Dictionary:
	var keep: Dictionary = Robot.used_names
	Robot.used_names = {}
	var tm := Career.new_team(0, seed_v, false)
	Robot.used_names = keep
	var rng := RandomNumberGenerator.new()
	rng.randomize()
	for r in robots(tm):
		r["name"] = Robot.unique_name(rng)
	return tm


## Every robot a team has: starters, bench, kicker and punter.
static func robots(tm: Dictionary) -> Array:
	var out: Array = []
	for s in tm.get("starters", {}):
		var r: Variant = tm["starters"][s]
		if r is Dictionary and not (r as Dictionary).is_empty():
			out.append(r)
	for r in tm.get("bench", []):
		if r is Dictionary:
			out.append(r)
	for s in tm.get("special", {}):
		var r2: Variant = tm["special"][s]
		if r2 is Dictionary:
			out.append(r2)
	return out


## What a team has spent on the league's draft: parts upgraded from what the draft had, armour
## plating added, and robots that weren't in the draft at their market price. (Money from robots
## sold isn't counted back, so this can only err high.)
static func spent(tm: Dictionary, draft_tm: Dictionary) -> int:
	var was := {}
	for r in robots(draft_tm):
		was[String(r["id"])] = r
	var total := 0
	for r in robots(tm):
		var id := String(r.get("id", ""))
		if not was.has(id):
			total += Career.robot_price(r)
			continue
		var d: Dictionary = was[id]
		var dp := Robot.ensure_parts(d)
		var ep := Robot.ensure_parts(r)
		for k in Robot.PARTS:
			var i0 := Robot.TIERS.find(String(dp[k]["tier"]))
			var i1 := Robot.TIERS.find(String(ep[k]["tier"]))
			for i in range(maxi(i0, 0) + 1, i1 + 1):
				total += Career.tier_price(k, Robot.TIERS[i]) if Robot.TIERS[i] == "Stock" else Career.upgrade_price(k, Robot.TIERS[i])
		var plates := int(r.get("armor", 0)) - int(d.get("armor", 0))
		if plates > 0:
			total += plates * Career.armor_price(d)
	return total


## A computer club: the league's draft with BUDGET spent by a coach with a leaning of his own.
static func computer_club(seed_v: int, name: String, rng: RandomNumberGenerator) -> Dictionary:
	var tm := draft(seed_v)
	tm["name"] = name
	var coaches := Library.names("coach")
	var defenses := Library.names("defense")
	tm["coach"] = coaches[rng.randi() % coaches.size()] if not coaches.is_empty() else "Balanced"
	tm["defense"] = defenses[rng.randi() % defenses.size()] if not defenses.is_empty() else ""
	tm["picks"] = {}
	var focus: String = FOCUSES[rng.randi() % FOCUSES.size()]
	var w: Dictionary = Career.BUY_WEIGHTS.get(focus, {}) if focus != "" else {}
	tm["spent"] = Career.value_upgrades(tm["starters"], tm.get("special", {}), BUDGET, w)
	tm["leaning"] = focus
	Career.best_lineup(tm)
	return tm


## Is this a team the engine can play? (An entry comes from a device: it is checked, not trusted.)
static func playable(tm: Variant) -> bool:
	if not (tm is Dictionary) or not ((tm as Dictionary).get("starters") is Dictionary):
		return false
	var st: Dictionary = tm["starters"]
	for s in Play.OFFENSE_SLOTS + Play.DEFENSE_SLOTS:
		var r: Variant = st.get(s)
		if not (r is Dictionary) or not (r as Dictionary).has("ratings") or not (r as Dictionary).has("parts") or not (r as Dictionary).has("group"):
			return false
	if tm.has("bench") and not (tm["bench"] is Array):
		return false
	if tm.has("special") and not (tm["special"] is Dictionary):
		return false
	return true


## A club as a side in a game, on copies of its robots (a league game breaks nothing for good:
## every game starts from the team that was sent in).
static func side(i: int, club: Dictionary) -> Dictionary:
	var picks: Dictionary = club.get("picks", {}) if club.get("picks", {}) is Dictionary else {}
	var tm := Team.build(i, String(club.get("coach", "Balanced")), picks, "coach", String(club.get("defense", "")))
	tm["roster"] = (club["starters"] as Dictionary).duplicate(true)
	tm["bench"] = (club.get("bench", []) as Array).duplicate(true)
	tm["special"] = (club.get("special", {}) as Dictionary).duplicate(true)
	tm["returners"] = (club.get("returners", {}) as Dictionary).duplicate(true) if club.get("returners", {}) is Dictionary else {}
	tm["fair"] = false
	tm["club"] = String(club["name"])
	return tm


static func _record(rec: Dictionary, us: int, them: int) -> void:
	rec["pf"] = int(rec["pf"]) + us
	rec["pa"] = int(rec["pa"]) + them
	var k := "w" if us > them else ("l" if us < them else "t")
	rec[k] = int(rec[k]) + 1


## A club from an entry as sent in ({coach, defense, picks, team}); {} if it can't be played.
static func club_from_entry(e: Variant, name: String) -> Dictionary:
	if not (e is Dictionary) or not playable((e as Dictionary).get("team")):
		return {}
	var club: Dictionary = (e["team"] as Dictionary).duplicate(true)
	club["name"] = name
	club["coach"] = String(e.get("coach", "Balanced"))
	club["defense"] = String(e.get("defense", ""))
	club["picks"] = e.get("picks", {}) if e.get("picks", {}) is Dictionary else {}
	Career.best_lineup(club)
	return club


## An entry as sent in, for a club (what a computer side hands Arena).
static func entry_of(club: Dictionary) -> Dictionary:
	return {"coach": String(club.get("coach", "Balanced")), "defense": String(club.get("defense", "")), "picks": club.get("picks", {}),
		"team": {"name": String(club.get("name", "")), "starters": club["starters"], "bench": club.get("bench", []),
			"special": club.get("special", {}), "returners": club.get("returners", {})}}


## One game, home side first. A final can't end level: short overtime periods, then a coin toss.
## Returns {scores: [home, away], decided: "" | "overtime" | "coin toss"}.
static func play_match(home: Dictionary, away: Dictionary, seed_v: int, final := false) -> Dictionary:
	var rng := RandomNumberGenerator.new()
	rng.seed = seed_v
	var g := Batch.play_game(side(0, home), side(1, away), QLEN, rng.randi())
	var sa: int = g.score[0]
	var sb: int = g.score[1]
	var decided := ""
	if final and sa == sb:
		decided = "coin toss"
		for i in 3:
			var og := Batch.play_game(side(0, home), side(1, away), OT_QLEN, rng.randi())
			if og.score[0] != og.score[1]:
				decided = "overtime"
				if og.score[0] > og.score[1]:
					sa += 1
				else:
					sb += 1
				break
		if decided == "coin toss":
			if rng.randi() % 2 == 0:
				sa += 1
			else:
				sb += 1
	return {"scores": [sa, sb], "decided": decided}


## The computer sides' names for a league, in order (from the league's own stream).
static func computer_names(seed_v: int) -> Array:
	var rng := RandomNumberGenerator.new()
	rng.seed = seed_v
	var names: Array = Career.RIVAL_NAMES.duplicate()
	for i in range(names.size() - 1, 0, -1):
		var j := rng.randi_range(0, i)
		var t: Variant = names[i]
		names[i] = names[j]
		names[j] = t
	return names


## Play a whole league here, without Arena (tests and offline use). Returns the results:
## {table: [...best first], games: [...], final: {...}, champion, champion_human, notes}
static func play_league(lg: Dictionary) -> Dictionary:
	var seed_v := int(lg["seed"])
	var rng := RandomNumberGenerator.new()
	rng.seed = seed_v
	var base := draft(seed_v)
	var clubs: Array = []
	var notes: Array = []
	var taken := {}
	var ents: Dictionary = lg.get("entries", {})
	var order: Array = ents.keys()
	order.sort_custom(func(a, b): return int(ents[a].get("at", 0)) < int(ents[b].get("at", 0)))
	for who in order:
		var row: Dictionary = ents[who]
		var e: Variant = row.get("entry", {})
		var nm := String(row.get("team", "Entry"))
		if not (e is Dictionary) or not playable((e as Dictionary).get("team")):
			notes.append("%s's entry couldn't be read, so it sits this one out." % nm)
			continue
		var club: Dictionary = (e["team"] as Dictionary).duplicate(true)
		while taken.has(nm):
			nm += " II"
		taken[nm] = true
		club["name"] = nm
		club["coach"] = String(e.get("coach", "Balanced"))
		club["defense"] = String(e.get("defense", ""))
		club["picks"] = e.get("picks", {}) if e.get("picks", {}) is Dictionary else {}
		club["human"] = true
		club["spent"] = spent(club, base)
		if int(club["spent"]) > BUDGET:
			notes.append("%s spent $%d on a $%d budget." % [nm, int(club["spent"]), BUDGET])
		Career.best_lineup(club)
		clubs.append(club)
	var names: Array = Career.RIVAL_NAMES.duplicate()
	for i in range(names.size() - 1, 0, -1):          # shuffle from the league's own stream
		var j := rng.randi_range(0, i)
		var t: Variant = names[i]
		names[i] = names[j]
		names[j] = t
	var ni := 0
	while clubs.size() < SIZE:
		var nm2 := String(names[ni % names.size()]) + ("" if ni < names.size() else " II")
		ni += 1
		if taken.has(nm2):
			continue
		taken[nm2] = true
		var cc := computer_club(seed_v, nm2, rng)          # the same draft as every entry
		cc["human"] = false
		clubs.append(cc)
	for c in clubs:
		c["rec"] = {"w": 0, "l": 0, "t": 0, "pf": 0, "pa": 0}
	# everyone plays everyone once, home and away alternating
	var games: Array = []
	for i in clubs.size():
		for j in range(i + 1, clubs.size()):
			var home: Dictionary = clubs[i] if (i + j) % 2 == 0 else clubs[j]
			var away: Dictionary = clubs[j] if (i + j) % 2 == 0 else clubs[i]
			var g := Batch.play_game(side(0, home), side(1, away), QLEN, rng.randi())
			_record(home["rec"], g.score[0], g.score[1])
			_record(away["rec"], g.score[1], g.score[0])
			games.append({"home": String(home["name"]), "away": String(away["name"]), "sh": g.score[0], "sa": g.score[1]})
	var table := clubs.duplicate()
	table.sort_custom(func(a, b):
		var pa := int(a["rec"]["w"]) * 2 + int(a["rec"]["t"])
		var pb := int(b["rec"]["w"]) * 2 + int(b["rec"]["t"])
		if pa != pb:
			return pa > pb
		var da := int(a["rec"]["pf"]) - int(a["rec"]["pa"])
		var db := int(b["rec"]["pf"]) - int(b["rec"]["pa"])
		if da != db:
			return da > db
		return int(a["rec"]["pf"]) > int(b["rec"]["pf"]))
	# the final: first against second, no draws (overtime periods, then a coin toss)
	var fa: Dictionary = table[0]
	var fb: Dictionary = table[1]
	var fg := Batch.play_game(side(0, fa), side(1, fb), QLEN, rng.randi())
	var sa: int = fg.score[0]
	var sb: int = fg.score[1]
	var ot := ""
	if sa == sb:
		ot = "coin toss"
		for i in 3:
			var og := Batch.play_game(side(0, fa), side(1, fb), OT_QLEN, rng.randi())
			if og.score[0] != og.score[1]:
				ot = "overtime"
				if og.score[0] > og.score[1]:
					sa += 1
				else:
					sb += 1
				break
		if ot == "coin toss":
			if rng.randi() % 2 == 0:
				sa += 1
			else:
				sb += 1
	var champ: Dictionary = fa if sa > sb else fb
	var rows: Array = []
	for c in table:
		rows.append({"name": String(c["name"]), "human": bool(c.get("human", false)), "coach": String(c.get("coach", "")),
			"defense": String(c.get("defense", "")), "rec": c["rec"], "spent": int(c.get("spent", 0)),
			"ovr": int(Career.team_ratings(c)["ovr"])})
	return {"table": rows, "games": games,
		"final": {"home": String(fa["name"]), "away": String(fb["name"]), "sh": fg.score[0], "sa": fg.score[1], "decided": ot},
		"champion": String(champ["name"]), "champion_human": bool(champ.get("human", false)), "notes": notes,
		"played_at": int(Time.get_unix_time_from_system())}


## ---- the player's side: making, joining and entering a league on Arena --------------------------
## The league as last heard from Arena is kept with the lab: Career.data["comp"]["league"].
## Who you are is your cloud save code (CloudSave), sent as your Arena ID; nobody else sees it.
## The game's nginx proxies /api/arena/ to Arena, so the calls stay same-origin.
const GAME := "gridiron-career"
const ARENA := "https://arena.apps.precogsoftwareservices.com"


static func _api(method: int, path: String, body: Variant, done: Callable) -> void:
	var cs := CloudSave.me
	cs.api(method, "/api/arena/" + GAME + path, body, done, PackedStringArray(["X-Arena-Id: " + cs.ensure_code()]))


## The league's page on Arena (every game, the full table).
static func page_url() -> String:
	var lg := league()
	return "%s/l/%s/%s" % [ARENA, GAME, lg.get("code", "")] if not lg.is_empty() else ARENA

static func league() -> Dictionary:
	return Career.data.get("comp", {}).get("league", {})


static func _keep(lg: Variant) -> void:
	if lg is Dictionary and (lg as Dictionary).has("code"):
		Career.data["comp"]["league"] = lg
		Career.save()


static func _why(rc: int, body: Variant) -> String:
	if rc == 0:
		return "Couldn't reach the server - try again when online."
	if body is Dictionary and (body as Dictionary).has("need"):
		match String(body["need"]):
			"signin":
				return "Online play needs a Google sign-in: Settings > Sign in with Google. The admin then approves you once."
			"approval":
				return "Your account is waiting for the admin's approval. Solo play is yours meanwhile."
			"denied":
				return "This account isn't allowed to play online."
	if body is Dictionary and (body as Dictionary).has("error"):
		var e := String(body["error"])
		return e.substr(0, 1).to_upper() + e.substr(1) + "."
	return "The server said no (%d)." % rc


## A new league for `players` players (2-8). The lab is redrafted from its seed. done(ok, message)
static func create(players: int, done: Callable) -> void:
	_api(HTTPClient.METHOD_POST, "/league", {"players": players,
		"name": "%s's league" % String(Career.team(0).get("name", "A"))}, func(rc: int, body: Variant):
			if rc != 200:
				done.call(false, _why(rc, body))
				return
			Career.new_comp_lab(int(body["seed"]))
			_keep(body)
			done.call(true, "League %s made. Share the code; your team is now its draft." % body["code"]))


## Join a league by its code (6 letters). An open one redrafts the lab from its seed.
static func join(code: String, done: Callable) -> void:
	var c := CloudSave.clean(code).replace("-", "")
	if c.length() != 6:
		done.call(false, "A league code is 6 letters and numbers.")
		return
	_api(HTTPClient.METHOD_GET, "/league/" + c, null, func(rc: int, body: Variant):
		if rc != 200:
			done.call(false, _why(rc, body))
			return
		var redraft := String(body.get("status", "")) == "open" and int(body["seed"]) != int(Career.data["comp"].get("seed", -1))
		if redraft:
			Career.new_comp_lab(int(body["seed"]))
		_keep(body)
		done.call(true, "Joined %s.%s" % [body["code"], " Your team is now its draft - fit it out and send it in." if redraft else ""]))


## Ask the server how the league stands (who's in; the results once it's played).
static func refresh(done: Callable) -> void:
	var lg := league()
	if lg.is_empty():
		done.call(false, "")
		return
	_api(HTTPClient.METHOD_GET, "/league/" + String(lg["code"]), null, func(rc: int, body: Variant):
		if rc != 200:
			done.call(false, _why(rc, body))
			return
		_keep(body)
		done.call(true, ""))


## Send the lab team in as it is now: its robots and parts, your coach, defensive scheme and
## brains. Again to change it, until the league closes.
static func submit(coach_name: String, defense_name: String, picks: Dictionary, done: Callable) -> void:
	var lg := league()
	if lg.is_empty():
		done.call(false, "Make or join a league first.")
		return
	if int(Career.data["comp"].get("seed", -1)) != int(lg["seed"]):
		done.call(false, "This team wasn't drafted for %s - redraft it for the league first." % lg["code"])
		return
	var tm: Dictionary = Career.team(0)
	var club := tm.duplicate()
	club["coach"] = coach_name
	club["defense"] = defense_name
	club["picks"] = picks
	var body_out := {"team": String(tm.get("name", "Entry")), "seed": int(lg["seed"]), "entry": entry_of(club)}
	_api(HTTPClient.METHOD_PUT, "/league/%s/entry" % lg["code"], body_out, func(rc: int, body: Variant):
		if rc != 200:
			done.call(false, _why(rc, body))
			return
		_keep(body)
		var st := String(body.get("status", ""))
		done.call(true, "Entry in. Waiting for the others." if st == "open" else "Entry in - that was the last one. Arena is playing the league now."))


## Leave the league (an open league is told, so your entry is taken out).
static func leave(done: Callable) -> void:
	var lg := league()
	if lg.is_empty():
		done.call(true, "")
		return
	var forget := func():
		Career.data["comp"]["league"] = {}
		Career.save()
		done.call(true, "Left %s." % lg["code"])
	if String(lg.get("status", "")) != "open":
		forget.call()
		return
	_api(HTTPClient.METHOD_DELETE, "/league/%s/entry" % lg["code"], null, func(rc: int, body: Variant):
		if rc != 200 and rc != 409 and rc != 404:
			done.call(false, _why(rc, body))
			return
		forget.call())


## Have I sent an entry in?
static func entered() -> bool:
	for e in league().get("entries", []):
		if bool(e.get("you", false)):
			return true
	return false
