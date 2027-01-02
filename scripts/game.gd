class_name Game
extends RefCounted
## A game: four quarters, downs and distance, the coaches' calls, the score and the box
## score. Plays themselves are PlaySims; the game asks for the next one with next_snap() and is
## told how it went with finish(result).
##
## A touchdown is 6 points and then the try: an extra-point kick from the 15 for 1, or one
## play from the 2 for 2. A safety is 2 to the defense, who then receive the kick. A field
## goal is 3: its distance, the kicker's leg and accuracy decide it, and a miss gives the ball
## over at the spot of the kick. A turnover - on downs, an interception, a fumble - changes hands
## where the ball is.

const HASH := 3.08

var teams: Array = []          # {index, name, coach: Coach, brains: {slot: Brain}}
var rng := RandomNumberGenerator.new()
var score := [0, 0]
var quarter := 1
var qlen := 360.0
var clock := 360.0
var poss := 0
var yl := 25.0                 # the offense's yard line, 0 = own goal
var down := 1
var to_go := 10.0
var ball_x := 0.0
var over := false
var opened := 0                # who received the opening kick
var log: Array = []            # one entry a snap or kick
var stats := [{}, {}]
var calls := [{}, {}]          # per team: play name -> [times, yards]
var play_like := {}           # a dealt card's name -> the playbook play it is most like (for the review)
var def_calls := [{}, {}]      # per team: its defensive calls -> [times, yards allowed]
var kinds := [{"run": 0, "pass": 0}, {"run": 0, "pass": 0}]   # what each team has called on offense
var last_call := ["", ""]
var last_gain := [0.0, 0.0]
var last_kind := ["", ""]
var coach_tally := [{}, {}]    # rule line -> count
var drive := {}                # the current drive: team, start, plays, yards
var drives: Array = []
var pending := {}              # the call for the snap in play
var plays_run := 0
var down_event := ""           # what the last snap did to the downs: "first_down", "downs" (turned over), ""
var line := [[0, 0, 0, 0], [0, 0, 0, 0]]   # points a quarter
var pstats := [{}, {}]         # per team: slot -> player box score
var quarter_ends: Array = []   # a snapshot at the end of each quarter: {q, score, line, stats, pstats}

## How each side picks its plays: "coach" (the coach's rules), "random" (any play in the book),
## "generated" (a new play made up every down). Kicks on fourth down stay the coach's call.
const CALLING := ["pick", "coach", "random", "generated"]
const CALLING_LABEL := {"pick": "You pick (from new plays)", "coach": "Coach calls", "random": "Random from playbook", "generated": "Random new plays"}


## Each robot's overall through the game, by robot id: where he started, where he is, and
## what he lost to damage on the field and got back from repairs between plays.
## {id: {team, start, last, dmg, upg}}
var ovr_track := {}


func _track_ovr(after_play: bool) -> void:
	for t in 2:
		var tm: Dictionary = teams[t]
		if not tm.has("roster"):
			continue
		var bodies: Array = (tm["roster"] as Dictionary).values() + (tm.get("bench", []) as Array)
		for r: Dictionary in bodies:
			if r.is_empty() or not r.has("id"):
				continue
			var id := String(r["id"])
			var o := float(Robot.overall_if(r, "now"))
			if not ovr_track.has(id):
				ovr_track[id] = {"team": t, "start": o, "last": o, "dmg": 0.0, "upg": 0.0}
				continue
			var tr: Dictionary = ovr_track[id]
			var d := o - float(tr["last"])
			if d < 0.0:
				tr["dmg"] = float(tr["dmg"]) - d
			elif d > 0.0:
				tr["upg"] = float(tr["upg"]) + d
			tr["last"] = o


func setup(red: Dictionary, blue: Dictionary, quarter_secs: float, seed_v: int) -> void:
	teams = [red, blue]
	red["index"] = 0
	blue["index"] = 1
	qlen = quarter_secs
	clock = qlen
	rng.seed = seed_v
	for t in 2:
		stats[t] = {"plays": 0, "pass_att": 0, "comp": 0, "pass_yds": 0.0, "rush_att": 0, "rush_yds": 0.0,
			"sacks": 0, "sack_yds": 0.0, "ints": 0, "fumbles": 0, "td": 0, "fg": 0, "fg_att": 0, "pbu": 0, "bats": 0, "punts": 0,
			"first_downs": 0, "third_att": 0, "third_conv": 0, "fourth_att": 0, "fourth_conv": 0, "yards": 0.0,
			"top": 0.0, "explosive": 0, "turnovers": 0}
	opened = rng.randi() % 2
	_track_ovr(false)
	_kickoff(1 - opened)


## ---- picking a game up where it left off --------------------------------------------------------
## Everything about the game in progress (score, clock, ball, downs, stats, log, the kit...) as
## text: the robots themselves (and their wear) live in the career, so a reload rebuilds the teams
## from there and puts this back. Objects (plays, brains) are left out: none are needed between
## snaps.
const NO_CHECKPOINT := ["teams", "rng", "script", "last_play"]


static func _plain(v: Variant) -> Variant:
	if v is Object:
		return null
	if v is Dictionary:
		var d := {}
		for k in v:
			d[k] = _plain(v[k])
		return d
	if v is Array:
		return (v as Array).map(func(x): return _plain(x))
	return v


func checkpoint() -> String:
	var d := {}
	for pr in get_property_list():
		if int(pr["usage"]) & PROPERTY_USAGE_SCRIPT_VARIABLE and not (String(pr["name"]) in NO_CHECKPOINT):
			d[pr["name"]] = _plain(get(pr["name"]))
	d["__rng"] = [rng.seed, rng.state]
	return var_to_str(d)


func restore(txt: String) -> bool:
	var d: Variant = str_to_var(txt)
	if not (d is Dictionary) or not (d as Dictionary).has("score"):
		return false
	for k in d:
		if k == "__rng":
			rng.seed = int(d[k][0])
			rng.state = int(d[k][1])
		elif d[k] != null or not (get(k) is Dictionary or get(k) is Array):
			set(k, d[k])
	return true


func _say(s: String) -> void:
	log.append({"text": s, "q": quarter, "clock": clock, "score": score.duplicate(), "kind": "note"})


func offense() -> Dictionary:
	return teams[poss]


func defense() -> Dictionary:
	return teams[1 - poss]


## A kickoff (to start a half, and after every score): mostly a touchback at the 25, otherwise a
## return to somewhere around the 15-40, now and then a long one. Not played out: rolled.
## Returns a line for the log.
## Special teams. With career robots the kicker's and punter's Leg (with his leg parts) sets
## how far it goes, and the return comes from the receiving side's best returner against the
## kicking side's coverage; without them, everyone is a 60.
func _specialist(t: int, s: String) -> Dictionary:
	return (teams[t].get("special", {}) as Dictionary).get(s, {})


func _leg(t: int, s: String) -> float:
	var r := _specialist(t, s)
	return Robot.kick_skill(r, "leg")


## The roster slot of a robot of team t ("" if he isn't a starter).
func _slot_of(t: int, rob: Dictionary) -> String:
	var roster: Dictionary = teams[t].get("roster", {})
	for s in roster:
		if roster[s] == rob or (not rob.is_empty() and String((roster[s] as Dictionary).get("id", "-")) == String(rob.get("id", "+"))):
			return s
	# a bench robot (a named returner, or one on the special teams): his own line, "B:<id>"
	if not rob.is_empty() and rob.has("id"):
		for b in teams[t].get("bench", []):
			if String((b as Dictionary).get("id", "-")) == String(rob["id"]):
				return "B:" + String(rob["id"])
		for sp in (teams[t].get("special", {}) as Dictionary).values():
			if String((sp as Dictionary).get("id", "-")) == String(rob["id"]):
				return "B:" + String(rob["id"])
	return ""


## Return numbers, for the team and the man: kr/pr count, yards, longest, touchdowns.
func _return_stat(team: int, rob: Dictionary, kick: bool, yds: float, td: bool) -> void:
	var st: Dictionary = stats[team]
	var p := "kr" if kick else "pr"
	st[p] = int(st.get(p, 0)) + 1
	st[p + "_yds"] = float(st.get(p + "_yds", 0.0)) + yds
	st[p + "_long"] = maxf(float(st.get(p + "_long", 0.0)), yds)
	if td:
		st[p + "_td"] = int(st.get(p + "_td", 0)) + 1
	var sl := _slot_of(team, rob)
	if sl != "":
		_add(team, sl, p)
		_add(team, sl, p + "yd", yds)
		_long(team, sl, p + "long", yds)
		if td:
			_add(team, sl, p + "td")


## Who fields it: the man you named for kick or punt returns (if he can play), else the
## coach's choice - the fastest pair of sure hands among the starters.
func _returner(t: int, kind := "") -> Dictionary:
	var want := String((teams[t].get("returners", {}) as Dictionary).get("kick" if kind == "kickoff" else "punt", "")) if kind != "" else ""
	if want != "":
		for r0 in (teams[t].get("roster", {}) as Dictionary).values() + (teams[t].get("bench", []) as Array):
			if String(r0.get("id", "")) == want and Robot.can_play(r0):
				return r0
	return best_returner(t)


func best_returner(t: int) -> Dictionary:
	var best := {}
	var bs := -1.0
	var roster: Dictionary = teams[t].get("roster", {})
	for s in roster:
		var r: Dictionary = roster[s]
		if String(r.get("group", "")) in ["RB", "WR", "CB"] and Robot.can_play(r):
			# the job usually goes to a fast receiver: sure hands to field it, speed to take it back
			var v := Robot.eff(r, "speed") + 0.4 * (Robot.eff(r, "hands") if Robot.keys(r).has("hands") else 50.0)
			if String(r["group"]) == "WR":
				v += 25.0
			if v > bs:
				bs = v
				best = r
	return best


## How much better the returner is than the coverage (about -1..1).
func _return_edge(receiver: int) -> float:
	var ret := _returner(receiver, String(return_due.get("kind", "")))
	var rv := (Robot.eff(ret, "speed") - 60.0) / 40.0 if not ret.is_empty() else 0.0
	var cov := 0.0
	var n := 0
	var roster: Dictionary = teams[1 - receiver].get("roster", {})
	for s in roster:
		if String(roster[s].get("group", "")) in ["LB", "S", "CB"]:
			cov += (Robot.eff(roster[s], "speed") - 60.0) / 40.0
			n += 1
	return clampf(rv - (cov / n if n > 0 else 0.0), -1.0, 1.0)


func _who(r: Dictionary, fallback: String) -> String:
	return ("#%d %s" % [int(r["number"]), r["name"]]) if not r.is_empty() else fallback


## A kickoff is owed: the kicking side calls it (deep, squib or onside) as the next snap, and
## the kick and the return are then played out on the field.
var kick_due := {}


func _kickoff(receiver: int) -> String:
	poss = receiver
	return_due = {}
	kick_due = {"receiver": receiver}
	yl = 25.0
	down = 1
	to_go = 10.0
	ball_x = 0.0
	var text := "%s kick off to %s." % [teams[1 - receiver]["name"], teams[receiver]["name"]]
	_say(text)
	return text


const KICKS := {"deep": "Deep kick", "deep_left": "Deep kick left", "deep_right": "Deep kick right", "squib": "Squib kick", "onside": "Onside kick"}
const RETURNS := {"decide": "Returner decides", "middle": "Return middle", "left": "Return left", "right": "Return right",
	"fair": "Fair catch", "block": "Block the punt"}
const PUNTS := {"punt": "Punt", "coffin": "Coffin corner", "pooch": "Pooch punt"}


## What the kicking side's coach calls: onside only when it is late and he must have the ball.
func coach_kick() -> String:
	var kicker := 1 - int(kick_due.get("receiver", poss))
	var diff: int = score[kicker] - score[1 - kicker]
	if quarter == 4 and clock < 180.0 and diff < 0 and diff >= -14:
		return "onside"
	var r := rng.randf()
	return "deep" if r < 0.7 else ("deep_left" if r < 0.85 else "deep_right")


## What the returning side's coach calls: mostly he leaves it to the returner; now and then on
## a punt he sends everyone after the kick.
func coach_return() -> String:
	var rd := return_due
	if String(rd.get("mode", "return")) == "down":
		return "decide"          # coming down inside the five: he lets it go
	if bool(rd.get("pooch", false)):
		return "fair"
	if String(rd.get("kind", "")) == "punt" and rng.randf() < 0.1:
		return "block"
	return "decide"


func _do_kickoff(kind: String) -> Dictionary:
	var receiver := int(kick_due["receiver"])
	var kicker := 1 - receiver
	kick_due = {}
	var leg := _leg(kicker, "K")
	var k := _who(_specialist(kicker, "K"), teams[kicker]["name"])
	var who: String = teams[receiver]["name"]
	var text := ""
	poss = receiver
	down = 1
	to_go = 10.0
	ball_x = 0.0
	match kind:
		"onside":
			# played out on the field: a big hop ten-odd yards, both sides diving for it
			yl = 45.0
			return_due = {"kind": "kickoff", "kicker": kicker, "catch": 40.0, "from_los": 25.0, "back": 0.5,
				"ground": "onside", "roll": rng.randf_range(11.0, 14.0), "aim_x": rng.randf_range(8.0, 16.0) * (1.0 if rng.randf() < 0.5 else -1.0)}
			text = "%s tries the ONSIDE KICK..." % k
			_new_drive()
		"squib":
			var c := clampf(roundf(rng.randfn(22.0, 5.0)), 10.0, 34.0)
			yl = c
			return_due = {"kind": "kickoff", "kicker": kicker, "catch": c, "from_los": 65.0 - c, "back": 0.5,
				"ground": "squib", "roll": rng.randf_range(32.0, 44.0), "aim_x": rng.randf_range(-7.0, 7.0)}
			text = "%s squibs it along the ground." % k
			_new_drive()
		_:
			# deep: further with a big leg; caught deep in the end zone, a knee is a touchback.
			# Deep left or right: toward a sideline, so the returner has the boundary for an extra
			# man - a little shorter, and an inaccurate kicker can put it out of bounds (their 40)
			var aside := 0.0 if kind == "deep" else (-1.0 if kind == "deep_left" else 1.0)
			var c := clampf(roundf(rng.randfn(3.0 - (leg - 60.0) * 0.2, 5.0)), -8.0, 15.0)
			var acc := Robot.kick_skill(_specialist(kicker, "K"), "accuracy")
			if aside != 0.0 and rng.randf() < clampf(0.07 - (acc - 60.0) * 0.002, 0.01, 0.15):
				text = "%s kicks it deep %s - and OUT OF BOUNDS. %s ball at their 40." % [k, "left" if aside < 0.0 else "right", who]
				yl = 40.0
				_new_drive()
				var eo := {"kind": "kickoff", "text": text, "call": KICKS.get(kind, kind)}
				_say(text)
				_log_play(eo)
				return eo
			yl = maxf(c, 1.0)
			return_due = {"kind": "kickoff", "kicker": kicker, "catch": c, "from_los": 65.0 - c, "back": 0.5, "hang": 4.4,
				"x": aside * rng.randf_range(11.0, 15.0)}
			text = "%s kicks it deep%s." % [k, "" if aside == 0.0 else (" left" if aside < 0.0 else " right")]
			_new_drive()
	var e := {"kind": "kickoff", "text": text, "call": KICKS.get(kind, kind)}
	_say(text)
	_log_play(e)
	return e


## "own 32" / "50" / "Blue 40", from the side with the ball.
func _spot_text(y: float, side: int) -> String:
	if absf(y - 50.0) < 0.5:
		return "50"
	if y < 50.0:
		return "%s %d" % [teams[side]["name"], int(round(y))]
	return "%s %d" % [teams[1 - side]["name"], int(round(100.0 - y))]


## The other side takes over where the ball is (the offense's yard line `spot`).
func _take_over(spot: float) -> void:
	poss = 1 - poss
	yl = clampf(100.0 - spot, 1.0, 99.0)
	down = 1
	to_go = minf(10.0, 100.0 - yl)
	_new_drive()


func _new_drive() -> void:
	if not drive.is_empty():
		drives.append(drive)
	drive = {"team": poss, "start": yl, "plays": 0, "yards": 0.0, "result": ""}


## What the side on offense / defense picks with, right now.
func calling_for(on_offense: bool) -> String:
	return String((offense() if on_offense else defense()).get("calling", "coach"))


## `choice` carries a person's picks: {off: {text, play}} / {def: {text, play}}.
## A side set to "pick" with no choice given plays a made-up play (as in a batch).
func next_snap(choice: Dictionary = {}) -> Dictionary:
	if over:
		return {"kind": "over"}
	_track_ovr(false)
	# a touchdown's try comes first - even when the clock ran out on the scoring play
	if not try_due.is_empty():
		return _do_try(String(choice.get("try", coach_try())))
	if not kick_due.is_empty():
		return _do_kickoff(String(choice.get("kickoff", coach_kick())))
	if not return_due.is_empty():
		return _return_snap(String(choice.get("return", coach_return())))
	var oc: Coach = offense()["coach"]
	var dc: Coach = defense().get("dcoach", defense()["coach"])
	var od := _coach_call(oc, true, poss)
	var dd := _coach_call(dc, false, 1 - poss)
	if calling_for(true) == "pick" and (choice.has("off") or choice.has("kick")):
		od = {"kind": "punt" if choice.has("kick") else "play", "play": od.get("play", ""), "punt": String(choice.get("kick", "punt"))}
		if od["play"] == "":
			od["play"] = Library.plays_for("offense")[0]
	if String(od["kind"]) == "kneel":
		return _kneel()
	if String(od["kind"]) == "field_goal" or (String(od["kind"]) == "punt" and String(od.get("punt", "")) == "field_goal"):
		return _field_goal()
	if String(od["kind"]) == "punt":
		return _punt(String(od.get("punt", "punt")) if PUNTS.has(String(od.get("punt", "punt"))) else "punt")
	var op: Play = Library.play(od["play"])
	var dp: Play = Library.play(dd.get("play", ""))
	if dp == null:
		dp = Library.play(Library.plays_for("defense")[0])
	pending = {"kind": "play", "off_text": "", "def_text": ""}
	var off_mode := calling_for(true)
	var def_mode := calling_for(false)
	if off_mode == "pick":
		off_mode = ""      # nobody to ask (a batch) or "let the coach call it": the coach's play
		if choice.has("off"):
			op = choice["off"]["play"]
			pending["off_text"] = choice["off"]["text"]
	if def_mode == "pick":
		def_mode = ""
		if choice.has("def"):
			dp = choice["def"]["play"]
			pending["def_text"] = choice["def"]["text"]
	match off_mode:
		"random":
			var o: Array = Library.plays_for("offense")
			op = Library.play(o[rng.randi() % o.size()])
		"generated":
			var g := PlayGen.offense(rng)
			op = g["play"]
			pending["off_text"] = g["text"]
	match def_mode:
		"random":
			var d: Array = Library.plays_for("defense")
			dp = Library.play(d[rng.randi() % d.size()])
		"generated":
			var g := PlayGen.defense(rng)
			dp = g["play"]
			pending["def_text"] = g["text"]
	var aud := _audibles(op, dp, off_mode == "" and calling_for(true) == "pick" and choice.has("off"), def_mode == "" and calling_for(false) == "pick" and choice.has("def"))
	op = aud["op"]
	dp = aud["dp"]
	if not (aud["notes"] as Array).is_empty():
		pending["audible"] = aud["notes"]
		pending["audibles"] = aud["list"]
		pending["set_edge"] = aud["set_edge"]
		if aud["op_changed"]:
			pending["off_text"] = ""
		if aud["dp_changed"]:
			pending["def_text"] = ""
	pending["off"] = op
	pending["def"] = dp
	pending["off_name"] = op.name
	pending["def_name"] = dp.name
	return pending


## ---- audibles --------------------------------------------------------------------------------
## With time on the play clock each side may check out of its call once. The offense goes
## first: the quarterback sees the defense's look and, if the numbers say his play is a bad
## match for it, checks to a better one. Then the defense, which sees only the formation, the
## down and distance and what has been working for the offense this game: if sweeps keep
## hurting it, it sets the edge; if its call is a bad match for what is likely coming, it checks.
## How often each notices goes with the IQ of whoever makes the call (QB / middle linebacker).
## A side whose play a person picked keeps it.

var trend := [{}, {}]      # offense team -> kind of play ("sweep", "inside run", "deep pass"...) -> [times, yards]


static func bucket_of(op: Play) -> String:
	var f := Play.features(op)
	if float(f.get("run", 0.0)) > 0.5:
		if float(f.get("qb_run", 0.0)) > 0.5:
			return "QB run"
		var x := absf(float(f.get("run_x", 0.0)))
		return "sweep" if x >= 6.0 else ("outside run" if x >= 2.5 else "inside run")
	return "deep pass" if float(f.get("deep", 0.0)) >= 14.0 else "short pass"


## The playbook play that looks most like `p` (itself, if it is one).
static func _like(p: Play) -> String:
	var names := Library.plays_for(p.side)
	if names.has(p.name):
		return p.name
	var f := Play.features(p)
	var best := ""
	var bd := INF
	for n in names:
		var d := Play.feature_distance(f, Play.features(Library.play(n)))
		if d < bd:
			bd = d
			best = n
	return best


func _iq_eye(t: int, slot: String) -> float:
	var r: Dictionary = (teams[t].get("roster", {}) as Dictionary).get(slot, {})
	if r.is_empty():
		return float(PlaySim.K.get("audible_eye", 0.2))
	var g := String(r.get("group", "QB"))
	return clampf(float(PlaySim.K.get("audible_eye", 0.2)) + (Robot.eff(r, "iq") - Robot.mean_for(g, "iq")) / 60.0, 0.05, 0.7)


func _audibles(op: Play, dp: Play, off_locked: bool, def_locked: bool) -> Dictionary:
	var out := {"op": op, "dp": dp, "notes": [], "list": [], "set_edge": false, "op_changed": false, "dp_changed": false}
	if not has_time():
		return out
	var need := need_yards()
	var names: Array = [teams[poss].get("club", Team.NAMES[poss]), teams[1 - poss].get("club", Team.NAMES[1 - poss])]
	# the offense reads the defense's look
	if not off_locked and rng.randf() < _iq_eye(poss, "QB"):
		var dl := _like(dp)
		var cur := PlayStats.pair_success(_like(op), dl, need)
		var scored: Array = []
		for n in Library.plays_for("offense"):
			if n == "QB Sneak" and need > 1.5:
				continue
			scored.append([PlayStats.pair_success(n, dl, need), n])
		var pick := _near_best(scored)
		var best: String = pick[1]
		var bp: float = pick[0]
		if best != "" and cur >= 0.0 and bp - cur >= float(PlaySim.K.get("audible_gap", 0.2)):
			out["op"] = Library.play(best)
			out["op_changed"] = true
			(out["list"] as Array).append({"team": poss, "side": "offense", "from": op.name, "to": best, "why": "against the %s look" % dl})
			(out["notes"] as Array).append("%s audible: out of %s into %s against the %s look" % [names[0], op.name, best, dl])
	# the defense reads the formation and the trend
	var dt := 1 - poss
	if not def_locked and rng.randf() < _iq_eye(dt, "MLB"):
		var tr: Dictionary = trend[poss]
		var sw: Array = tr.get("sweep", [0, 0.0])
		if int(sw[0]) >= 2 and float(sw[1]) / float(sw[0]) >= 5.0:
			out["set_edge"] = true
			(out["notes"] as Array).append("%s set the edge: the sweeps have been hurting them (%d for %.0f a carry)" % [names[1], int(sw[0]), float(sw[1]) / float(sw[0])])
		# how likely a run is, from what they can see
		var run_p := 0.5
		run_p += 0.2 if op.formation == "under center" else -0.1
		if to_go <= 3.0:
			run_p += 0.2
		elif to_go >= 8.0:
			run_p -= 0.25
		var runs := 0
		var all := 0
		for k in tr:
			all += int(tr[k][0])
			if String(k).ends_with("run") or k == "sweep":
				runs += int(tr[k][0])
		if all >= 4:
			run_p = lerpf(run_p, float(runs) / all, 0.4)
		run_p = clampf(run_p, 0.1, 0.9)
		var cur_d := _stop_vs(_like(dp), run_p, need)
		var scored_d: Array = []
		for n in Library.plays_for("defense"):
			scored_d.append([_stop_vs(n, run_p, need), n])
		var pick_d := _near_best(scored_d)
		var best_d: String = pick_d[1]
		var bs: float = pick_d[0]
		if best_d != "" and bs - cur_d >= float(PlaySim.K.get("audible_gap", 0.2)) * 0.7:
			out["dp"] = Library.play(best_d)
			out["dp_changed"] = true
			(out["list"] as Array).append({"team": dt, "side": "defense", "from": dp.name, "to": best_d, "why": "%s look" % ("a run" if run_p >= 0.55 else ("a pass" if run_p <= 0.45 else "a mixed"))})
			(out["notes"] as Array).append("%s check: out of %s into %s (%s look)" % [names[1], dp.name, best_d, "run" if run_p >= 0.55 else ("pass" if run_p <= 0.45 else "mixed")])
	return out


## One of the options within a few points of the best, at random (so a check is not always to
## the same play). [score, name]
func _near_best(scored: Array) -> Array:
	var top := -1e9
	for sc in scored:
		top = maxf(top, float(sc[0]))
	var near: Array = scored.filter(func(sc): return float(sc[0]) >= top - 0.05)
	return near[rng.randi() % near.size()] if not near.is_empty() else [top, ""]


## Is there time on the play clock to check out of a call? (Not in the hurry-up at the end of a
## half, when the side with the ball is level or behind.)
func has_time() -> bool:
	var trailing: bool = score[poss] <= score[1 - poss]
	return not (quarter in [2, 4] and clock < 120.0 and trailing)


## The person checks out of their call: `side` "offense"/"defense", into `card` ({play, text}).
func user_audible(team: int, side: String, card: Dictionary) -> void:
	var key := "off" if side == "offense" else "def"
	var was: Play = pending[key]
	var np: Play = card["play"]
	pending[key] = np
	pending[key + "_name"] = np.name
	pending[key + "_text"] = String(card.get("text", ""))
	var nm: String = teams[team].get("club", Team.NAMES[team])
	var notes: Array = pending.get("audible", [])
	notes.append("%s audible: out of %s into %s" % [nm, was.name, np.name])
	pending["audible"] = notes
	var lst: Array = pending.get("audibles", [])
	lst.append({"team": team, "side": side, "from": was.name, "to": np.name, "why": "your call"})
	pending["audibles"] = lst


## Chance a defense stops the measured plays short of `need`, runs weighted by `run_p`.
func _stop_vs(dn: String, run_p: float, need: float) -> float:
	var rs := 0.0
	var rn := 0
	var ps := 0.0
	var pn := 0
	for n in Library.plays_for("offense"):
		var p := PlayStats.pair_success(n, dn, need)
		if p < 0.0:
			continue
		if (Library.play(n) as Play).kind == "run":
			rs += 1.0 - p
			rn += 1
		else:
			ps += 1.0 - p
			pn += 1
	return run_p * rs / maxf(rn, 1) + (1.0 - run_p) * ps / maxf(pn, 1)


## A PlaySim for the pending call.
func make_sim() -> PlaySim:
	var ctx := {"yl": yl, "down": down, "to_go": to_go, "ball_x": ball_x, "quarter": quarter, "clock": clock,
		"score_diff": score[poss] - score[1 - poss],
		# a play you called runs the way its card is drawn: only coaches' calls are flipped
		"no_flip": calling_for(true) == "pick" or pending.has("return")}
	var seed_v := rng.randi()
	var off := offense()
	var dfn := defense()
	if pending.has("return"):
		# special teams: the returner and a return team, and the coverage, drawn from the bench
		# and the starters who play special teams (not the quarterback or the linemen first)
		var ret := _returner(poss, String((pending["return"] as Dictionary).get("kind", "")))
		if off.has("roster") and not ret.is_empty():
			off = off.duplicate()
			off["roster"] = _special_unit(poss, "return", ret)
		if dfn.has("roster"):
			dfn = dfn.duplicate()
			dfn["roster"] = _special_unit(1 - poss, "cover", {})
			# the kicker (or the punter) is out there too: he takes the free safety's spot
			var spec := _specialist(1 - poss, "P" if String(pending["return"].get("kind", "")) == "punt" else "K")
			if not spec.is_empty() and float(PlaySim.K.get("show_kicker", 1.0)) > 0.0:
				dfn["roster"]["FS"] = spec
	if pending.has("fg"):
		# the field goal unit: the kicker lines up in the back's spot, the quarterback holds
		var kr := _specialist(poss, "K")
		if off.has("roster") and not kr.is_empty():
			off = off.duplicate()
			off["roster"] = (off["roster"] as Dictionary).duplicate()
			off["roster"]["RB"] = kr
	else:
		ctx["set_edge"] = bool(pending.get("set_edge", false))
		ctx["kickoff"] = pending.has("return") and String(pending["return"].get("kind", "")) == "kickoff"
	# the recipe for the replay: copies of both sides' robots as they lined up (the play knocks
	# parts off the real ones), the calls, the situation and the dice
	last_play = {"off": _frozen(off), "dfn": _frozen(dfn), "ctx": ctx.duplicate(true), "seed": seed_v,
		"pending": pending.duplicate(true), "poss": poss, "yl": yl, "to_go": to_go}
	return _build_sim(off, dfn, ctx, seed_v, pending)


## The last play, to run again for the replay (the real game is not touched: its own copies).
var last_play := {}


func replay_sim() -> PlaySim:
	if last_play.is_empty():
		return null
	var lp := last_play
	return _build_sim(_frozen(lp["off"]), _frozen(lp["dfn"]), (lp["ctx"] as Dictionary).duplicate(true), int(lp["seed"]), lp["pending"])


static func _frozen(team: Dictionary) -> Dictionary:
	var d := team.duplicate()
	if d.has("roster"):
		var ros := {}
		for k in d["roster"]:
			ros[k] = (d["roster"][k] as Dictionary).duplicate(true)
		d["roster"] = ros
	return d


func _build_sim(off: Dictionary, dfn: Dictionary, ctx: Dictionary, seed_v: int, pend: Dictionary) -> PlaySim:
	var sim := PlaySim.new()
	var r := RandomNumberGenerator.new()
	r.seed = seed_v
	if pend.has("fg"):
		sim.setup(off, dfn, pend["off"], pend["def"], ctx, r)
		sim.start_fg(float(pend["fg"]["p"]))
		return sim
	sim.setup(off, dfn, pend["off"], pend["def"], ctx, r)
	if pend.has("return") and pend["return"].has("ground"):
		var gd: Dictionary = pend["return"]
		sim.place_kicker(Vector2(0.0, float(gd["from_y"]) + 1.2))
		sim.start_ground_kick(Vector2(0.0, float(gd["from_y"])), String(gd["ground"]), float(gd["roll"]), float(gd["aim_x"]))
	elif pend.has("return") and String(pend["return"].get("kind", "")) == "punt":
		# a punt is played from the snap: the punter fourteen yards deep, the rush can block it
		var pd: Dictionary = pend["return"]
		sim.start_punt(float(pd.get("hang", 3.5)), bool(pd.get("fair", false)), bool(pd.get("low", false)), String(pd.get("mode", "return")), float(pd.get("side", 1.0)), bool(pd.get("block", false)), bool(pd.get("decide", false)))
	elif pend.has("return"):
		var rd: Dictionary = pend["return"]
		sim.place_kicker(Vector2(0.0, float(rd["from_y"]) + 1.2))
		sim.start_kick(Vector2(0.0, float(rd["from_y"])), float(rd.get("hang", 3.5)), bool(rd.get("fair", false)), bool(rd.get("low", false)), bool(rd.get("decide", false)))
	return sim


## A special-teams unit for side t: "return" (the offense slots, the returner in the RB spot)
## or "cover" (the defense slots). Healthy bench robots go first, then starters from the
## positions that usually play special teams; each slot takes the best-suited body available.
const ST_WANT := {
	"return": {"LT": ["OL", "DL", "TE", "LB"], "LG": ["OL", "DL", "TE", "LB"], "C": ["OL", "DL", "TE", "LB"],
		"RG": ["OL", "DL", "TE", "LB"], "RT": ["OL", "DL", "TE", "LB"], "TE": ["TE", "LB", "RB"], "QB": ["LB", "S", "TE"],
		"WR1": ["WR", "CB", "S", "RB"], "WR2": ["WR", "CB", "S", "RB"], "WR3": ["RB", "WR", "CB", "S"]},
	"cover": {"DE1": ["LB", "DL", "TE"], "DT1": ["DL", "LB", "TE"], "DT2": ["DL", "LB", "TE"], "DE2": ["LB", "DL", "TE"],
		"OLB1": ["LB", "S", "RB"], "MLB": ["LB", "S", "TE"], "OLB2": ["LB", "S", "RB"], "CB1": ["CB", "WR", "S"],
		"CB2": ["CB", "WR", "S"], "FS": ["S", "CB", "LB"], "SS": ["S", "LB", "CB"]},
}
const ST_STARTERS := ["LB", "S", "TE", "RB", "CB", "WR", "DL", "OL"]


func _special_unit(t: int, role: String, ret: Dictionary) -> Dictionary:
	var tm: Dictionary = teams[t]
	var pool: Array = []
	for b in tm.get("bench", []):
		if Robot.can_play(b) and not is_same(b, ret):
			pool.append(b)
	var starters: Array = []
	for s0 in tm["roster"]:
		var r0: Dictionary = tm["roster"][s0]
		if String(r0.get("group", "")) != "QB" and not is_same(r0, ret) and Robot.can_play(r0):
			starters.append(r0)
	starters.sort_custom(func(a1, b1): return ST_STARTERS.find(String(a1["group"])) < ST_STARTERS.find(String(b1["group"])))
	pool.append_array(starters)
	var unit := {}
	var used := {}
	var want: Dictionary = ST_WANT[role]
	for slot in want:
		var best := {}
		var best_rank := 99
		for cand in pool:
			if used.has(String(cand["id"])):
				continue
			var rank := (want[slot] as Array).find(String(cand["group"]))
			if rank < 0:
				rank = 9
			if rank < best_rank:
				best_rank = rank
				best = cand
		if best.is_empty():
			best = (tm["roster"] as Dictionary).get(slot, {})
		used[String(best.get("id", ""))] = true
		unit[slot] = best
	if role == "return":
		unit["RB"] = ret
	return unit


## ---- kick and punt returns, played out ----------------------------------------------------------
var return_due := {}       # set by a kickoff or punt that is fielded: the next snap is the return


func _return_snap(call := "middle") -> Dictionary:
	var rd := return_due
	return_due = {}
	var punt_k := String(rd["kind"]) == "punt"
	if call == "block" and not punt_k:
		call = "decide"
	if call == "fair" and rd.has("ground"):
		call = "middle"            # no fair catch on a ball along the ground
	if call == "decide":
		# the returner's own call: a knee deep in the end zone; inside his ten on a punt, a fair
		# catch; otherwise he runs it back - unless the coverage is on him as it comes down
		if not punt_k and float(rd["catch"]) <= -3.0 and not rd.has("ground"):
			call = "fair"
		elif punt_k and float(rd["catch"]) < 6.0:
			# coming down inside his six it will likely bounce into the end zone: he lets it go
			# for the touchback (the coverage may yet down it short of the goal line)
			call = "fair"
			rd["mode"] = "down"
		else:
			rd["decide"] = true
	# a deep punt (coming down inside the five) is let go unless the return call says otherwise:
	# call a return or a fair catch and he fields it where it comes down
	if String(rd.get("mode", "return")) == "down" and call in ["middle", "left", "right", "fair", "block"]:
		rd["mode"] = "return"
	rd["block"] = call == "block"
	rd["call"] = call
	rd["fair"] = call == "fair"
	var catch_y := float(rd["catch"])
	var depth := float(rd["from_los"])
	var los := catch_y + depth
	rd["from_y"] = minf(float(rd.get("back", 0.5)), 99.5 - los)
	var kr := PlayGen.kick_return(rng, depth, 1.0, call, "punt" if String(rd["kind"]) == "punt" else ("onside" if String(rd.get("ground", "")) == "onside" else "kickoff"), float(rd.get("x", 0.0)))
	yl = los
	down = 1
	to_go = 10.0
	ball_x = 0.0
	var nm := ("Kickoff" if String(rd["kind"]) == "kickoff" else "Punt") + " · " + String(RETURNS.get(call, call)).to_lower()
	pending = {"kind": "play", "return": rd, "off": kr["off"], "def": kr["def"], "off_name": nm, "def_name": "Coverage",
		"off_text": "", "def_text": ""}
	return pending


## A squib or onside kick that nobody on the receiving side ran back: the kicking side fell on
## it, it rolled out of bounds (their ball at the 40) or it died on the turf (their ball there).
## Empty when the receiving side fielded it and the return goes on as usual.
func _ground_kick_end(sim: PlaySim, rd: Dictionary) -> Dictionary:
	var r: Dictionary = sim.result
	var why := String(r["why"])
	var team := poss
	var kicker := 1 - team
	var spot := clampf(yl + float(r["y"]), 1.0, 99.0)
	var kind := "Onside kick" if String(rd["ground"]) == "onside" else "Squib kick"
	var e := {"kind": "play", "team": team, "off": kind, "def": "Coverage", "gain": 0.0, "why": why, "return": true,
		"down": 1, "to_go": 10.0, "yl": spot}
	_tick(float(r["t"]), true)
	if why == "kick_recovered":
		var st: Dictionary = stats[team]
		st["turnovers"] = int(st["turnovers"]) + 1
		drive["result"] = "onside" if kind == "Onside kick" else "muffed kick"
		ball_x = clampf(float(r["x"]), -HASH, HASH)
		_take_over(spot)
		e["text"] = "%s - and %s RECOVER it at the %s!" % [kind, teams[kicker]["name"], _spot_text(yl, poss)]
	elif why == "kick_out" or (why in ["kick_dead", "whistle"] and r["carrier"] == ""):
		yl = 40.0 if why == "kick_out" else maxf(spot, 1.0)
		down = 1
		to_go = 10.0
		ball_x = clampf(float(r["x"]), -HASH, HASH)
		e["text"] = "%s %s - %s ball at the %s." % [kind, "rolls out of bounds" if why == "kick_out" else "dies on the turf",
			teams[team]["name"], _spot_text(yl, team)]
	else:
		return {}
	e["down_event"] = ""
	_say(String(e["text"]))
	_log_play(e)
	pending = {}
	return e


func _finish_return(sim: PlaySim) -> Dictionary:
	var r: Dictionary = sim.result
	var rd: Dictionary = pending["return"]
	var team := poss
	var st: Dictionary = stats[team]
	if String(r["why"]) in ["punt_out", "punt_downed"]:
		var at2 := yl + float(r["y"])
		_tick(float(r["t"]), true)
		var tb := at2 <= 0.0
		yl = 20.0 if tb else clampf(at2, 1.0, 99.0)
		down = 1
		to_go = 10.0
		ball_x = 0.0 if tb else clampf(float(r["x"]), -HASH, HASH)
		var what := "Touchback" if tb else ("Out of bounds" if String(r["why"]) == "punt_out" else "Downed")
		if tb:
			st["tb"] = int(st.get("tb", 0)) + 1
		else:
			# not returned: let go and downed, or out of bounds - it still counts on the sheet
			st["let_go"] = int(st.get("let_go", 0)) + 1
		var eo := {"kind": "play", "team": team, "off": "Punt", "def": "Coverage", "gain": 0.0, "why": String(r["why"]), "return": true,
			"down": 1, "to_go": 10.0, "yl": yl, "text": "%s: %s ball %s." % [what, teams[team]["name"], _spot_text(yl, team)]}
		_log_play(eo)
		return eo
	if String(r["why"]) == "punt_blocked":
		# blocked: the ball is the receiving side's where it was blocked
		var by := String(r["stat"].get("punt_blocked_by", ""))
		var at := clampf(yl + float(r["y"]), 1.0, 99.0)
		_tick(float(r["t"]), true)
		stats[1 - team]["punts"] = int(stats[1 - team]["punts"]) + 1
		drive["result"] = "blocked punt"
		if by != "":
			_add(team, by, "bat")
		yl = at
		down = 1
		to_go = 10.0
		ball_x = clampf(float(r["x"]), -HASH, HASH)
		var eb := {"kind": "play", "team": team, "off": "Punt rush", "def": "Punt", "gain": 0.0, "why": "punt_blocked", "return": true,
			"down": 1, "to_go": 10.0, "yl": at, "text": "PUNT BLOCKED%s! %s ball %s." % [(" by " + by) if by != "" else "", teams[team]["name"], _spot_text(at, team)]}
		_log_play(eb)
		return eb
	var catch_y := float(rd["catch"])
	var spot := yl + float(r["y"])
	if rd.has("ground"):
		var gr := _ground_kick_end(sim, rd)
		if not gr.is_empty():
			return gr
		catch_y = yl + float((r["stat"] as Dictionary).get("field_y", r["y"]))
	var ret_yds := spot - catch_y
	if String(r["why"]) == "fair" or (spot <= 0.0 and r["turnover"] == ""):
		# a fair catch, a knee in the end zone, or downed in it: no return
		var kick := String(rd["kind"]) == "kickoff"
		var at := (25.0 if kick else 20.0) if catch_y <= 0.0 or spot <= 0.0 else catch_y
		var what := ("Touchback" if catch_y <= 0.0 or spot <= 0.0 else "Fair catch")
		if what == "Touchback":
			st["tb"] = int(st.get("tb", 0)) + 1
		else:
			st["fc"] = int(st.get("fc", 0)) + 1
			var fsl := _slot_of(team, _returner(team, String(rd["kind"])))
			if fsl != "":
				_add(team, fsl, "fc")
		yl = at
		down = 1
		to_go = 10.0
		ball_x = 0.0
		var e0 := {"kind": "play", "team": team, "off": "Return", "def": "Coverage", "gain": 0.0, "why": "fair", "return": true,
			"text": "%s: %s, %s ball at the %s." % [what, _who(_returner(team, String(rd["kind"])), teams[team]["name"]), teams[team]["name"], _spot_text(yl, team)], "down": 1, "to_go": 10.0, "yl": at}
		_tick(float(r["t"]), true)
		e0["down_event"] = ""
		_log_play(e0)
		pending = {}
		return e0
	var who := _who(_returner(team, String(rd["kind"])), teams[team]["name"])
	var nm := "Kick return" if String(rd["kind"]) == "kickoff" else "Punt return"
	if rd.has("ground"):
		# whoever fell on the bouncing ball runs it back
		var fs := String((r["stat"] as Dictionary).get("fielder", ""))
		if fs != "" and sim.by_slot.has("o:" + fs):
			who = _who(sim.by_slot["o:" + fs].robot, who)
		nm = "Onside kick" if String(rd["ground"]) == "onside" else "Squib kick"
		who += " fields it on the bounce and"
	if String(rd.get("call", "middle")) in ["left", "right"]:
		nm += " (%s)" % rd["call"]
	elif bool(rd.get("block", false)):
		nm += " (after the block try)"
	st["ret_yds"] = float(st.get("ret_yds", 0.0)) + ret_yds
	st["returns"] = int(st.get("returns", 0)) + 1
	var ret_rob := _returner(team, String(rd["kind"]))
	if rd.has("ground"):
		var fs2 := String((r["stat"] as Dictionary).get("fielder", ""))
		if fs2 != "" and sim.by_slot.has("o:" + fs2):
			ret_rob = sim.by_slot["o:" + fs2].robot
	_return_stat(team, ret_rob, String(rd["kind"]) == "kickoff", ret_yds, r["turnover"] == "" and (bool(r["td"]) or spot >= 100.0))
	var e := {"kind": "play", "team": team, "off": nm, "def": "Coverage", "gain": ret_yds, "why": r["why"], "text": "",
		"down": 1, "to_go": 10.0, "yl": catch_y, "return": true}
	down_event = ""
	var elapsed := float(r["t"])
	if r["turnover"] != "":
		st["turnovers"] = int(st["turnovers"]) + 1
		st["fumbles"] = int(st["fumbles"]) + 1
		e["text"] = "%s: %s FUMBLES on the return - the kicking team has it!" % [nm, who]
		drive["result"] = "fumble"
		_tick(elapsed, true)
		ball_x = clampf(float(r["x"]), -HASH, HASH)
		_take_over(clampf(spot, 1.0, 99.0))
	elif r["td"] or spot >= 100.0:
		st["td"] = int(st["td"]) + 1
		drive["result"] = "return TD"
		e["text"] = "%s: %s takes it ALL THE WAY - TOUCHDOWN! (%d yards)" % [nm, who, int(round(100.0 - catch_y))]
		r["td"] = true
		var tdt := _touchdown(team)
		_tick(elapsed, true)
		e["text"] += " " + tdt
	else:
		yl = clampf(spot, 1.0, 99.0)
		down = 1
		to_go = minf(10.0, 100.0 - yl)
		ball_x = clampf(float(r["x"]), -HASH, HASH)
		e["text"] = "%s: %s brings it %s %d yards to the %s." % [nm, who, "back" if ret_yds >= 0.0 else "BACKWARDS", int(round(absf(ret_yds))), _spot_text(yl, team)]
		if (r["stat"] as Dictionary).has("tackler_who"):
			e["text"] = String(e["text"]).trim_suffix(".") + " (tackled by %s)." % String(r["stat"]["tackler_who"])
		if ret_yds >= 20.0:
			st["explosive"] = int(st["explosive"]) + 1
		_tick(elapsed, true)
	e["down_event"] = down_event
	_log_play(e)
	pending = {}
	return e


func _coach_call(c: Coach, on_offense: bool, team: int, count := true) -> Dictionary:
	var out := {"kind": "", "play": ""}
	var rules: Array = c.offense_rules if on_offense else c.defense_rules
	var act := func(id: String, a: Array) -> bool:
		match id:
			"call":
				var opts: Array = []
				for n in a[0]:
					var p: Play = Library.play(n)
					if p != null and p.side == ("offense" if on_offense else "defense"):
						opts.append(n)
				if opts.is_empty():
					return false
				out["kind"] = "play"
				out["play"] = opts[rng.randi() % opts.size()]
				return true
			"call_best", "call_best_pass", "call_best_run":
				# by the numbers: a play not clearly worse than the best at this distance
				var names: Array = []
				for n in Library.plays_for("offense" if on_offense else "defense"):
					var p: Play = Library.play(n)
					if p == null:
						continue
					if id == "call_best_run" and p.kind != "run":
						continue
					if id == "call_best_pass" and p.kind == "run":
						continue
					names.append(n)
				# lean towards what the other side has actually been calling this game
				var seen := {}
				for nm in calls[1 - team]:
					seen[nm] = int(calls[1 - team][nm][0])
				var best := PlayStats.best_of(names, need_yards(), not on_offense, seen)
				if best.is_empty():
					return false
				out["kind"] = "play"
				out["play"] = best[rng.randi() % best.size()][0]
				return true
			"punt":
				if not on_offense:
					return false
				out["kind"] = "punt"
				return true
			"field_goal":
				if not on_offense or fg_distance() > fg_range(poss) + 3.0:
					return false     # out of his range: the next rule decides
				out["kind"] = "field_goal"
				return true
			"kneel":
				return false     # nobody takes a knee in this game: the next rule decides
			"go_for_it":
				return true
		return false
	var sense := func(id: String, a: Array) -> bool:
		return _coach_sense(id, a, team, on_offense)
	# offense rule lines are counted as "12", the defense's as "d12" (it may be another file)
	var tal := {}
	out["line"] = Dsl.run(rules, sense, act, {}, 0.0, Coach.MODIFIERS, tal)
	if count:
		for k in tal:
			var key := str(k) if on_offense else "d%s" % str(k)
			coach_tally[team][key] = int(coach_tally[team].get(key, 0)) + int(tal[k])
	if out["kind"] == "":
		var opts := Library.plays_for("offense" if on_offense else "defense")
		out["kind"] = "play"
		out["play"] = opts[rng.randi() % opts.size()]
	return out


## Which card in a dealt hand the coach would call: his own call from the playbook, matched to
## the closest play in the hand. {index, call} - call is the playbook play he had in mind.
func coach_suggest(on_offense: bool, hand: Array) -> Dictionary:
	var team := poss if on_offense else 1 - poss
	var c: Coach = offense()["coach"] if on_offense else defense().get("dcoach", defense()["coach"])
	var d := _coach_call(c, on_offense, team, false)
	if String(d.get("kind", "")) == "punt":
		return {"index": -1, "call": "punt", "why": _rule_text(c, on_offense, int(d.get("line", -1)))}
	if String(d.get("kind", "")) == "field_goal":
		return {"index": -1, "call": "field_goal", "why": _rule_text(c, on_offense, int(d.get("line", -1)))}
	var want: Play = Library.play(String(d.get("play", "")))
	if want == null:
		return {"index": -1, "call": String(d.get("kind", ""))}
	# which of his rules decided it, in his own words
	var why := "nothing special: his usual mix"
	for rr in (c.offense_rules if on_offense else c.defense_rules):
		if int(rr["line"]) == int(d.get("line", -1)):
			why = String(rr["text"])
	# his rules pick what kind of play he wants (a run, a deep shot, a blitz...); from the cards
	# of that kind he takes the one that grades best here - the shape only breaks ties, and if
	# no card is of that kind, the nearest in shape
	# only a rule of his that asks for a kind of play holds him to it; his usual mix (or "call the
	# best play") just takes the best card in the hand
	var strict := why != "nothing special: his usual mix" and not why.to_lower().contains("best")
	var fw := Play.features(want)
	var best := -1
	var best_s := -INF
	var close := -1
	var close_d := INF
	for i in hand.size():
		var hp: Play = hand[i]["play"]
		var dist := Play.feature_distance(fw, Play.features(hp))
		if dist < close_d:
			close_d = dist
			close = i
		if strict and hp.kind != want.kind:
			continue
		var gd := hand_grade(hp, on_offense)
		var sc := (float(gd.get("p", 0.0)) if not gd.is_empty() else 0.0) - dist * 0.001
		if sc > best_s:
			best_s = sc
			best = i
	if best < 0:
		best = close
	return {"index": best, "call": want.name, "why": why, "grade": PlayStats.grade(want.name, need_yards(), not on_offense), "need": need_yards()}


## A grade for any dealt card: the playbook play it is closest to, graded for this down and
## distance (PlayStats keeps its numbers by playbook play). {} if none fits.
func hand_grade(p: Play, on_offense: bool) -> Dictionary:
	var g0 := PlayStats.grade(p.name, need_yards(), not on_offense)
	if not g0.is_empty():
		return g0
	var best := nearest_name(p, on_offense)
	return PlayStats.grade(best, need_yards(), not on_offense) if best != "" else {}


## The playbook play a card is most like (by shape: kind, routes, depth, run hole...).
## The playbook plays' shapes, worked out once (kept until a play's text changes in the editor):
## grading a Recommended hand looks up 24 cards against every playbook play, and working the
## shapes out afresh each time took a third of a second a hand - seconds on a phone.
static var _feat_cache := {}


static func _lib_features(nm: String, lp: Play) -> Dictionary:
	var c: Variant = _feat_cache.get(nm)
	if c is Array and String(c[0]) == lp.source:
		return c[1]
	var f := Play.features(lp)
	_feat_cache[nm] = [lp.source, f]
	return f


func nearest_name(p: Play, on_offense: bool) -> String:
	var fp := Play.features(p)
	var best := ""
	var best_d := INF
	for nm in Library.plays_for("offense" if on_offense else "defense"):
		var lp: Play = Library.play(nm)
		if lp == null:
			continue
		var d := Play.feature_distance(fp, _lib_features(nm, lp))
		if d < best_d:
			best_d = d
			best = nm
	return best


func _rule_text(c: Coach, on_offense: bool, line: int) -> String:
	for rr in (c.offense_rules if on_offense else c.defense_rules):
		if int(rr["line"]) == line:
			return String(rr["text"])
	return ""


## The yards that make this a successful play - the usual football measure: 40% of the
## distance on first down, 60% on second, all of it on third and fourth (never past the goal line).
func need_yards() -> float:
	var share: float = [1.0, 0.4, 0.6, 1.0, 1.0][clampi(down, 0, 4)]
	return maxf(1.0, minf(ceilf(to_go * share), 100.0 - yl))


func _coach_sense(id: String, a: Array, team: int, on_offense: bool) -> bool:
	var diff: int = score[team] - score[1 - team]
	var to_goal := 100.0 - yl
	match id:
		"always": return true
		"chance": return rng.randf() < float(a[0])
		"down_is": return down == int(a[0])
		"first_down": return down == 1
		"second_down": return down == 2
		"third_down": return down == 3
		"fourth_down": return down == 4
		"to_go_over": return to_go > float(a[0])
		"to_go_under": return to_go < float(a[0])
		"goal_to_go": return yl + to_go >= 100.0
		"goal_within": return to_goal < float(a[0])
		"fg_range": return fg_distance() <= fg_range(poss)
		"own_goal_within": return yl < float(a[0])
		"backed_up": return yl < 10.0
		"red_zone": return to_goal <= 20.0
		"past_midfield": return yl > 50.0
		"leading_by": return diff > int(a[0])
		"trailing_by": return -diff > int(a[0])
		"winning": return diff > 0
		"losing": return diff < 0
		"tied": return diff == 0
		"quarter_is": return quarter == int(a[0])
		"clock_under": return clock < float(a[0])
		"half_ending": return (quarter == 2 or quarter == 4) and clock < 120.0
		"game_ending": return quarter == 4 and clock < 150.0
		"last_call_was": return last_call[team] == String(a[0])
		"last_gained_over": return last_gain[team] > float(a[0])
		"last_failed": return last_gain[team] < 3.0
		"avg_over", "avg_under":
			var c: Array = calls[team].get(String(a[0]), [0, 0.0])
			if int(c[0]) < 2:
				return false
			var avg := float(c[1]) / float(c[0])
			return avg > float(a[1]) if id == "avg_over" else avg < float(a[1])
		"called_over": return int(calls[team].get(String(a[0]), [0, 0.0])[0]) > int(a[1])
		"pass_avg_over", "pass_avg_under", "run_avg_over", "run_avg_under":
			var st: Dictionary = stats[team]
			var n := int(st["pass_att"]) if id.begins_with("pass") else int(st["rush_att"])
			if n < 3:
				return false
			var avg2 := (float(st["pass_yds"]) if id.begins_with("pass") else float(st["rush_yds"])) / n
			return avg2 > float(a[0]) if id.ends_with("over") else avg2 < float(a[0])
		"they_ran_last": return last_kind[1 - team] == "run"
		"they_passed_last": return last_kind[1 - team] == "pass"
		"they_run_over", "they_pass_over":
			var k: Dictionary = kinds[1 - team]
			var tot := int(k["run"]) + int(k["pass"])
			if tot < 4:
				return false
			var share := float(k["run"] if id == "they_run_over" else k["pass"]) / tot
			return share > float(a[0])
	return false


## A punt: rolled, not played out. About 43 yards, a short return; into the end zone is a
## touchback at the 20.
func _punt(kind := "punt") -> Dictionary:
	var kicker := poss
	var pr := _specialist(kicker, "P")
	var leg := _leg(kicker, "P")
	var acc := Robot.kick_skill(pr, "accuracy")
	var gross := 43.0 + (leg - 60.0) * 0.22 + rng.randfn(0.0, 5.5 * clampf(1.3 - (acc - 60.0) / 80.0, 0.6, 1.6))
	if kind == "pooch":
		gross = minf(gross, 100.0 - yl - rng.randf_range(6.0, 14.0))     # high and short, to pin them
	elif kind == "coffin":
		gross = minf(gross - 4.0, 100.0 - yl - rng.randf_range(3.0, 12.0) + rng.randfn(0.0, 3.0 * clampf(1.3 - (acc - 60.0) / 80.0, 0.6, 1.6)))
	var land := yl + gross
	var st: Dictionary = stats[poss]
	st["punts"] = int(st.get("punts", 0)) + 1
	var who: String = offense()["name"]
	var text := ""
	drive["result"] = "punt"
	# every punt is played out from the snap: a normal punt is fielded and run back; a coffin
	# corner is angled out of bounds; one that comes down inside the ten (a pooch, or a big one)
	# is let go and downed by the coverage - or bounces into the end zone for a touchback
	var mode := "return"
	if kind == "coffin":
		mode = "out"
	elif land >= 95.0:
		mode = "down"
	_take_over(minf(land, 99.0))
	return_due = {"kind": "punt", "kicker": kicker, "catch": 100.0 - land, "from_los": gross, "back": 13.0,
		"hang": 5.0 if kind == "pooch" else 4.8, "pooch": kind == "pooch", "mode": mode, "punt_kind": kind,
		"side": (-1.0 if rng.randf() < 0.5 else 1.0)}
	if mode != "return":
		return_due["fair"] = true
	text = "%s %s." % [_who(pr, who), {"coffin": "angles a coffin corner at the sideline", "pooch": "lofts a pooch punt"}.get(kind, "punts it away")]
	ball_x = 0.0
	_tick(9.0, true)
	var e := {"kind": "punt", "text": text}
	_log_play(e)
	return e


## How long a field goal from here is: to the goal line, ten yards of end zone, seven back to
## the hold.
func fg_distance() -> float:
	return 100.0 - yl + 17.0


## How far this side's kicker can make a field goal more often than not.
func fg_range(t: int) -> float:
	return 47.0 + (_leg(t, "K") - 60.0) * 0.5


## The chance this side's kicker makes one from `dist` yards: near certain inside 25, falling off
## toward his range and beyond it fast; accuracy narrows or widens the miss.
func fg_chance(t: int, dist: float) -> float:
	var k := _specialist(t, "K")
	var acc := Robot.kick_skill(k, "accuracy")
	var rng_y := fg_range(t)
	var x := maxf(dist - 22.0, 0.0) / maxf(rng_y - 22.0, 1.0)     # 1.0 at the edge of his range
	var p := 0.97 - 0.32 * pow(x, 2.0) * clampf(1.25 - (acc - 60.0) / 100.0, 0.7, 1.5)
	return clampf(p, 0.03, 0.97)


## A field goal is played out: the line-up, the snap and hold, the rush and the kick (PlaySim
## start_fg). This sets it up as the next snap; _finish_fg scores it.
func _field_goal() -> Dictionary:
	var fgp := PlayGen.field_goal(rng)
	ball_x = clampf(ball_x, -HASH, HASH)
	pending = {"kind": "play", "fg": {"kicker": poss, "dist": fg_distance(), "p": fg_chance(poss, fg_distance())},
		"off": fgp["off"], "def": fgp["def"], "off_name": "Field goal (%d yards)" % int(round(fg_distance())), "def_name": "Field goal block",
		"off_text": "", "def_text": ""}
	return pending


func _finish_fg(sim: PlaySim) -> Dictionary:
	var r: Dictionary = sim.result
	var fd: Dictionary = pending["fg"]
	var kicker := poss
	if try_kind == "kick":
		return _finish_xp(sim)
	var k := _specialist(kicker, "K")
	var who := _who(k, String(offense()["name"]) + "'s kicker")
	var dist := float(fd["dist"])
	var st: Dictionary = stats[kicker]
	st["fg_att"] = int(st.get("fg_att", 0)) + 1
	plays_run += 1
	var e := {"kind": "play", "team": kicker, "off": "Field goal", "def": "Field goal block", "gain": 0.0, "why": String(r["why"]),
		"down": down, "to_go": to_go, "yl": yl, "fg": String(r.get("fg", ""))}
	_tick(float(r["t"]), true)
	var res := String(r.get("fg", "miss"))
	if res == "good":
		st["fg"] = int(st.get("fg", 0)) + 1
		drive["result"] = "FG"
		e["text"] = "%s's %d-yard field goal is GOOD - 3 points!" % [who, int(round(dist))]
		_pts(kicker, 3)
		if not over:
			e["text"] += " " + _kickoff(1 - kicker)
	else:
		drive["result"] = "missed FG"
		if res == "blocked":
			var by := String(r["stat"].get("fg_blocked_by", ""))
			e["text"] = "%s's %d-yard field goal is BLOCKED%s!" % [who, int(round(dist)), (" by " + by) if by != "" else ""]
			if by != "":
				_add(1 - kicker, by, "pbu")
				stats[1 - kicker]["pbu"] = int(stats[1 - kicker].get("pbu", 0)) + 1
		else:
			e["text"] = "%s's %d-yard field goal is no good - %s." % [who, int(round(dist)), String(r.get("fg_how", "wide"))]
		# a miss: the other side takes over at the spot of the kick (their own 20 at worst)
		_take_over(minf(yl - 7.0, 80.0))
	ball_x = 0.0
	_log_play(e)
	return e


## ---- the try ---------------------------------------------------------------------------------
var try_due := {}        # {"team"}: a touchdown was just scored, the try comes next
var try_kind := ""       # "kick" or "two" while the try is being played

## Six points, then the try (none in sudden death: the touchdown has won it).
func _touchdown(t: int) -> String:
	_pts(t, 6)
	if over:
		return ""
	try_due = {"team": t}
	poss = t
	return "Now the try: kick for one or go for two."


## The coach's choice for the try: kick it, unless late in the game the chart says two (behind
## by 2, 5, 9, 10 or 13, or ahead by 1, 4 or 5 after the six).
const TWO_CHART := [-2, -5, -9, -10, -13, 1, 4, 5]
func coach_try() -> String:
	var t := int(try_due.get("team", poss))
	var diff: int = score[t] - score[1 - t]
	if quarter >= 4 and diff in TWO_CHART:
		return "two"
	return "kick"


func _do_try(c: String) -> Dictionary:
	var t := int(try_due["team"])
	try_due = {}
	poss = t
	ball_x = 0.0
	if c == "two":
		try_kind = "two"
		yl = 98.0
		down = 1
		to_go = 2.0
		var e := {"kind": "try", "team": t, "text": "%s go for two from the 2." % teams[t]["name"]}
		_log_play(e)
		return e
	try_kind = "kick"
	yl = 85.0        # the ball at the 15: a 32-yard kick
	down = 4
	to_go = 15.0
	return _field_goal()


func _finish_xp(sim: PlaySim) -> Dictionary:
	var r: Dictionary = sim.result
	var kicker := poss
	var k := _specialist(kicker, "K")
	var who := _who(k, String(offense()["name"]) + "'s kicker")
	var st: Dictionary = stats[kicker]
	st["xp_att"] = int(st.get("xp_att", 0)) + 1
	var res := String(r.get("fg", "miss"))
	var e := {"kind": "play", "team": kicker, "off": "Extra point", "def": "Field goal block", "gain": 0.0, "why": String(r["why"]),
		"down": down, "to_go": to_go, "yl": yl, "fg": res, "xp": true}
	try_kind = ""
	if res == "good":
		st["xp"] = int(st.get("xp", 0)) + 1
		_pts(kicker, 1)
		e["text"] = "%s's extra point is GOOD." % who
	elif res == "blocked":
		e["text"] = "%s's extra point is BLOCKED!" % who
	else:
		e["text"] = "%s's extra point is no good - %s." % [who, String(r.get("fg_how", "wide"))]
	e["text"] += _after_try(kicker)
	_log_play(e)
	return e


func _finish_two(e: Dictionary, r: Dictionary, gain: float) -> Dictionary:
	var t := poss
	try_kind = ""
	var made: bool = r["turnover"] == "" and not r["incomplete"] and not r.get("safety", false) and (r["td"] or yl + gain >= 100.0)
	stats[t]["two_att"] = int(stats[t].get("two_att", 0)) + 1
	e["two"] = made
	if made:
		stats[t]["two"] = int(stats[t].get("two", 0)) + 1
		_pts(t, 2)
		e["text"] += " The two-point try is GOOD!"
	else:
		e["text"] += " The two-point try fails."
	e["text"] += _after_try(t)
	_log_play(e)
	return e


func _kneel() -> Dictionary:
	yl = maxf(yl - 1.0, 1.0)
	var e := {"kind": "kneel", "text": "%s take a knee." % offense()["name"]}
	_advance_down(-1.0)
	_tick(40.0, false)
	_log_play(e)
	return e


func _log_play(e: Dictionary) -> void:
	if pending.has("audible") and String(e.get("kind", "")) == "play" and not e.get("return", false) and not e.has("audible"):
		e["audible"] = pending["audible"]
		e["text"] = "(%s) %s" % ["; ".join(pending["audible"]), String(e.get("text", ""))]
	e["q"] = quarter
	e["clock"] = clock
	e["score"] = score.duplicate()
	log.append(e)


## The play is over: move the ball, the downs, the clock and the score.
## Parts that came off this game: [{team, slot, name, part, q}]
var broken: Array = []
var hurt := {}                 # robot id -> true: took some damage this game


## A team's coach deals with any robot missing a part: a better sub, or junk bolted on.
## ---- the repair kit --------------------------------------------------------------------------
## Mid-quarter a side can put a broken robot right only from its repair kit: KIT_PER_HALF uses a
## half (overtime gets its own); or send a sub in for him from the bench. Everything else waits
## for the quarter break.
const KIT_PER_HALF := 2
var kit := [KIT_PER_HALF, KIT_PER_HALF]
var _kit_half := 1
var _breaks_fixed := [0, 0]


func _kit_roll() -> void:
	var h := 1 if quarter <= 2 else (2 if quarter <= 4 else 3)
	if h != _kit_half:
		_kit_half = h
		kit = [KIT_PER_HALF, KIT_PER_HALF]


func kit_left(t: int) -> int:
	_kit_roll()
	return int(kit[t])


const KIT_KEEP_SLOTS := ["QB", "RB", "WR1", "WR2", "WR3", "TE", "CB1", "CB2"]


func kit_use(t: int) -> bool:
	if kit_left(t) <= 0:
		return false
	kit[t] = int(kit[t]) - 1
	return true


## A coach sees to his broken robots. The first look after a quarter ends is the quarter break:
## he fixes and swaps as he likes. Mid-quarter he spends a kit use on each fix, can swap a broken
## robot for one off the bench, and the rest play on until the break.
func coach_fixes(t: int) -> Array:
	var tm: Dictionary = teams[t]
	var out: Array = []
	if not tm.has("roster"):
		return out
	var at_break := quarter_ends.size() > int(_breaks_fixed[t])
	_breaks_fixed[t] = quarter_ends.size()
	for s in Play.OFFENSE_SLOTS + Play.DEFENSE_SLOTS:
		var r: Dictionary = tm["roster"][s]
		var lost := Robot.lost_parts(r)
		var repair_ok := true
		if not at_break:
			if lost.is_empty():
				continue
			if Robot.can_play(r):
				# a fix takes a kit use; with the kit spent he can still come off for a sub. The last
				# use is kept for a loss that matters - a head or a leg, or anyone who carries, throws
				# or catches the ball - so a lineman's lost arm doesn't leave the back broken all quarter
				var matters: bool = lost.has("head") or lost.has("lleg") or lost.has("rleg") or s in KIT_KEEP_SLOTS
				if kit_left(t) > 1 or (kit_left(t) == 1 and matters):
					kit_use(t)
				else:
					repair_ok = false
		var line := Career.coach_fix(tm["roster"], tm.get("bench", []), s, at_break, repair_ok)
		if line != "":
			out.append(line)
			_say(line)
	return out


func finish(sim: PlaySim) -> Dictionary:
	_track_ovr(true)
	var r: Dictionary = sim.result
	for id in sim.hurt_ids:
		hurt[id] = true
	for pl: Dictionary in sim.parts_lost:
		var p: PlaySim.P = sim.players[int(pl["idx"])]
		broken.append({"team": p.team, "slot": p.slot, "name": String(p.robot.get("name", p.slot)), "part": pl["part"], "q": quarter, "id": String(p.robot.get("id", ""))})
	if pending.has("return"):
		return _finish_return(sim)
	if pending.has("fg"):
		return _finish_fg(sim)
	var op: Play = pending["off"]
	var dp: Play = pending["def"]
	var team := poss
	var st: Dictionary = stats[team]
	var dst: Dictionary = stats[1 - team]
	plays_run += 1
	st["plays"] = int(st["plays"]) + 1
	drive["plays"] = int(drive["plays"]) + 1
	var gain := 0.0 if r["incomplete"] else float(r["y"])
	var was_down := down
	var was_to_go := to_go
	# the box score
	if r["pass"]:
		st["pass_att"] = int(st["pass_att"]) + 1
		if r.has("pass_yds"):
			st["comp"] = int(st["comp"]) + 1
			st["pass_yds"] = float(st["pass_yds"]) + gain
	elif r["sack"]:
		st["sacks"] = int(st["sacks"]) + 1
		st["sack_yds"] = float(st["sack_yds"]) + gain
	elif r.has("rush_yds"):
		st["rush_att"] = int(st["rush_att"]) + 1
		st["rush_yds"] = float(st["rush_yds"]) + gain
	var kind := "pass" if op.kind != "run" else "run"
	kinds[team][kind] = int(kinds[team][kind]) + 1
	last_kind[team] = kind
	last_call[team] = op.name
	last_call[1 - team] = dp.name
	for pp in [[op, true], [dp, false]]:
		if Library.play((pp[0] as Play).name) == null and not play_like.has((pp[0] as Play).name):
			var nn := nearest_name(pp[0], pp[1])
			if nn != "":
				play_like[(pp[0] as Play).name] = nn
	var c: Array = calls[team].get(op.name, [0, 0.0])
	calls[team][op.name] = [int(c[0]) + 1, float(c[1]) + (gain if r["turnover"] == "" else -20.0)]
	var bk := bucket_of(op)
	var tb: Array = trend[team].get(bk, [0, 0.0])
	trend[team][bk] = [int(tb[0]) + 1, float(tb[1]) + (gain if r["turnover"] == "" else -20.0)]
	var dc: Array = calls[1 - team].get(dp.name, [0, 0.0])
	calls[1 - team][dp.name] = [int(dc[0]) + 1, float(dc[1]) + (gain if r["turnover"] == "" else -20.0)]
	var dd: Array = def_calls[1 - team].get(dp.name, [0, 0.0, 0])
	def_calls[1 - team][dp.name] = [int(dd[0]) + 1, float(dd[1]) + gain, int(dd[2]) + (1 if r["turnover"] != "" else 0)]
	if was_down == 3:
		st["third_att"] = int(st["third_att"]) + 1
	if was_down == 4:
		st["fourth_att"] = int(st["fourth_att"]) + 1
	if gain >= 20.0:
		st["explosive"] = int(st["explosive"]) + 1
	var desc := _describe(sim, op, dp, gain)
	var e := {"kind": "play", "team": team, "off": op.name, "def": dp.name, "gain": gain, "why": r["why"], "text": desc,
		"down": was_down, "to_go": was_to_go, "yl": yl}
	down_event = ""
	_player_stats(sim, team, gain)
	if pending.get("off_text", "") != "":
		e["off_text"] = pending["off_text"]
	if pending.get("def_text", "") != "":
		e["def_text"] = pending["def_text"]
	var elapsed := float(r["t"])
	# the ball carried to (or over) the goal line is a touchdown, whatever the sim called it
	if not r["td"] and not r["incomplete"] and r["turnover"] == "" and not r.get("safety", false) and yl + gain >= 100.0:
		r["td"] = true
		e["text"] += " Over the line!"
	if try_kind == "two":
		return _finish_two(e, r, gain)
	# the outcome
	if r.get("def_td", false):
		st["turnovers"] = int(st["turnovers"]) + 1
		st["ints"] = int(st["ints"]) + (1 if r["turnover"] == "int" else 0)
		dst["td"] = int(dst["td"]) + 1
		e["text"] += " Returned for a TOUCHDOWN!"
		drive["result"] = "pick six"
		var tdt := _touchdown(1 - team)
		_tick(elapsed, true)
		e["text"] += " " + tdt
	elif r["turnover"] != "":
		st["turnovers"] = int(st["turnovers"]) + 1
		if r["turnover"] == "int":
			st["ints"] = int(st["ints"]) + 1
		else:
			st["fumbles"] = int(st["fumbles"]) + 1
		drive["result"] = "INT" if r["turnover"] == "int" else "fumble"
		# they take over where the return ended (a touchback if it ended in their own end zone)
		var spot_y := yl + float(r["y"])
		_tick(elapsed, true)
		ball_x = clampf(float(r["x"]), -HASH, HASH)
		if spot_y >= 100.0:
			_take_over(80.0)
			e["text"] += " Touchback."
		else:
			_take_over(spot_y)
	elif r.get("safety", false):
		# a safety: 2 points to the defense, and they get the ball back on the kick
		_pts(1 - team, 2)
		e["text"] += " SAFETY - 2 points!"
		drive["result"] = "safety"
		_tick(elapsed, true)
		e["text"] += " " + _kickoff(1 - team)
	elif r["td"]:
		st["td"] = int(st["td"]) + 1
		st["yards"] = float(st["yards"]) + gain
		drive["yards"] = float(drive["yards"]) + gain
		drive["result"] = "TD"
		var tdt := _touchdown(team)
		_tick(elapsed, true)
		e["text"] += " " + tdt
	else:
		st["yards"] = float(st["yards"]) + gain
		drive["yards"] = float(drive["yards"]) + gain
		if not r["incomplete"]:
			ball_x = clampf(float(r["x"]), -HASH, HASH)
		var goal_to_go := yl + to_go >= 99.9
		yl = clampf(yl + gain, 0.5, 99.5)
		_advance_down(gain, goal_to_go)
		var stops: bool = r["clock_stops"]
		_tick(elapsed + (0.0 if stops else _runoff(team)), stops)
	last_gain[team] = gain
	e["down_event"] = down_event
	_log_play(e)
	return e


func _runoff(team: int) -> float:
	# hurry up when behind late; milk it when ahead
	var diff: int = score[team] - score[1 - team]
	if (quarter == 4 or quarter == 2) and clock < 150.0 and diff <= 0:
		return 12.0
	if quarter == 4 and diff > 0:
		return 36.0
	return 27.0


func _advance_down(gain: float, goal_to_go := false) -> void:
	var st: Dictionary = stats[poss]
	if goal_to_go:
		# first and goal: there is no first down to be had, only the end zone. Stopped short
		# (however close), it is the next down with the goal still to go.
		to_go = maxf(100.0 - yl, 0.5)
		down += 1
		if down > 4:
			down_event = "downs"
			drive["result"] = "downs"
			_take_over(yl)
		return
	if gain >= to_go:
		if down == 3:
			st["third_conv"] = int(st["third_conv"]) + 1
		if down == 4:
			st["fourth_conv"] = int(st["fourth_conv"]) + 1
		st["first_downs"] = int(st["first_downs"]) + 1
		down_event = "first_down"
		down = 1
		to_go = minf(10.0, 100.0 - yl)
		return
	to_go -= gain
	down += 1
	if down > 4:
		down_event = "downs"
		drive["result"] = "downs"
		_take_over(yl)          # they take over right where he was stopped


## The player box score.
const PSTAT_KEYS := ["cmp", "att", "pyd", "ptd", "int", "sk", "skyd", "car", "ryd", "rtd", "rlong",
	"tgt", "rec", "recyd", "rectd", "reclong", "tkl", "tfl", "sack", "dint", "pbu", "bat", "ff", "fr", "mt", "dtd", "fum",
	"kr", "kryd", "krtd", "krlong", "pr", "pryd", "prtd", "prlong", "fc"]


func _ps(t: int, slot: String) -> Dictionary:
	if slot == "":
		return {}
	if not pstats[t].has(slot):
		var d := {}
		for k in PSTAT_KEYS:
			d[k] = 0.0
		pstats[t][slot] = d
	return pstats[t][slot]


func _add(t: int, slot: String, k: String, v := 1.0) -> void:
	if slot == "":
		return
	var d := _ps(t, slot)
	d[k] = float(d[k]) + v


func _long(t: int, slot: String, k: String, v: float) -> void:
	if slot == "":
		return
	var d := _ps(t, slot)
	d[k] = maxf(float(d[k]), v)


func _player_stats(sim: PlaySim, off_t: int, gain: float) -> void:
	var r: Dictionary = sim.result
	var st: Dictionary = r["stat"]
	var def_t := 1 - off_t
	var offense_carrier := int(r.get("carrier_side", 0)) == 0
	if r["pass"]:
		var tgt := String(st.get("target", ""))
		if tgt != "":
			_add(off_t, "QB", "att")
			_add(off_t, tgt, "tgt")
		if r.has("pass_yds"):
			var rcv := String(st.get("catch_slot", ""))
			_add(off_t, "QB", "cmp")
			_add(off_t, "QB", "pyd", gain)
			_add(off_t, rcv, "rec")
			_add(off_t, rcv, "recyd", gain)
			_long(off_t, rcv, "reclong", gain)
			if r["td"] and offense_carrier:
				_add(off_t, "QB", "ptd")
				_add(off_t, rcv, "rectd")
		if r["turnover"] == "int":
			_add(off_t, "QB", "int")
	elif r["sack"]:
		_add(off_t, "QB", "sk")
		_add(off_t, "QB", "skyd", gain)
	elif r.has("rush_yds") or st.has("fumbler"):
		var ru := String(st.get("rusher", r["carrier"]))
		_add(off_t, ru, "car")
		if r.has("rush_yds"):
			_add(off_t, ru, "ryd", gain)
			_long(off_t, ru, "rlong", gain)
			if r["td"] and offense_carrier:
				_add(off_t, ru, "rtd")
	# defense (and offense, when they tackle after a turnover)
	for k in st:
		var ks := String(k)
		if ks.begins_with("sack:"):
			_add(def_t, ks.substr(5), "sack")
		elif ks.begins_with("int_by:"):
			_add(def_t, ks.substr(7), "dint")
		elif ks.begins_with("missed:"):
			_add(def_t if offense_carrier else off_t, ks.substr(7), "mt", float(st[k]))
		elif ks.begins_with("fumble:"):
			_add(off_t, ks.substr(7), "fum")
	if st.has("tackler") and r["why"] in ["tackle", "sack"] or (st.has("tackler") and st.has("ff_by")):
		_add(def_t if offense_carrier else off_t, String(st["tackler"]), "tkl")
		# a tackle for loss: the ball carrier brought down behind the line (a sack is its own stat)
		if r["why"] == "tackle" and offense_carrier and gain < 0.0:
			_add(def_t, String(st["tackler"]), "tfl")
			stats[def_t]["tfl"] = int(stats[def_t].get("tfl", 0)) + 1
	if st.has("pbu_by"):
		_add(def_t, String(st["pbu_by"]), "pbu")
		stats[def_t]["pbu"] = int(stats[def_t].get("pbu", 0)) + 1
	if st.has("batted_by"):
		_add(def_t, String(st["batted_by"]), "bat")
		stats[def_t]["bats"] = int(stats[def_t].get("bats", 0)) + 1
	if st.has("ff_by"):
		_add(def_t, String(st["ff_by"]), "ff")
	if st.has("fr_by"):
		_add(def_t, String(st["fr_by"]), "fr")
	if r.get("def_td", false):
		_add(def_t, String(r["carrier"]), "dtd")


func _pts(t: int, n: int) -> void:
	score[t] += n
	line[t][clampi(quarter, 1, line[t].size()) - 1] += n
	if quarter > 4 and not over:
		# sudden death: the first score in overtime wins it
		over = true
		drive["result"] = drive.get("result", "") if drive.get("result", "") != "" else "score"
		drives.append(drive)
		_say("%s win it in overtime! Final: %s %d, %s %d" % [teams[t]["name"], teams[0]["name"], score[0], teams[1]["name"], score[1]])


var _half_kick := -1             # the second-half kickoff, waiting for a try at the end of the half
var _reg_end_pending := false     # regulation is over but a try that matters is still to come


## Regulation (or overtime) is done: tied -> sudden-death overtime, else the final whistle.
func _end_regulation() -> void:
	if quarter == 5 and score[0] == score[1]:
		# tied after four: sudden-death overtime - a coin toss, a kickoff, next score wins
		for t in 2:
			line[t].append(0)
		_kickoff(rng.randi() % 2)
		_say("Tied at the end of regulation: OVERTIME. Sudden death - %s win the toss and receive; the next score wins." % teams[poss]["name"])
		return
	over = true
	drive["result"] = drive.get("result", "") if drive.get("result", "") != "" else "end of game"
	drives.append(drive)
	_say("Final: %s %d, %s %d" % [teams[0]["name"], score[0], teams[1]["name"], score[1]])


## After a try: the kickoff - the scorers kick, unless the half or regulation ran out on the
## touchdown, in which case it's the second-half kickoff or the end of regulation.
func _after_try(scorer: int) -> String:
	if over:
		return ""
	if _reg_end_pending:
		_reg_end_pending = false
		_end_regulation()
		return ""
	if _half_kick >= 0:
		var rcv := _half_kick
		_half_kick = -1
		return " Second half: " + _kickoff(rcv)
	return " " + _kickoff(1 - scorer)


func _tick(secs: float, _stops: bool) -> void:
	if over:
		return
	var st: Dictionary = stats[poss]
	st["top"] = float(st["top"]) + minf(secs, clock)
	clock -= secs
	if clock <= 0.0:
		quarter_ends.append({"q": quarter, "score": score.duplicate(), "line": line.duplicate(true),
			"stats": stats.duplicate(true), "pstats": pstats.duplicate(true)})
		quarter += 1
		clock = qlen
		if quarter == 3:
			# second half: the other side receives - after the try, if time ran out on a touchdown
			if not try_due.is_empty():
				_half_kick = 1 - opened
			else:
				_kickoff(1 - opened)
				_say("Second half. %s receive." % teams[poss]["name"])
		elif quarter == 5 and not try_due.is_empty() and absi(score[0] - score[1]) <= 2:
			_reg_end_pending = true      # time is up but the try can still decide it: play it first
		elif quarter == 5:
			try_due = {}                 # a try that can't change who wins isn't played
			_end_regulation()
		elif quarter > 5:
			_end_regulation()
		else:
			_say("End of quarter %d." % (quarter - 1))


func winner() -> int:
	if score[0] == score[1]:
		return -1
	return 0 if score[0] > score[1] else 1


## "Q2 3:12" - the quarter and the time left in it.
## Did this game go to overtime (an OT period was added to the line score)?
func in_ot() -> bool:
	return (line[0] as Array).size() > 4


func clock_text() -> String:
	var c := maxi(int(clock), 0)
	var q := "OT" if in_ot() else "Q%d" % mini(quarter, 4)
	return "%s %d:%02d" % [q, c / 60, c % 60]


func situation() -> String:
	var side := "own" if yl <= 50.0 else "opp"
	var line := int(round(yl if yl <= 50.0 else 100.0 - yl))
	var dn: String = ["", "1st", "2nd", "3rd", "4th"][clampi(down, 1, 4)]
	var tg := "Goal" if yl + to_go >= 100.0 else str(maxi(int(round(to_go)), 1))
	if line == 50:
		return "%s & %s at midfield" % [dn, tg]
	return "%s & %s, %s %d" % [dn, tg, side, line]


func _describe(sim: PlaySim, op: Play, dp: Play, gain: float) -> String:
	var r: Dictionary = sim.result
	var yd := int(round(gain))
	var s := ""
	var who := String(r["carrier"])
	match String(r["why"]):
		"incomplete", "broken up", "batted down":
			s = "Pass incomplete" + (" (%s by %s)" % [r["why"], String(r["stat"].get("pbu_by", ""))] if r["why"] != "incomplete" else "")
		"sack":
			s = "SACKED for %d" % yd
		"td":
			s = "TOUCHDOWN %s, %d yards" % [who, yd]
		"out":
			s = "%s out of bounds, %+d" % [who, yd]
		_:
			if r["turnover"] == "int":
				s = "INTERCEPTED"
			elif r["turnover"] == "fumble":
				s = "FUMBLE, lost"
			elif r["pass"]:
				s = "Complete to %s, %+d" % [who, yd]
			else:
				s = "%s runs, %+d" % [who, yd]
			var tk := String((r["stat"] as Dictionary).get("tackler", ""))
			if tk != "" and r["turnover"] == "" and String(r["why"]) == "tackle":
				s += " (tackled by %s)" % String((r["stat"] as Dictionary).get("tackler_who", tk))
	return "%s vs %s: %s" % [op.name, dp.name, s]


## Everything in one dictionary, for the result panel and the batch.
func summary() -> Dictionary:
	return {"line": line.duplicate(true), "pstats": pstats.duplicate(true), "score": score.duplicate(), "winner": winner(), "stats": stats.duplicate(true), "calls": calls.duplicate(true),
		"drives": drives.duplicate(true), "plays": plays_run, "coach_tally": coach_tally.duplicate(true)}
