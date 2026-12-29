class_name PlaySim
extends RefCounted
## One play, snap to whistle, in yards and seconds. No nodes: the game runs it headless or the
## view draws it.
##
## Frame: x across the field (absolute, sidelines at +-SIDELINE), y downfield from the line of
## scrimmage, the offense attacking +y. The offense scores at y >= to_goal, is tackled for a
## safety at y <= -own_goal.
##
## Every player is driven by his position brain (rules read ten times a second); whatever the
## brain leaves undecided is played by the engine's default for his assignment, reading the
## brain's dials.

const DT := 1.0 / 30.0
const SIDELINE := 26.67
const ROUTE_EDGE := 2.0     # a route's furthest point from the sideline
const THROW_EDGE := 1.5     # a QB won't aim a catch nearer the sideline than this
const WALL := 0.4           # players are held this far inside the sideline
const BRAIN_EVERY := 0.1
const PLAY_CAP := 14.0
const REACH := 1.3          # catch radius around where the ball comes down
const CONTEST := 2.6        # a defender this close to where it comes down contests the catch
const TACKLE_R := 1.35
const ENGAGE_R := 1.1
const BODY_R := 0.42

## Fixed by position: the game is about the brains, so every team has the same bodies.
const BODY := {
	"QB": {"speed": 7.4, "accel": 7.0, "power": 0.45, "hands": 0.62, "agility": 0.55, "tackle": 0.3},
	"RB": {"speed": 8.9, "accel": 9.5, "power": 0.62, "hands": 0.66, "agility": 0.85, "tackle": 0.3},
	"WR": {"speed": 9.3, "accel": 9.0, "power": 0.36, "hands": 0.84, "agility": 0.8, "tackle": 0.25},
	"TE": {"speed": 8.2, "accel": 8.0, "power": 0.72, "hands": 0.74, "agility": 0.5, "tackle": 0.35},
	"OL": {"speed": 6.4, "accel": 8.0, "power": 0.86, "hands": 0.2, "agility": 0.3, "tackle": 0.3},
	"DL": {"speed": 7.0, "accel": 7.0, "power": 0.82, "hands": 0.22, "agility": 0.46, "tackle": 0.72},
	"LB": {"speed": 8.1, "accel": 8.0, "power": 0.7, "hands": 0.45, "agility": 0.6, "tackle": 0.8},
	"CB": {"speed": 9.2, "accel": 9.0, "power": 0.4, "hands": 0.55, "agility": 0.84, "tackle": 0.58},
	"S": {"speed": 8.8, "accel": 8.5, "power": 0.55, "hands": 0.56, "agility": 0.7, "tackle": 0.7},
}
## Global tuning knobs (set from the command line with --k=name:value,name:value).
static var K := {"dmg_cal": 0.7, "near_shed": 0.3, "eng_reach": 0.7, "eng_tackle": 0.2, "run_shed": 0.75, "tackle": 0.95, "evade": 0.5, "carry_speed": 0.97, "sight": 1.0, "shed": 1.0, "throw_err": 1.8, "catch": 1.0, "pursuit": 1.05}
const QB_ARM := 0.9
const QB_ACC := 0.8

## Where each slot lines up, x from the ball (offense) and y from the line.
const OFFENSE_SPOTS := {
	"C": Vector2(0, -0.7), "LG": Vector2(-1.35, -0.8), "RG": Vector2(1.35, -0.8),
	"LT": Vector2(-2.7, -0.9), "RT": Vector2(2.7, -0.9), "TE": Vector2(4.1, -1.0),
	"WR1": Vector2(-19.0, -0.8), "WR2": Vector2(18.0, -0.8), "WR3": Vector2(-9.0, -1.4),
}
const DEFENSE_SPOTS := {
	"DE1": Vector2(-4.0, 1.0), "DT1": Vector2(-1.1, 1.0), "DT2": Vector2(1.1, 1.0), "DE2": Vector2(4.0, 1.0),
	"OLB1": Vector2(-5.5, 4.5), "MLB": Vector2(0.0, 4.8), "OLB2": Vector2(5.0, 4.5),
	"CB1": Vector2(-19.0, 6.0), "CB2": Vector2(18.0, 6.0), "FS": Vector2(-8.0, 12.0), "SS": Vector2(8.0, 12.0),
}
const ZONE_SPOT := {
	"deep third left": [Vector2(-16, 15), 9.0], "deep third middle": [Vector2(0, 16), 9.0], "deep third right": [Vector2(16, 15), 9.0],
	"deep half left": [Vector2(-12, 15), 11.0], "deep half right": [Vector2(12, 15), 11.0], "deep middle": [Vector2(0, 16), 12.0],
	"flat left": [Vector2(-15, 4), 7.0], "flat right": [Vector2(15, 4), 7.0],
	"hook left": [Vector2(-6, 7), 6.0], "hook middle": [Vector2(0, 8), 6.0], "hook right": [Vector2(6, 7), 6.0],
	"curl left": [Vector2(-11, 9), 6.5], "curl right": [Vector2(11, 9), 6.5], "robber": [Vector2(0, 10), 7.0],
	# quarters, left to right, and the Tampa 2 linebacker's deep hole between the safeties
	"deep quarter 1": [Vector2(-17, 13), 7.0], "deep quarter 2": [Vector2(-6, 14), 7.0],
	"deep quarter 3": [Vector2(6, 14), 7.0], "deep quarter 4": [Vector2(17, 13), 7.0], "middle hole": [Vector2(0, 13), 7.0],
}
const DEEP_ZONES := ["deep third left", "deep third middle", "deep third right", "deep half left", "deep half right", "deep middle",
	"deep quarter 1", "deep quarter 2", "deep quarter 3", "deep quarter 4", "middle hole"]
const GAP_X := {"inside left": -1.8, "inside right": 1.8, "middle": 0.0, "outside left": -4.8, "outside right": 4.8,
	"sweep left": -7.5, "sweep right": 7.5, "draw": 0.0, "sneak": 0.0}


class P:
	extends RefCounted
	var slot := ""
	var group := ""
	var side := 0          # 0 offense, 1 defense
	var team := 0          # 0 red, 1 blue
	var idx := 0
	var pos := Vector2.ZERO
	var vel := Vector2.ZERO
	var face := Vector2(0, 1)
	var hist: Array = []   # recent positions, newest last (for reaction lag)
	var body := {}
	var brain: Brain = null
	var dial := {}
	var mem := {}
	var assign := {}
	var intent := "assignment"
	var intent_t := 0.0
	var manner := {}       # wrap_up, hit_hard, strip, protect, secure, high_point, lower_shoulder, stiff_arm -> true
	var phase := ""
	var next_think := 0.0
	var last_rule := -1
	# blocking
	var block_target: P = null
	var engaged: P = null          # who I am locked with
	var blockers: Array = []       # (defender) who is on me
	var shed_from: Dictionary = {} # blocker idx -> until
	var stumble_until := 0.0
	var down := false
	var down_until := 0.0
	var tackle_cd := 0.0
	var juke_until := 0.0
	var juke_cd := 0.0
	var stiff_until := 0.0
	var stiff_cd := 0.0
	var slow_until := 0.0
	# routes
	var route: Array = []          # waypoints (absolute)
	var wp := 0
	var route_stop := false
	var route_done := false
	var released := true
	var heading := Vector2(0, 1)
	var steer_t := 0.0
	var cover: P = null
	var zone_anchor := Vector2.ZERO
	var zone_r := 8.0
	var bitten_until := 0.0
	var spd_scale := 1.0
	# heat: running hard builds it, the core's cooling sheds it; too hot and he slows down
	var heat := 0.0
	var cool := 0.45
	var hot_said := false

	func spd() -> float:
		return float(body["speed"]) * spd_scale * heat_mult()

	func heat_mult() -> float:
		return 1.0 - float(PlaySim.K.get("heat_slow", 0.15)) * clampf((heat - float(PlaySim.K.get("heat_max", 3.0))) / 3.0, 0.0, 1.0)

	var robot := {}        # the rated robot playing this slot (empty: the position's equal body)

	func d(k: String) -> float:
		var v := float(dial.get(k, 0.5))
		if k == "vision" or k == "patience" or k == "discipline":
			v = clampf(v * float(body.get("iq", 1.0)), 0.0, 1.0)   # IQ caps how well the brain thinks
		return v


var rng: RandomNumberGenerator
var players: Array = []
var off: Array = []
var dfn: Array = []
var by_slot := {}            # "o:QB" / "d:CB1" -> P
var t := 0.0
var snapped := false
var over := false
var result := {}
var events: Array = []       # {t, text}
## What happened, moment by moment, for the view to act out: {t, kind, a, b, pos}. a and b are
## player idx (or -1), pos a play-frame point. Kinds: throw, handoff, catch, drop, pbu, int,
## tackle, sack, big_hit, dive_tackle, miss, dive_miss, juke, stiff_arm, fumble, recover,
## incomplete, pancake, shed.
var actions: Array = []


func _fx(kind: String, a: P = null, b: P = null, pos := Vector2.INF) -> void:
	var at := pos
	if at == Vector2.INF:
		at = b.pos if b != null else (a.pos if a != null else ball_pos)
	actions.append({"t": t, "kind": kind, "a": a.idx if a != null else -1, "b": b.idx if b != null else -1, "pos": at})
	if HURT.has(kind) and a != null and b != null:
		var h: Array = HURT[kind]
		# [who takes it (a or b), base damage, who takes the lesser knock, lesser damage]
		var victim: P = a if h[0] == "a" else b
		var other: P = b if h[0] == "a" else a
		_hurt(victim, other, float(h[1]), kind)
		if float(h[2]) > 0.0:
			_hurt(other, victim, float(h[2]), kind)


## ---- wear and tear: hits damage parts, and a part at 0 comes off --------------------------------

## kind -> [who is hurt most, base damage, base damage to the other one]. Most hits do no
## damage at all (HURT_CHANCE); the ones that do take a real bite. Tuned so about a quarter of
## the robots on the field take some damage in a game and about two have to come off
## (tests/damage_test.gd).
## A collision hurts both robots: the tackler about as much as the man he hits, so the defense
## breaks as often as the offense.
const HURT := {
	"tackle": ["b", 30.0, 28.0], "big_hit": ["b", 46.0, 34.0], "sack": ["b", 38.0, 30.0],
	"dive_tackle": ["b", 32.0, 30.0], "pancake": ["b", 34.0, 24.0], "stiff_arm": ["b", 26.0, 18.0],
	"miss": ["a", 24.0, 18.0],
}
## How heavy each position is, for how hard a hit lands (and how well he soaks one up).
const MASS := {"QB": 1.0, "RB": 1.0, "WR": 0.88, "TE": 1.15, "OL": 1.4, "DL": 1.35, "LB": 1.15, "CB": 0.88, "S": 1.0, "K": 0.85, "P": 0.85}
const HURT_CHANCE := {"tackle": 0.3, "big_hit": 0.9, "sack": 0.7, "dive_tackle": 0.4, "pancake": 0.5,
	"stiff_arm": 0.3, "miss": 0.25}
const PART_ODDS := {"head": 0.18, "core": 0.1, "larm": 0.18, "rarm": 0.18, "lleg": 0.18, "rleg": 0.18}
var fumble_forced := false
var parts_lost: Array = []          # {idx, part} this play
var hurt_ids: Array = []            # robots that took damage this play


var plates_off: Array = []     # idx of each man who lost an armour plate this play


func _hurt(v: P, by: P, base: float, kind: String) -> void:
	if v.robot.is_empty() or float(K.get("wear", 1.0)) <= 0.0:
		return                       # equal bodies (headless, Fair bodies) or wear switched off
	# how hard it is: the hitter's weight and strength times how fast they came together, against
	# the victim's weight and his armour (toughness, with what his core adds). Both whether he
	# takes damage at all and how much come from it.
	var closing := minf((by.vel - v.vel).length(), 14.0)
	var tough := clampf(float(v.body.get("tough", 0.0)), -0.9, 1.2)
	var impact := float(MASS.get(by.group, 1.0)) * (0.7 + 0.6 * float(by.body["power"])) * (2.0 + closing) \
		/ (7.0 * sqrt(float(MASS.get(v.group, 1.0))))
	if rng.randf() > float(HURT_CHANCE.get(kind, 0.1)) * clampf(impact, 0.35, 2.2) * (1.0 - 0.35 * tough):
		return                       # shrugged it off
	var parts: Dictionary = Robot.ensure_parts(v.robot)
	var dmg := base * clampf(impact, 0.4, 2.5) * (1.0 - 0.5 * tough) * rng.randf_range(0.5, 1.6) \
		* float(K.get("dmg_cal", 1.0)) * float(K.get("wear", 1.0))
	if kind == "big_hit" and rng.randf() < 0.08:
		dmg *= 4.0                   # hit too hard: something gives
	# which part takes it
	var roll := rng.randf()
	var pick := "core"
	for k in Robot.PARTS:
		roll -= float(PART_ODDS[k])
		if roll <= 0.0:
			pick = k
			break
	var part: Dictionary = parts[pick]
	if float(part["hp"]) <= 0.0:
		return                       # already gone
	if String(part["tier"]) == "Junk":
		dmg *= 1.3
	part["hp"] = maxf(float(part["hp"]) - dmg, 0.0)
	hurt_ids.append(String(v.robot.get("id", "")))
	# a hard enough hit can tear a plate of armour off him (it has to be bolted back on)
	if int(v.robot.get("armor", 0)) > 0 and rng.randf() < float(K.get("plate_off", 0.06)) * clampf(impact, 0.4, 2.0):
		v.robot["armor"] = int(v.robot["armor"]) - 1
		v.robot["armor_off"] = int(v.robot.get("armor_off", 0)) + 1
		Robot.reset_ratings(v.robot)
		plates_off.append(v.idx)
		_say("%s loses a plate of armour" % v.slot)
	if float(part["hp"]) > 0.0:
		return
	# it came off
	parts_lost.append({"idx": v.idx, "part": pick})
	actions.append({"t": t, "kind": "part_off", "a": v.idx, "b": by.idx, "pos": v.pos, "part": pick})
	_say("%s's %s comes off!" % [v.slot, String(Robot.PART_LABEL[pick]).to_lower()])
	var keep_scale := v.spd_scale
	v.body = Robot.apply(v.robot, (BODY.get(String(v.robot.get("group", v.group)), BODY[v.group]) as Dictionary).duplicate())
	v.spd_scale = keep_scale
	if pick == "core":
		_knock_down(v, 99.0)
	elif (pick == "larm" or pick == "rarm") and v == carrier and rng.randf() < 0.5:
		fumble_forced = true         # the ball was in that arm

var off_play: Play
var def_play: Play
var ctx := {}                # down, to_go, yl, score_diff (offense), quarter, clock, ball_x
var to_goal := 50.0
var own_goal := 50.0
var ball_x := 0.0
var sticks := 10.0

# the ball
var ball_state := "presnap"  # presnap / held / air / loose / dead
var carrier: P = null
var ball_pos := Vector2.ZERO
var ball_h := 1.0
var air := {}                # from, to, t0, T, target, thrower, lob
var loose_until := 0.0
var thrown := false
var handed := false
var handoff_t := -1.0
var crossed_los := false
var scrambling := false
var qb_runner := false
var reads: Array = []
var read_idx := 0
var read_t := 0.0
var pass_play := true
var carry_slot := ""
var air_target: P = null
## The offense runs its play to the right or, mirrored, to the left (a coin each snap, as real
## teams flip their formations): otherwise every play overloads the same side, the same corner
## faces the slot and the trips, and the slot receiver is always the first read on that side.
var flip := 1.0
var ball_vel := Vector2.ZERO   # a ball bouncing along the ground: its run across the turf
var ball_vz := 0.0             # ... and how fast it is going up (yards a second)
var ground_kick := ""          # "squib" / "onside" while a kick is played along the ground
var stat := {}               # for the box score
var tally := {}              # "team:brain" -> {line: count}


func setup(off_team: Dictionary, def_team: Dictionary, op: Play, dp: Play, c: Dictionary, r: RandomNumberGenerator) -> void:
	rng = r
	flip = -1.0 if float(K.get("mirror", 1.0)) > 0.0 and not bool(c.get("no_flip", false)) and r.randf() < 0.5 else 1.0
	off_play = op
	def_play = dp
	ctx = c
	var yl: float = c["yl"]
	to_goal = 100.0 - yl
	own_goal = yl
	ball_x = c.get("ball_x", 0.0)
	sticks = minf(float(c["to_go"]), to_goal)
	pass_play = op.kind != "run"
	carry_slot = op.carrier_slot()
	var i := 0
	for s in Play.OFFENSE_SLOTS:
		var p := _make(s, 0, off_team, op.assigns.get(s, {"kind": "block"}), i)
		off.append(p)
		players.append(p)
		by_slot["o:" + s] = p
		i += 1
	for s in Play.DEFENSE_SLOTS:
		var p := _make(s, 1, def_team, dp.assigns.get(s, {"kind": "zone", "zone": "hook middle"}), i)
		dfn.append(p)
		players.append(p)
		by_slot["d:" + s] = p
		i += 1
	_line_up()
	ball_pos = Vector2(ball_x, 0)
	ball_h = 0.3


func _make(s: String, side: int, team: Dictionary, a: Dictionary, i: int) -> P:
	var p := P.new()
	p.slot = s
	p.group = Play.SLOT_GROUP[s]
	p.side = side
	p.team = int(team["index"])
	p.idx = i
	p.body = BODY[p.group].duplicate()
	if team.has("roster") and not bool(team.get("fair", false)):
		var rb: Dictionary = (team["roster"] as Dictionary).get(s, {})
		if not rb.is_empty():
			p.robot = rb
			# his own position's frame: a receiver filling in on the line is still built like a receiver
			# (a kicker or punter filling in - the field goal unit - plays with a back's frame)
			p.body = Robot.apply(rb, (BODY.get(String(rb.get("group", p.group)), BODY[p.group]) as Dictionary).duplicate())
			p.cool = core_cooling(rb)
	p.spd_scale = 1.0 + (rng.randf() - 0.5) * 0.06
	p.brain = (team["brains"] as Dictionary).get(s, null)
	if p.brain != null:
		p.dial = p.brain.dials
	p.assign = a
	p.next_think = 0.3 + (i % 5) * 0.02
	return p


func _line_up() -> void:
	var gun := off_play.formation != "under center"
	for p: P in off:
		var spot := Vector2.ZERO
		match p.slot:
			"QB":
				spot = Vector2(0, -5.0) if gun else Vector2(0, -1.3)
			"RB":
				if off_play.formation == "empty":
					spot = Vector2(8.5, -1.2)
				elif off_play.formation == "pistol":
					spot = Vector2(0, -7.5)
				elif gun:
					spot = Vector2(1.6, -5.2)
				else:
					spot = Vector2(0, -7.0)
			_:
				spot = OFFENSE_SPOTS[p.slot]
		if off_play.align.has(p.slot):
			spot = off_play.align[p.slot]
			spot.y = minf(spot.y, -0.6)
		p.pos = Vector2(ball_x + spot.x * flip, spot.y)
		if p.group == "WR" or p.slot == "RB" and off_play.formation == "empty":
			p.pos.x = clampf(p.pos.x, -SIDELINE + 2.0, SIDELINE - 2.0)
		p.face = Vector2(0, 1)
	var press := def_play.front == "press"
	var goal_line := def_play.front == "goal line" or to_goal < 8.0
	for p: P in dfn:
		var spot: Vector2 = DEFENSE_SPOTS[p.slot]
		var at := Vector2(ball_x + spot.x, spot.y)
		if p.group == "CB":
			var wr: P = by_slot["o:WR1" if p.slot == "CB1" else "o:WR2"]
			at = Vector2(wr.pos.x + (1.0 if wr.pos.x < ball_x else -1.0), 1.5 if press else 6.5)
		if p.group == "S":
			at.y = minf(at.y, maxf(to_goal - 1.0, 4.0))
		if p.group == "LB" and goal_line:
			at.y = 2.5
		at.y = minf(at.y, maxf(to_goal + 0.5, 1.0)) if p.group != "DL" else at.y
		if def_play.align.has(p.slot):
			var al: Vector2 = def_play.align[p.slot]
			at = Vector2(ball_x + al.x, clampf(al.y, 0.9, maxf(to_goal + 0.5, 1.0)))
		p.pos = at
		p.face = Vector2(0, -1)
	for p: P in players:
		p.pos.x = clampf(p.pos.x, -SIDELINE + 0.8, SIDELINE - 0.8)
		p.hist = [p.pos]
	# coverage targets
	for p: P in dfn:
		match String(p.assign.get("kind", "")):
			"man":
				var on: String = p.assign.get("on", "")
				if on == "":
					on = {"CB1": "WR1", "CB2": "WR2", "SS": "TE", "FS": "WR3", "OLB1": "WR3", "MLB": "RB", "OLB2": "TE"}.get(p.slot, "RB")
				p.cover = by_slot["o:" + on]
			"zone":
				if p.assign.has("at"):
					var at2: Vector2 = p.assign["at"]
					p.zone_anchor = Vector2(clampf(ball_x + at2.x, -SIDELINE + 2, SIDELINE - 2), clampf(minf(at2.y, to_goal + 2.0), 1.0, 40.0))
					p.zone_r = float(p.assign.get("size", 7.0))
				else:
					var z: Array = ZONE_SPOT[p.assign["zone"]]
					var a: Vector2 = z[0]
					p.zone_anchor = Vector2(clampf(ball_x * 0.5 + a.x, -SIDELINE + 3, SIDELINE - 3), minf(a.y, maxf(to_goal + 2.0, 3.0)))
					p.zone_r = z[1]
					var zn := String(p.assign["zone"])
					if zn.begins_with("curl") or zn.begins_with("flat"):
						# the outside underneath zones play off the formation: as wide as the widest
						# receiver on that side (a curl man's job runs curl to flat)
						var sg := signf(a.x)
						var wide := 0.0
						for o: P in off:
							if o.group in ["WR", "TE"] and o.pos.x * sg > wide:
								wide = o.pos.x * sg
						var want := wide - (2.5 if zn.begins_with("flat") else 5.0)
						if want > absf(p.zone_anchor.x):
							p.zone_anchor.x = clampf(sg * want, -SIDELINE + 2, SIDELINE - 2)
						if zn.begins_with("curl"):
							p.zone_r = maxf(p.zone_r, 8.0)
	# line up over the man you have, or toward your zone
	for p: P in dfn:
		if p.group == "DL" or def_play.align.has(p.slot):
			continue
		if p.cover != null and p.group == "CB" and not (p.cover.slot == ("WR1" if p.slot == "CB1" else "WR2")):
			# a corner on someone other than his usual receiver lines up over that man
			var mc := p.cover
			p.pos = Vector2(mc.pos.x + signf(ball_x - mc.pos.x) * 0.8, minf(1.5 if press else 6.0, maxf(to_goal - 0.5, 1.0)))
		elif p.cover != null and p.group != "CB":
			var m := p.cover
			var inside := signf(ball_x - m.pos.x) if absf(m.pos.x - ball_x) > 1.0 else 0.0
			var depth := 4.5 if p.group == "LB" else 6.0
			if m.slot == "RB":
				p.pos = Vector2(m.pos.x * 0.3 + ball_x * 0.7, 4.5)
			else:
				p.pos = Vector2(m.pos.x + inside * 1.0, minf(2.0 if press else depth, maxf(to_goal - 0.5, 1.0)))
		elif String(p.assign.get("kind", "")) == "zone" and p.group == "CB" and String(p.assign.get("zone", "")).begins_with("flat"):
			# a cover-2 corner rolls up on the outside man: jam him, then squat in the flat
			var sg2 := signf(p.zone_anchor.x)
			var wx2 := 0.0
			for o: P in off:
				if o.group in ["WR", "TE"] and o.pos.x * sg2 > wx2:
					wx2 = o.pos.x * sg2
			p.pos = Vector2(sg2 * maxf(wx2 - 1.0, 8.0), minf(2.0, maxf(to_goal - 0.5, 1.0)))
		elif String(p.assign.get("kind", "")) == "zone" and p.group == "CB" and DEEP_ZONES.has(String(p.assign.get("zone", ""))):
			# a deep-zone corner still lines up on the outside man, seven off, and bails from there
			var sg := signf(p.zone_anchor.x) if absf(p.zone_anchor.x) > 1.0 else signf(p.pos.x)
			var wx := 0.0
			for o: P in off:
				if o.group in ["WR", "TE"] and o.pos.x * sg > wx:
					wx = o.pos.x * sg
			p.pos = Vector2(sg * maxf(wx - 1.0, 8.0), minf(7.0, maxf(to_goal - 0.5, 1.0)))
		elif String(p.assign.get("kind", "")) == "zone" and p.group in ["S", "CB"]:
			p.pos = p.pos.lerp(Vector2(p.zone_anchor.x, minf(p.zone_anchor.y - 3.0, maxf(to_goal, 2.0))), 0.6)
		elif String(p.assign.get("kind", "")) == "zone" and (String(p.assign.get("zone", "")).begins_with("curl") or String(p.assign.get("zone", "")).begins_with("flat")):
			# outside underneath: at the apex, between the end man on the line and the receiver
			p.pos = p.pos.lerp(Vector2(p.zone_anchor.x * 0.8, minf(5.0, maxf(to_goal - 0.5, 1.0))), 0.7)
		p.pos.x = clampf(p.pos.x, -SIDELINE + 0.8, SIDELINE - 0.8)
		p.hist = [p.pos]
	_account_for_receivers()
	for p: P in off:
		if String(p.assign.get("kind", "")) == "route":
			_build_route(p)
	var qb: P = by_slot["o:QB"]
	if String(qb.assign.get("kind", "")) == "pass":
		reads = qb.assign["reads"]


## Every receiver is somebody's: a defense with no underneath zones (man, or a blitz behind
## man) that leaves a wide receiver or tight end without a man on him has the nearest
## blitzer stay home and take him ("hot" coverage) - or, failing one, the nearest safety.
## A short pass to a man nobody is on would otherwise run forever.
func _account_for_receivers() -> void:
	var manned := {}
	for d: P in dfn:
		if d.cover != null:
			manned[d.cover] = true
	for o: P in off:
		if not (o.group in ["WR", "TE"]) or manned.has(o) or String(o.assign.get("kind", "")) != "route":
			continue
		# a zone over his side counts: an underneath zone (or a corner's deep zone) within reach
		var watched := false
		for d: P in dfn:
			if String(d.assign.get("kind", "")) != "zone":
				continue
			var deep_z := DEEP_ZONES.has(String(d.assign.get("zone", "")))
			if (not deep_z or d.group == "CB") and absf(d.zone_anchor.x - o.pos.x) < (7.0 if not deep_z else 5.0):
				watched = true
				break
		if watched:
			continue
		var best: P = null
		var bd := INF
		for pass_n in 3:
			for d: P in dfn:
				if d.group == "DL" or d.cover != null:
					continue
				var k := String(d.assign.get("kind", ""))
				var zd := k == "zone" and DEEP_ZONES.has(String(d.assign.get("zone", "")))
				if (pass_n == 0 and k != "blitz") or (pass_n == 1 and not (k == "zone" and not zd)) or (pass_n == 2 and not zd):
					continue
				var dd := absf(d.pos.x - o.pos.x) + 0.3 * absf(d.pos.y - o.pos.y)
				if dd < bd:
					bd = dd
					best = d
			if best != null and bd < 14.0 + 6.0 * pass_n:
				break
			best = null
			bd = INF
		if best != null:
			best.assign = {"kind": "man", "on": o.slot, "stay_home": true}
			best.cover = o
			manned[o] = true


## Route waypoints, absolute. "Out" means toward the near sideline.
## Where a run is aimed (yards across from the ball), for a named gap or "run at X".
static func gap_x_of(a: Dictionary) -> float:
	if a.has("gap_x"):
		return float(a["gap_x"])
	return float(GAP_X.get(String(a.get("gap", "middle")), 0.0))


static func gap_wide(a: Dictionary) -> bool:
	if a.has("gap_x"):
		return absf(float(a["gap_x"])) > 4.0
	var g := String(a.get("gap", ""))
	return g.begins_with("sweep") or g.begins_with("outside")


func _build_route(p: P) -> void:
	var o := 1.0 if p.pos.x >= ball_x - 0.5 else -1.0      # outside direction
	if p.slot == "RB" and absf(p.pos.x - ball_x) < 2.0:
		o = 1.0 if p.pos.x >= ball_x else -1.0
	var name: String = p.assign["route"]
	var dep: float = p.assign.get("depth", -1.0)
	var s := p.pos
	var w: Array = []
	var stop := false
	var dp := func(def: float) -> float: return dep if dep > 0.0 else def
	match name:
		"path":
			for q in p.assign["path"]:
				w.append(s + Vector2((q as Vector2).x * flip, (q as Vector2).y))
			stop = bool(p.assign.get("stop", false))
		"go", "fade":
			w = [s + Vector2(o * (1.5 if name == "fade" else 0.3), 12), s + Vector2(o * (3.0 if name == "fade" else 0.5), 45)]
		"seam":
			w = [s + Vector2(-o * 1.0, 10), s + Vector2(-o * 1.5, 45)]
		"slant":
			var dd: float = dp.call(3.0)
			w = [s + Vector2(0, dd), s + Vector2(-o * 7, dd + 6), s + Vector2(-o * 18, dd + 14)]
		"out":
			var dd: float = dp.call(8.0)
			w = [s + Vector2(0, dd), s + Vector2(o * 4, dd - 0.5), s + Vector2(o * 9, dd - 0.8)]
			stop = true
		"in", "dig":
			var dd: float = dp.call(10.0 if name == "dig" else 7.0)
			w = [s + Vector2(0, dd), s + Vector2(-o * 4, dd), s + Vector2(-o * 30, dd)]
		"post":
			var dd: float = dp.call(10.0)
			w = [s + Vector2(0, dd), s + Vector2(-o * 7, dd + 9), s + Vector2(-o * 14, dd + 30)]
		"corner":
			var dd: float = dp.call(10.0)
			w = [s + Vector2(0, dd), s + Vector2(o * 7, dd + 8), s + Vector2(o * 14, dd + 24)]
		"hitch", "stop":
			var dd: float = dp.call(5.0)
			w = [s + Vector2(0, dd + 0.6), s + Vector2(-o * 0.3, dd)]
			stop = true
		"curl":
			var dd: float = dp.call(10.0)
			w = [s + Vector2(0, dd + 1.0), s + Vector2(-o * 1.2, dd - 1.0)]
			stop = true
		"comeback":
			var dd: float = dp.call(13.0)
			w = [s + Vector2(0, dd + 1.0), s + Vector2(o * 2.0, dd - 2.0)]
			stop = true
		"flat":
			w = [s + Vector2(o * 3, 1.5), s + Vector2(o * 7, 2.5), s + Vector2(o * 10, 3.0)]
			stop = true
		"swing":
			w = [s + Vector2(o * 3, -1.0), s + Vector2(o * 7, 0.5), s + Vector2(o * 9, 2.5)]
			stop = true
		"wheel":
			w = [s + Vector2(o * 4, 0.5), s + Vector2(o * 8, 4.0), s + Vector2(o * 9, 40.0)]
		"drag", "cross":
			var dd: float = dp.call(2.5 if name == "drag" else 8.0)
			w = [s + Vector2(-o * 1.5, dd), s + Vector2(-o * 30, dd + 1.0)]
		"angle":
			w = [s + Vector2(o * 3, 2.0), s + Vector2(-o * 1, 5.0), s + Vector2(-o * 12, 7.0)]
		"screen":
			w = [s + Vector2(o * 3.0, -2.0)]
			stop = true
	# near the goal the end zone is the end of the field: a deep route runs to its back and
	# sits down there, it doesn't carry on out the back of it
	var back := to_goal + 8.0
	var cut := false
	for k in w.size():
		var q: Vector2 = w[k]
		if q.y > back:
			cut = true
		# routes stay on the field: nobody runs a pattern to the sideline paint (arena rules -
		# the ball may go out, the play is made inside)
		w[k] = Vector2(clampf(q.x, -SIDELINE + ROUTE_EDGE, SIDELINE - ROUTE_EDGE), minf(q.y, back))
	if cut:
		stop = true
	p.route = w
	p.wp = 0
	p.route_stop = stop
	p.released = not bool(p.assign.get("chip", false))


## ---- the loop --------------------------------------------------------------------------------

func step() -> void:
	if over:
		return
	t += DT
	if not snapped and t >= 0.3:
		_snap()
	if snapped:
		for p: P in players:
			if t >= p.next_think:
				p.next_think = t + BRAIN_EVERY
				_think(p)
		_assign_blocks()
		for p: P in players:
			_drive(p)
		_resolve_blocks()
		_move_all()
		_ball()
		_contacts()
		_check_end()
	# (a kick return gets longer: the ball's hang time and a run the length of the field). A man
	# still running with the ball is never whistled dead: the cap is for a play gone nowhere.
	var running := carrier != null and carrier.vel.length() > 1.5 and t < PLAY_CAP + 40.0
	if t > PLAY_CAP + (12.0 if air.get("kick", false) else 0.0) and not over and not running:
		_end("whistle", carrier.pos if carrier != null else ball_pos)


## A kick return opens with the kick: the ball comes down from `from` onto the returner (in the
## quarterback's spot) after `hang` seconds while the coverage runs down and his wall waits; then
## he runs it back - or, on a fair catch, the play ends where he catches it.
func start_kick(from: Vector2, hang: float, fair := false, low := false, decide := false) -> void:
	var qb: P = by_slot["o:RB"]        # the returner
	snapped = true
	carry_slot = "RB"
	carrier = null
	ball_state = "air"
	air = {"from": from, "to": qb.pos, "t0": t, "T": hang, "lob": not low, "dist": from.distance_to(qb.pos), "kick": true, "fair": fair, "decide": decide}
	air_target = qb
	ball_pos = from
	var lx := 1e9
	var rx := -1e9
	for e: P in dfn:
		if e.pos.x < lx:
			lx = e.pos.x
			air["contain_l"] = e.idx
		if e.pos.x > rx:
			rx = e.pos.x
			air["contain_r"] = e.idx
	_say("the kick is away")
	_fx("kick", null, qb, qb.pos)


## The kicker stands at the ball (he plays in the coverage's free-safety spot).
func place_kicker(at: Vector2) -> void:
	var k: P = by_slot.get("d:FS")
	if k != null:
		k.pos = at
		k.vel = Vector2.ZERO


## A punt from the snap: the punter fourteen yards behind the line, the coverage holding up the
## rush, the return side's front five coming after him. At the kick a rusher who has got to the
## spot in front of him may block it (why "punt_blocked"); otherwise it goes up and the return
## is played as usual.
var punt := {}
func start_punt(hang: float, fair := false, low := false, mode := "return", side := 1.0, block := false, decide := false) -> void:
	snapped = true
	carrier = null
	ball_state = "punt"
	var pp: P = by_slot.get("d:FS")
	if pp != null:
		pp.pos = Vector2(0.0, 13.5)
		pp.vel = Vector2.ZERO
	punt = {"kick_t": t + 1.9, "hang": hang, "fair": fair, "low": low, "spot": Vector2(0.0, 12.6), "mode": mode, "side": side,
		"block": block, "decide": decide}
	air = {"kick": true, "punting": true}
	ball_pos = Vector2(0.0, 13.5)
	ball_h = 0.6
	_say("the snap to the punter...")


func _drive_punt(p: P) -> void:
	var kp: Vector2 = punt["spot"]
	if p.side == 1:
		if p.slot == "FS":
			_set_want(p, Vector2.ZERO)
			return
		# the coverage holds its ground in front of the nearest rusher
		var best: P = null
		var bd := 4.0
		var pick_up: Array = ["LT", "LG", "C", "RG", "RT"] if not bool(punt.get("block", false)) else ["LT", "LG", "C", "RG", "RT", "TE", "WR1", "WR2", "WR3", "QB"]
		for o: P in off:
			if o.slot in pick_up and o.pos.distance_to(p.pos) < bd:
				bd = o.pos.distance_to(p.pos)
				best = o
		if best != null:
			_toward(p, best.pos + (kp - best.pos).normalized() * 0.8, 0.7, 0.0)
		else:
			_set_want(p, Vector2.ZERO)
		return
	if p.slot == "RB":
		_set_want(p, Vector2.ZERO)
		return
	var rushers := ["LG", "C", "RG"] if float(K.get("punt_rush5", 0.0)) <= 0.0 else ["LT", "LG", "C", "RG", "RT"]
	if bool(punt.get("block", false)):
		# the block call: all ten come after the punter - nobody stays back to hold up the coverage
		rushers = ["LT", "LG", "C", "RG", "RT", "TE", "WR1", "WR2", "WR3", "QB"]
	if p.slot in rushers:
		# the rush: at the spot, held up by any man in the way
		var held := false
		for d: P in dfn:
			if d.slot != "FS" and d.pos.distance_to(p.pos) < 1.25:
				held = true
				break
		_toward(p, kp, 0.25 if held else 1.0, 0.0)
		return
	# the rest drop back to set the wall for the return
	_toward(p, p.pos + Vector2(0, -3.0), 0.5)


func _kick_punt() -> void:
	var kp: Vector2 = punt["spot"]
	var best: P = null
	var bd := 99.0
	for o: P in off:
		if o.down:
			continue
		var d := o.pos.distance_to(kp)
		if d < bd:
			bd = d
			best = o
	var reach := float(K.get("punt_block_r", 1.6))
	if bool(punt.get("block", false)):
		# ten coming, the punter hurries and kicks it lower: the ball is there to be got at
		reach = float(K.get("punt_block_r_all", 4.6))
	var p_block := 0.0
	if best != null and bd < reach:
		p_block = (1.0 - bd / reach) * 0.7 * (0.6 + 0.6 * float(best.body.get("agility", 0.5)))
	if best != null and rng.randf() < p_block:
		stat["punt_blocked_by"] = best.slot
		_say("PUNT BLOCKED by %s!" % best.slot)
		_fx("pbu", best, null, kp)
		ball_pos = kp
		_end("punt_blocked", kp)
		return
	var pp: P = by_slot.get("d:FS")
	var from: Vector2 = pp.pos if pp != null else Vector2(0, 13.0)
	var mode := String(punt.get("mode", "return"))
	if mode != "return":
		# no return: angled out at the sideline, or let go to come down and be downed
		var ret: P = by_slot["o:RB"]
		var land := Vector2(float(punt["side"]) * (SIDELINE + 0.6), ret.pos.y + rng.randf_range(-2.0, 2.0)) if mode == "out" \
			else Vector2(rng.randf_range(-6.0, 6.0), ret.pos.y)
		ball_state = "air"
		air = {"from": from, "to": land, "t0": t, "T": float(punt["hang"]), "lob": true, "dist": from.distance_to(land), "kick": true,
			"punt_land": mode}
		air_target = null
		_say("a coffin corner, angled at the sideline" if mode == "out" else "a high one, left to come down")
		_fx("kick", pp, null, land)
		punt = {}
		return
	var blk := bool(punt.get("block", false))
	start_kick(from, float(punt["hang"]), bool(punt["fair"]), bool(punt["low"]), bool(punt.get("decide", false)) or blk)
	air["after_block"] = blk
	air["punted"] = true
	punt = {}


## A field goal: the snap goes back to the holder seven yards behind the line; the protection
## holds up the rush while the kicker steps into it. When the ball is down and kicked, a rusher
## who has got to the spot in front of the holder may block it; otherwise it flies at the posts,
## good with chance `p_make` (less with a rusher in his face). The play ends with the kick:
## result why "fg_good", "fg_miss" or "fg_blocked".
var fg := {}
func start_fg(p_make: float) -> void:
	snapped = true
	carrier = null
	ball_state = "fg"
	var holder: P = by_slot["o:QB"]
	fg = {"p": p_make, "kick_t": t + 1.35, "spot": holder.pos + Vector2(0, 0.6)}
	air = {"kick": true, "fg": true}
	ball_pos = holder.pos
	ball_h = 0.3
	_say("the snap, the hold...")


## Everybody on a field goal: the protection holds its ground between the rushers and the spot,
## the holder and kicker stay put, the rush goes for the spot.
func _drive_fg(p: P) -> void:
	var kp: Vector2 = fg["spot"]
	if p.side == 0:
		if p.slot == "QB":
			_set_want(p, Vector2.ZERO)
		elif p.slot == "RB":
			# the kicker steps up into the kick
			var go: bool = t > float(fg["kick_t"]) - 0.6
			_toward(p, kp + Vector2(-0.4, -0.9), 0.45 if go else 0.0, 0.0)
		elif p.engaged == null:
			var tgt := p.block_target
			if tgt != null:
				_toward(p, tgt.pos + (kp - tgt.pos).normalized() * 0.9, 1.0, 0.3)
			else:
				_set_want(p, Vector2.ZERO)
		return
	if p.engaged != null:
		return
	# the rush: straight at the spot, the edge men curling in from outside
	_toward(p, kp + Vector2(0, 0.8), 1.0, 0.0)


## The moment of the kick: a rusher at the spot gets a hand on it, or it is away.
func _kick_fg() -> void:
	var kp: Vector2 = fg["spot"]
	var best: P = null
	var bd := 99.0
	for e: P in dfn:
		if e.down or e.engaged != null:
			continue
		var d := e.pos.distance_to(kp)
		if d < bd:
			bd = d
			best = e
	var p_block := 0.01
	if best != null and bd < float(K.get("fg_block_r", 2.0)):
		p_block += (1.0 - bd / float(K.get("fg_block_r", 2.0))) * 0.75 * (0.6 + 0.6 * float(best.body.get("agility", 0.5)))
	if best != null and rng.randf() < p_block:
		stat["fg_blocked_by"] = best.slot
		stat["pbu_by"] = best.slot
		_say("BLOCKED by %s!" % best.slot)
		_fx("pbu", best, null, kp)
		ball_pos = kp
		_end("fg_blocked", kp)
		return
	# a rusher in his face hurries him
	var p := float(fg["p"]) * clampf(0.82 + 0.06 * bd, 0.82, 1.0)
	var good := rng.randf() < p
	var post_y := to_goal + 10.0
	var to := Vector2(0.0, post_y)
	var end_h := 5.2
	var how := "good"
	if not good:
		var roll := rng.randf()
		if roll < 0.4:
			to = Vector2(-4.6, post_y)
			how = "wide left"
			end_h = 4.6
		elif roll < 0.8:
			to = Vector2(4.6, post_y)
			how = "wide right"
			end_h = 4.6
		else:
			to = Vector2(0.0, post_y - 6.0)
			how = "short"
			end_h = 0.2
	fg["good"] = good
	fg["how"] = how
	var dist := kp.distance_to(to)
	ball_state = "air"
	air = {"from": kp, "to": to, "t0": t, "T": clampf(0.6 + dist / 30.0, 0.9, 2.4), "lob": true, "dist": dist, "kick": true,
		"fg": true, "end_h": end_h}
	air_target = null
	_say("the kick is up...")
	_fx("kick", by_slot["o:RB"], null, to)


## A squib or an onside kick: driven into the turf from `from`, the ball bounces and skitters
## along it - each hop a little off line, a football being the shape it is - roughly `dist`
## yards toward `aim_x`, until somebody falls on it. The receiving side may field it anywhere
## and run it back; the kicking side may only recover it once it has gone ten yards.
func start_ground_kick(from: Vector2, kind: String, dist: float, aim_x: float) -> void:
	start_kick(from, 1.0, false, true)
	ground_kick = kind
	ball_state = "bounce"
	air["ground"] = true
	air["kick_from"] = from
	ball_h = 0.15
	var dir := (Vector2(aim_x, from.y - dist) - from).normalized()
	if kind == "onside":
		# kicked down into the turf: one big hop over the front line's heads, then it skitters
		ball_vz = rng.randf_range(4.0, 6.5)
		ball_vel = dir * sqrt(2.0 * GROUND_DRAG * dist) * rng.randf_range(0.6, 0.75)
	else:
		# a low liner that skips along
		ball_vz = rng.randf_range(1.5, 3.0)
		ball_vel = dir * sqrt(2.0 * GROUND_DRAG * dist) * rng.randf_range(1.0, 1.15) * float(K.get("squib_pace", 1.0))
	_say("%s kick, bouncing along the ground" % kind)


const GROUND_DRAG := 5.0       # yards a second, each second, a ball rolling on the turf loses
const GRAVITY := 10.7          # yards a second, each second


func _bounce_ball() -> void:
	ball_pos += ball_vel * DT
	if ball_h > 0.16 or ball_vz > 0.0:
		ball_vz -= GRAVITY * DT
		ball_h += ball_vz * DT
		if ball_h <= 0.15:
			ball_h = 0.15
			var hit := -ball_vz
			ball_vz = 0.0
			if hit > 1.2:
				# a football comes off the turf any which way: up, short, off to one side
				ball_vz = hit * rng.randf_range(0.3, 0.7)
				ball_vel = ball_vel.rotated(rng.randfn(0.0, 0.25)) * rng.randf_range(0.78, 0.95)
	else:
		var sp := maxf(0.0, ball_vel.length() - GROUND_DRAG * DT)
		ball_vel = ball_vel.normalized() * sp if sp > 0.0 else Vector2.ZERO
		# it catches a point and hops up again
		if sp > 3.0 and rng.randf() < 1.2 * DT:
			ball_vz = rng.randf_range(1.5, 3.5)
			ball_vel = ball_vel.rotated(rng.randfn(0.0, 0.3))
	if absf(ball_pos.x) > SIDELINE:
		ball_pos.x = signf(ball_pos.x) * SIDELINE
		_say("the kick rolls out of bounds")
		_end("kick_out", ball_pos)
		return
	# somebody gets to it and tries to fall on it; a miss can knock it on again
	var kf: Vector2 = air.get("kick_from", Vector2.ZERO)
	var gone := kf.y - ball_pos.y
	for p: P in players:
		if p.down or ball_h > 1.7 or p.pos.distance_to(ball_pos) > 0.9:
			continue
		if p.side == 1 and gone < 10.0:
			continue                # the kicking side may not touch it before ten yards
		var hop := clampf(ball_h / 1.5, 0.0, 1.0)
		var speed := ball_vel.length()
		var chance := clampf(0.3 + 0.12 * _skill(p, "hands"), 0.1, 0.6) * (1.0 - 0.6 * hop) * clampf(1.0 - speed / 18.0, 0.15, 1.0)
		if _front_man(p) and speed > 5.0:
			chance *= 0.3            # turned to block, not looking for it
		for q: P in _enemies(p):
			if not q.down and q.pos.distance_to(ball_pos) < 1.6:
				chance *= 0.5        # somebody is diving in on it too
				break
		if p.side == 1 and ground_kick == "onside":
			chance *= float(K.get("onside_dive", 1.8))
		if rng.randf() < chance:
			_field_ground(p)
			return
		if rng.randf() < 0.08 + 0.15 * hop + speed * 0.01:
			# he gets a hand to it and it squirts away
			ball_vel = (ball_pos - p.pos).normalized() * rng.randf_range(2.0, 5.0)
			ball_vz = rng.randf_range(1.0, 2.5)
			_fx("drop", p, null, ball_pos)
	if t > 9.0:
		_end("kick_dead", ball_pos)


## `p` falls on the bouncing kick: his side runs it back, theirs has recovered it.
func _field_ground(p: P) -> void:
	_fx("recover", p, null, ball_pos)
	stat["field_y"] = ball_pos.y
	carrier = p
	ball_state = "held"
	handed = true
	handoff_t = t
	ground_kick = ""
	if p.side == 0:
		air_target = p
		carry_slot = p.slot
		stat["fielder"] = p.slot
		_say("%s fields it on the bounce" % p.slot)
	else:
		stat["kick_rec"] = p.slot
		_say("THE KICKING TEAM RECOVERS (%s)" % p.slot)
		_end("kick_recovered", p.pos)


## One of the receiving side's front line on a kickoff (the linemen's spots).
func _front_man(p: P) -> bool:
	return p.side == 0 and p.slot in ["LT", "LG", "C", "RG", "RT"]


## Who goes for a bouncing kick: the receiving side's two nearest field it and the rest block;
## the kicking side's nearest four go for the ball and the rest keep their lanes beyond it.
func _drive_bounce(p: P) -> void:
	var lead := ball_pos + ball_vel * 0.35
	var mine := 0
	var d := p.pos.distance_to(lead)
	var skip_front := ground_kick == "squib" and ball_vel.length() > 5.0
	for q: P in (off if p.side == 0 else dfn):
		if q != p and not q.down and q.pos.distance_to(lead) < d and not (skip_front and _front_man(q)):
			mine += 1
	var fielders := 2 if p.side == 0 else 4
	if skip_front and _front_man(p):
		fielders = 0                # the front line turns and blocks; the ball skips past them
	if mine < fielders:
		_toward(p, lead, 1.0, 0.0)
		return
	if p.side == 0:
		if p.block_target != null:
			var tgt := p.block_target
			_toward(p, tgt.pos + (ball_pos - tgt.pos).normalized() * 1.0, 0.85, 0.0)
		else:
			_toward(p, ball_pos + Vector2((p.pos.x - ball_pos.x) * 0.6, -3.0), 0.6, 0.0)
		return
	_toward(p, ball_pos + Vector2((p.pos.x - ball_pos.x) * 0.6, -4.0), 1.0, 0.0)


## Arena rules: the ball can go out, but nobody makes a play out there. A player who reaches
## the sideline is held on it (his outward step stopped), unless he is a ball carrier told to
## get out of bounds.
func _wall(p: P) -> void:
	var lim := SIDELINE - WALL
	if absf(p.pos.x) <= lim:
		return
	if p == carrier and p.intent == "out_of_bounds":
		return
	var sg := signf(p.pos.x)
	p.pos.x = sg * lim
	if p.vel.x * sg > 0.0:
		p.vel.x = 0.0


func run_to_end() -> Dictionary:
	var guard := 0
	while not over and guard < 2000:
		step()
		guard += 1
	return result


func _snap() -> void:
	snapped = true
	var qb: P = by_slot["o:QB"]
	carrier = qb
	ball_state = "held"
	_say("snap")
	# play action / handoff bookkeeping
	if String(qb.assign.get("kind", "")) == "carry":
		carry_slot = "QB"
	# press: a corner on top of his man jams the release
	for d: P in dfn:
		if d.cover != null and d.pos.distance_to(d.cover.pos) < 3.0 and def_play.front == "press":
			var m := d.cover
			var win := float(d.body["power"]) * 0.6 + d.d("aggression") * 0.5 - float(m.body["agility"]) * 0.5 - float(m.body["power"]) * 0.3
			m.mem["_jam_until"] = t + clampf(0.15 + win, 0.1, 0.7)


## ---- the brain -------------------------------------------------------------------------------

func _think(p: P) -> void:
	if p.brain == null or p.down:
		p.intent = "assignment"
		return
	p.intent = "assignment"
	var key := "%d:%s" % [p.team, p.brain.name]
	if not tally.has(key):
		tally[key] = {}
	p.last_rule = Dsl.run(p.brain.rules, _sense.bind(p), _act.bind(p), p.mem, t, Brain.MODIFIERS, tally[key])


func _sense(id: String, a: Array, p: P) -> bool:
	match id:
		"always": return true
		"chance": return rng.randf() < 1.0 - pow(1.0 - clampf(float(a[0]), 0.0, 0.999), BRAIN_EVERY)
		"have_ball": return carrier == p and ball_state == "held"
		"mate_ball": return carrier != null and carrier.side == p.side and carrier != p and ball_state == "held" and not _qb_holding()
		"enemy_ball": return carrier != null and carrier.side != p.side and ball_state == "held" and not _qb_holding()
		"ball_air": return ball_state == "air"
		"thrown_to_me": return ball_state == "air" and air_target == p
		"thrown_to_my_man": return ball_state == "air" and p.cover != null and air_target == p.cover
		"ball_my_way": return ball_state == "air" and p.pos.distance_to(air["to"]) < 8.0
		"ball_loose": return ball_state == "loose"
		"before_throw": return ball_state == "held" and carrier != null and carrier.slot == "QB" and carrier.side == 0 and not thrown and not handed and not qb_runner and String(carrier.assign.get("kind", "")) == "pass"
		"after_handoff": return handed
		"run_play": return not pass_play
		"pass_play": return pass_play
		"they_run": return p.side == 1 and _run_read(p)
		"they_pass": return p.side == 1 and (thrown or (pass_play and t > 1.2 and not handed))
		"qb_scrambling": return scrambling or qb_runner
		"assignment_is": return String(p.assign.get("kind", "")) == String(a[0]) or (a[0] == "zone" and p.assign.get("kind", "") == "zone")
		"position_is": return p.slot.to_lower() == String(a[0]) or p.group.to_lower() == String(a[0])
		"time_over": return t - 0.3 > float(a[0])
		"time_under": return t - 0.3 < float(a[0])
		"drop_done": return bool(p.mem.get("_drop_done", false))
		"route_done": return p.route_done
		"enemy_within": return _nearest_enemy_d(p, false) < float(a[0])
		"rusher_within": return _rusher_d_seen(p) < float(a[0])
		"pressure": return _rusher_d_seen(p) < 2.2
		"pocket_collapsing": return _rushers_within(p, 3.0, true) + _pushed_back(p) >= 2
		"clean_pocket": return _rusher_d_seen(p) > 4.0
		"blocker_ahead": return _blocker_ahead(p) != null
		"open_field": return _open_field(p)
		"crowd_ahead": return _crowd_ahead(p) >= 3
		"one_to_beat": return _crowd_ahead(p) == 1
		"sideline_within": return SIDELINE - absf(p.pos.x) < float(a[0])
		"engaged": return p.engaged != null
		"free": return p.engaged == null
		"carrier_within": return carrier != null and ball_state == "held" and carrier.side != p.side and p.pos.distance_to(carrier.pos) < float(a[0])
		"carrier_past": return carrier != null and carrier.side != p.side and _past(carrier, p)
		"carrier_outside": return carrier != null and absf(carrier.pos.x - ball_x) > absf(p.pos.x - ball_x) + 1.0
		"qb_within": return p.pos.distance_to((by_slot["o:QB"] as P).pos) < float(a[0])
		"my_man_open": return p.cover != null and _sep(p.cover) > 2.5
		"my_man_beyond": return p.cover != null and p.pos.distance_to(p.cover.pos) > float(a[0])
		"my_man_within": return p.cover != null and p.pos.distance_to(p.cover.pos) < float(a[0])
		"receiver_in_zone": return _zone_threat(p) != null
		"deep_threat": return _deepest_receiver_y() > p.pos.y - 3.0
		"target_open": return _best_read(p, 1.6 - 1.0 * p.d("risk"))["r"] != null
		"deep_open": return _best_read(p, 1.4 - 0.8 * p.d("risk"), 15.0)["r"] != null
		"first_open": return not reads.is_empty() and _open(p, by_slot["o:" + reads[0]]) > 1.6 - 1.0 * p.d("risk")
		"checkdown_open": return _checkdown(p) != null
		"slot_open":
			var k := "o:" + String(a[0]).to_upper()
			return by_slot.has(k) and _open(p, by_slot[k]) > 1.6 - 1.0 * p.d("risk")
		"open_by": return _best_read(p, float(a[0]))["r"] != null
		"none_open": return _best_read(p, 1.0)["r"] == null
		"i_am_open": return _sep(p) > 2.5
		"past_los": return _dirpos(p) > 0.0
		"behind_los": return _dirpos(p) <= 0.0
		"past_sticks": return p.pos.y >= sticks
		"short_sticks": return p.pos.y < sticks
		"sticks_within": return absf(sticks - p.pos.y) < float(a[0])
		"goal_within": return (to_goal - p.pos.y if p.side == 0 else p.pos.y + own_goal) < float(a[0])
		"red_zone": return to_goal < 20.0
		"down_is": return int(ctx["down"]) == int(a[0])
		"third_down": return int(ctx["down"]) == 3
		"fourth_down": return int(ctx["down"]) == 4
		"to_go_over": return float(ctx["to_go"]) > float(a[0])
		"to_go_under": return float(ctx["to_go"]) < float(a[0])
		"winning": return _diff(p) > 0
		"losing": return _diff(p) < 0
		"trailing_by": return -_diff(p) > int(a[0])
		"leading_by": return _diff(p) > int(a[0])
		"clock_under": return float(ctx.get("clock", 900)) < float(a[0])
		"quarter_is": return int(ctx.get("quarter", 1)) == int(a[0])
		"late_game": return int(ctx.get("quarter", 1)) == 4 and float(ctx.get("clock", 900)) < 240.0
		"phase_is": return p.phase == String(a[0])
	return false


func _act(id: String, a: Array, p: P) -> bool:
	var qb_live := ball_state == "held" and carrier == p and p.slot == "QB" and not thrown and not handed and _dirpos(p) <= 0.5 and String(p.assign.get("kind", "")) == "pass" and not qb_runner
	# a scrambling quarterback is getting away first: his brain's throws wait a moment
	if qb_live and scrambling and t - float(p.mem.get("_scr_t", -9.0)) < float(K.get("scr_settle", 0.6)):
		qb_live = false
	var ball_mine := ball_state == "held" and carrier == p
	match id:
		"assignment":
			p.intent = "assignment"
			return true
		"hold":
			p.intent = "hold"
			return true
		"set_phase":
			p.phase = String(a[0])
			return true
		# --- QB
		"throw_open":
			if not qb_live:
				return false
			var b := _best_read(p, 1.6 - 1.0 * p.d("risk"), -99.0, 99.0, _smart_roll(p))
			if b["r"] != null and _smart_wait(p, b["r"]):
				return false
			return b["r"] != null and _throw(p, b["r"])
		"throw_first":
			if not qb_live or reads.is_empty():
				return false
			if _smart_wait(p, by_slot["o:" + reads[0]]):
				return false
			return _throw(p, by_slot["o:" + reads[0]])
		"throw_best":
			if not qb_live:
				return false
			var b := _best_read(p, -99.0, -99.0, 99.0, _smart_roll(p))
			return b["r"] != null and _throw(p, b["r"])
		"throw_deep":
			if not qb_live:
				return false
			var b := _best_read(p, 0.6 - 0.9 * p.d("risk"), 15.0)
			return b["r"] != null and _throw(p, b["r"])
		"throw_short":
			if not qb_live:
				return false
			var b := _best_read(p, 1.2 - 0.8 * p.d("risk"), -99.0, 8.0)
			return b["r"] != null and _throw(p, b["r"])
		"throw_checkdown":
			if not qb_live:
				return false
			var r := _checkdown(p)
			return r != null and _throw(p, r)
		"throw_to":
			if not qb_live:
				return false
			var k := "o:" + String(a[0]).to_upper()
			return by_slot.has(k) and k != "o:QB" and _throw(p, by_slot[k])
		"throw_away":
			if not qb_live:
				return false
			if _try_escape(p, true):
				return true        # he gets out of it instead
			_throw_away(p)
			return true
		"scramble":
			if not qb_live:
				return false
			scrambling = true
			p.intent = "scramble"
			return true
		"tuck_run":
			if not (ball_mine and p.slot == "QB" and not thrown and not handed):
				return false
			qb_runner = true
			p.intent = "daylight"
			_say("QB keeps it")
			return true
		"step_up":
			if not qb_live:
				return false
			p.intent = "step_up"
			return true
		"take_sack":
			if not qb_live:
				return false
			p.intent = "hold"
			return true
		"next_read":
			if not qb_live:
				return false
			read_idx = (read_idx + 1) % maxi(reads.size(), 1)
			read_t = t
			return true
		# --- ball carrier
		"daylight", "follow_blocker", "cut_upfield", "bounce", "reverse_field", "out_of_bounds", "go_down", "pylon":
			if not _is_runner(p):
				return false
			if id == "follow_blocker" and _blocker_ahead(p) == null:
				return false
			p.intent = id
			return true
		"juke":
			if not _is_runner(p) or t < p.juke_cd or _nearest_enemy_d(p, false) > 3.0:
				return false
			p.juke_until = t + 0.4
			p.juke_cd = t + 1.6
			_fx("juke", p, _nearest_enemy(p, false))
			p.slow_until = maxf(p.slow_until, t + 0.3)   # a juke costs a step
			var e := _nearest_enemy(p, false)
			if e != null:
				var side := signf(p.pos.x - e.pos.x)
				if side == 0.0:
					side = 1.0 if rng.randf() < 0.5 else -1.0
				p.vel += Vector2(side * 4.0 * float(p.body["agility"]), 0)
			return true
		"stiff_arm":
			if not _is_runner(p) or t < p.stiff_cd or _nearest_enemy_d(p, false) > 2.0:
				return false
			p.stiff_until = t + 0.5
			p.stiff_cd = t + 1.0
			_fx("stiff_arm", p, _nearest_enemy(p, false))
			return true
		"lower_shoulder":
			if not _is_runner(p):
				return false
			p.manner["lower_shoulder"] = true
			return true
		"protect":
			if not ball_mine:
				return false
			p.manner["protect"] = true
			return true
		# --- receivers
		"break_off":
			if p.side != 0 or ball_mine or String(p.assign.get("kind", "")) != "route":
				return false
			p.intent = "break_off"
			return true
		"settle":
			if p.side != 0 or ball_mine or String(p.assign.get("kind", "")) != "route" or thrown:
				return false
			p.intent = "settle"
			return true
		"go_deep":
			if p.side != 0 or ball_mine or thrown:
				return false
			p.intent = "go_deep"
			return true
		"high_point":
			p.manner["high_point"] = true
			return true
		"secure":
			p.manner["secure"] = true
			return true
		"block_downfield":
			if carrier == null or carrier.side != p.side or carrier == p or ball_state != "held" or _qb_holding():
				return false
			p.intent = "block_downfield"
			return true
		# --- blockers
		"block", "pass_block", "drive_block", "cut_block", "double_team", "pick_up_blitz":
			if p.side != 0 or ball_mine:
				return false
			if id == "pick_up_blitz" and _free_rusher(p) == null:
				return false
			p.intent = id
			return true
		"release":
			if p.side != 0 or p.route.is_empty():
				return false
			p.released = true
			if p.engaged != null:
				_unlock(p)
			p.intent = "assignment"
			return true
		# --- defense
		"rush", "bull_rush", "speed_rush", "contain", "spy", "cover_man", "drop_zone", "stay_deep", "pursue", "fill_gap", "blitz", "go_ball":
			if p.side != 1 and id != "pursue" and id != "go_ball":
				return false
			if id == "cover_man" and p.cover == null:
				return false
			if id == "go_ball" and ball_state != "loose":
				return false
			p.intent = id
			return true
		"spin_move":
			if p.engaged == null or t < p.juke_cd:
				return false
			p.juke_cd = t + 2.0
			if rng.randf() < 0.22 + 0.3 * float(p.body["agility"]) - 0.1 * float(p.engaged.body["agility"]):
				_shed(p)
			return true
		"shed":
			if p.engaged == null:
				return false
			p.intent = "shed"
			return true
		"play_ball":
			if ball_state != "air":
				return false
			p.intent = "play_ball"
			return true
		"jump_route":
			if p.side != 1 or thrown:
				return false
			p.intent = "jump_route"
			return true
		"tackle":
			if carrier == null or carrier.side == p.side:
				return false
			p.intent = "pursue"
			return true
		"wrap_up", "hit_hard", "strip":
			if p.side == (carrier.side if carrier != null else 0) and ball_state == "held":
				return false
			p.manner[id] = true
			return true
	return false


## ---- reading the field ----------------------------------------------------------------------

func _diff(p: P) -> int:
	var d := int(ctx.get("score_diff", 0))
	return d if p.side == 0 else -d


func _dirpos(p: P) -> float:
	return p.pos.y


## The quarterback still has it behind the line, not yet thrown, handed off or run.
func _qb_holding() -> bool:
	return carrier != null and carrier.slot == "QB" and carrier.side == 0 and not thrown and not handed and not qb_runner


func _is_runner(p: P) -> bool:
	if ball_state != "held" or carrier != p:
		return false
	if p.slot == "QB" and p.side == 0 and not thrown and not handed:
		return qb_runner or (scrambling and p.pos.y > 0.0)
	return true


func _run_read(p: P) -> bool:
	if handed and bool(ctx.get("set_edge", false)):
		return true            # keyed on the back: they have seen this before
	if handed and t - handoff_t > 0.35 - 0.2 * p.d("vision"):
		return true
	if qb_runner or (carrier != null and carrier.side == 0 and carrier.pos.y > 0.5):
		return true
	return false


func _enemies(p: P) -> Array:
	return dfn if p.side == 0 else off


func _mates(p: P) -> Array:
	return off if p.side == 0 else dfn


func _nearest_enemy(p: P, free_only: bool) -> P:
	var best: P = null
	var bd := 1e9
	for e: P in _enemies(p):
		if e.down or (free_only and e.engaged != null):
			continue
		var d := p.pos.distance_squared_to(e.pos)
		if d < bd:
			bd = d
			best = e
	return best


func _nearest_enemy_d(p: P, free_only: bool) -> float:
	var e := _nearest_enemy(p, free_only)
	return p.pos.distance_to(e.pos) if e != null else 99.0


## A rusher is a free defender who has got into the backfield.
## The rush as the quarterback sees it: where the rushers were a moment ago (0.2-0.5 s, less
## with a high IQ) - by the time he knows a man is free, the man is closer than that.
func _seen_pos(e: P, p: P) -> Vector2:
	# only a man who has just come free of a block is a surprise; a blitzer he saw coming
	if t - float(e.mem.get("_shed_t", -9.0)) > 0.6:
		return e.pos
	var lag := clampf(float(K.get("qb_react", 0.45)) / clampf(float(p.body.get("iq", 1.0)), 0.6, 1.6), 0.0, 0.5)
	var n := clampi(int(round(lag / DT)), 0, e.hist.size() - 1)
	return e.hist[e.hist.size() - 1 - n] if e.hist.size() > n else e.pos


func _rusher_d_seen(p: P) -> float:
	var bd := 99.0
	for e: P in dfn:
		if e.down or e.engaged != null or e.pos.y > -0.3:
			continue
		bd = minf(bd, p.pos.distance_to(_seen_pos(e, p)))
	return bd


func _rusher_d(p: P) -> float:
	var bd := 99.0
	for e: P in dfn:
		if e.down or e.engaged != null or e.pos.y > -0.3:
			continue
		bd = minf(bd, p.pos.distance_to(e.pos))
	return bd


## Rushers still locked up with a blocker but driven back into the quarterback's lap.
func _pushed_back(p: P) -> int:
	var n := 0
	for e: P in dfn:
		if not e.down and e.engaged != null and e.group == "DL" and p.pos.distance_to(e.pos) < 2.2:
			n += 1
	return n


func _rushers_within(p: P, r: float, seen := false) -> int:
	var n := 0
	for e: P in dfn:
		if not e.down and e.engaged == null and e.pos.y <= -0.3 and p.pos.distance_to(_seen_pos(e, p) if seen else e.pos) < r:
			n += 1
	return n


func _enemies_within(p: P, r: float, free_only: bool) -> int:
	var n := 0
	for e: P in _enemies(p):
		if not e.down and (not free_only or e.engaged == null) and p.pos.distance_to(e.pos) < r:
			n += 1
	return n


func _attack_dir(p: P) -> float:
	return 1.0 if p.side == 0 else -1.0


func _crowd_ahead(p: P) -> int:
	var dir := _attack_dir(p)
	var n := 0
	for e: P in _enemies(p):
		if e.down or e.engaged != null:
			continue
		var rel := e.pos - p.pos
		if rel.y * dir > -1.0 and rel.length() < 10.0:
			n += 1
	return n


func _open_field(p: P) -> bool:
	var dir := _attack_dir(p)
	for e: P in _enemies(p):
		if e.down:
			continue
		var rel := e.pos - p.pos
		if rel.y * dir > -1.5 and rel.length() < 6.0:
			return false
	return true


func _blocker_ahead(p: P) -> P:
	var dir := _attack_dir(p)
	var best: P = null
	var bd := 1e9
	for m: P in _mates(p):
		# a lead blocker on the move, not a lineman already locked up on the line
		if m == p or m.down or m.engaged != null:
			continue
		var rel := m.pos - p.pos
		if rel.y * dir > 0.3 and rel.y * dir < 7.0 and absf(rel.x) < 4.0:
			var d := rel.length()
			if d < bd:
				bd = d
				best = m
	return best


func _past(c: P, p: P) -> bool:
	var dir := _attack_dir(c)
	return (c.pos.y - p.pos.y) * dir > 1.0


## How far the nearest defender is from a receiver, standing still.
func _sep(r: P) -> float:
	var bd := 99.0
	for e: P in _enemies(r):
		if e.down:
			continue
		bd = minf(bd, r.pos.distance_to(e.pos))
	return bd


## How long a deep ball hangs (1 = an average arm): a big arm drives it, a weak one floats it.
func _hang(qb: P) -> float:
	return clampf(1.0 - float(K.get("arm_hang", 0.5)) * _skill(qb, "arm"), 0.4, 1.6) if qb != null else 1.0


func _ball_speed(dist: float) -> float:
	var qb: P = by_slot.get("o:QB")
	var arm := float(qb.body.get("arm", QB_ARM)) if qb != null else QB_ARM
	var zip := clampf(1.0 + float(K.get("arm_zip", 0.12)) * _skill(qb, "arm"), 0.8, 1.2) if qb != null else 1.0
	return (17.5 + 6.0 * arm * clampf(dist / 30.0, 0.3, 1.0)) * zip


## Where the ball would meet the receiver and how long it would fly.
func _lead(qb: P, r: P, vm := 1.0) -> Array:
	var c := r.pos
	var T := 0.3
	for _i in 3:
		var dist := qb.pos.distance_to(c)
		T = 0.18 + dist / (_ball_speed(dist) * vm) + (0.25 * _hang(qb) if dist > 28.0 and vm <= 1.0 else 0.0)
		c = _predict(r, T)
	# never lead him further than he can actually run before the ball gets there (a route that
	# cuts, or a receiver still speeding up, would otherwise leave the ball landing on nobody)
	var can := _avg_speed(r, maxf(T - 0.15, 0.1)) * maxf(T - 0.15, 0.1) * 0.9
	if r.pos.distance_to(c) > can:
		c = r.pos + (c - r.pos).normalized() * can
	# never lead him out of the back of the end zone
	c.y = minf(c.y, to_goal + 8.5)
	return [c, T]


## How fast he'll go on average over the next `dt` seconds: from the speed he has now, picking up
## at his acceleration to his top speed (a tight end still getting going off the line, or bumped
## by a linebacker, is not yet at full speed - leading him as if he were overthrows him).
func _avg_speed(r: P, dt: float) -> float:
	var v := minf(r.vel.length(), r.spd())
	var top := r.spd()
	var a := maxf(float(r.body.get("accel", 8.0)), 1.0)
	var t_up := (top - v) / a
	if dt <= t_up:
		return v + 0.5 * a * dt
	return (top * dt - 0.5 * (top - v) * t_up) / maxf(dt, 0.001)


## Where a receiver will be in `dt` seconds, following his route.
func _predict(r: P, dt: float) -> Vector2:
	if r.route.is_empty() or r.route_done and r.route_stop or r.intent == "settle":
		if r.route_stop or r.intent == "settle":
			return r.pos + r.vel * minf(dt, 0.2)
		return r.pos + r.vel * dt
	var pos := r.pos
	var left := dt * _avg_speed(r, dt) * 0.95
	var k := r.wp
	# a cut costs time: he has to stop his old way and get going the new one (a tight end, slower
	# to change pace, loses more) - leading him as if he took the corner at full speed throws
	# the ball to where he isn't
	if k < r.route.size() and r.vel.length() > 1.0:
		var leg := (r.route[k] as Vector2 - pos)
		if leg.length() > 0.3:
			var cosang := clampf(r.vel.normalized().dot(leg.normalized()), -1.0, 1.0)
			var v := r.vel.length()
			var turn_t := v * sqrt(2.0 * (1.0 - cosang)) / maxf(float(r.body.get("accel", 8.0)), 1.0)
			left = maxf(left - turn_t * v * 0.6, 0.0)
	while left > 0.0 and k < r.route.size():
		var w: Vector2 = r.route[k]
		var d := pos.distance_to(w)
		if d <= left:
			pos = w
			left -= d
			k += 1
		else:
			pos += (w - pos).normalized() * left
			left = 0.0
	if left > 0.0 and not r.route_stop and r.route.size() >= 2:
		var dir := (r.route[r.route.size() - 1] - r.route[r.route.size() - 2] as Vector2).normalized()
		pos += dir * left
	pos.x = clampf(pos.x, -SIDELINE + 0.5, SIDELINE - 0.5)
	return pos


## How open a throw to r would be: the margin the nearest defender has to make up when the
## ball arrives (yards; positive = open), less a penalty for a defender in the lane.
func _open(qb: P, r: P) -> float:
	if r == null or r.down or r.engaged != null or (r.group == "OL"):
		return -99.0
	if r.assign.get("kind", "") != "route" and r.intent != "break_off" and not (scrambling and r.group in ["WR", "TE", "RB"]):
		if not (r.slot == "RB" and t > 1.5):
			return -99.0
	if not r.released:
		return -99.0
	var lc := _lead(qb, r)
	var c: Vector2 = lc[0]
	var T: float = lc[1]
	if absf(c.x) > SIDELINE - THROW_EDGE or c.y > to_goal + 9.5:
		return -99.0
	var margin := 99.0
	for e: P in dfn:
		if e.down:
			continue
		var reach := e.spd() * maxf(T - 0.35 + 0.3 * float(e.body["agility"]) - 0.25, 0.0) * 0.75
		if e.engaged != null:
			reach *= 0.3
		var m := e.pos.distance_to(c) - reach - REACH * 0.8
		# in the lane: under the throw, close to the line from qb to c
		var seg := c - qb.pos
		var tt := clampf((e.pos - qb.pos).dot(seg) / maxf(seg.length_squared(), 0.01), 0.0, 1.0)
		var lane := e.pos.distance_to(qb.pos + seg * tt)
		if tt > 0.25 and tt < 0.92 and lane < 1.6 and T > 0.6:
			m = minf(m, lane - 1.6)
		margin = minf(margin, m)
	return margin


## How often this quarterback thinks it through (IQ): the chance he weighs his options.
func _smart_roll(p: P) -> bool:
	var qiq := clampf(float(p.body.get("iq", 1.0)), 0.6, 1.4)
	return rng.randf() < clampf((qiq - 0.7) * float(K.get("qb_smart", 1.4)), 0.05, 0.8)


## A dump-off this early, with the rush not on him yet: a sharp passer lets the deeper routes
## develop instead of taking it.
func _smart_wait(p: P, r: P) -> bool:
	if p.slot != "QB" or r == null:
		return false
	var qiq := clampf(float(p.body.get("iq", 1.0)), 0.6, 1.4)
	# behind on the scoreboard, a sharp passer gives the deep routes longer to come open (more
	# so the further behind and the later it is) - and takes the odd extra sack for it
	var wait := float(K.get("qb_wait", 1.9)) * qiq
	var sd := int(ctx.get("score_diff", 0))
	if sd < 0:
		var late := 1.0 if int(ctx.get("quarter", 1)) >= 3 else 0.5
		wait *= 1.0 + float(K.get("qb_wait_behind", 0.5)) * clampf(-sd / 7.0, 0.3, 1.0) * late
	if t - 0.3 > wait or _rusher_d_seen(p) < float(K.get("qb_calm", 2.6)):
		return false
	if _throw_value(_predict(r, 0.8).y, _open(p, r)) >= float(K.get("qb_dump", 0.0)):
		return false
	return _smart_roll(p)


## What a smart passer weighs: the yards (where the catch is, plus room to run after it) times
## the chance it is completed - a tight window downfield is worth less than an open man short.
func _throw_value(depth: float, o: float) -> float:
	var yards := clampf(depth, -3.0, 30.0) + float(K.get("qb_room", 1.5)) * clampf(o, 0.0, 4.0)
	return yards * clampf(0.35 + float(K.get("qb_safe", 0.22)) * o, 0.05, 1.0)


## A sharp passer wants a bigger window the longer the ball will hang in the air (the defense
## breaks on it); a dull one throws it as if the window will stay open.
func _care(qb: P, r: P) -> float:
	if qb.slot != "QB" or r == null:
		return 0.0
	var qiq := clampf(float(qb.body.get("iq", 1.0)), 0.6, 1.4)
	var T: float = _lead(qb, r)[1]
	return maxf(qiq - 0.8, 0.0) * float(K.get("qb_care", 0.0)) * maxf(T - 0.9, 0.0)


## How wrong a quarterback's read of "how open is he" can be: a low-IQ passer sees men open
## who aren't (and the other way round); a sharp one sees the field as it is.
func _misread(qb: P) -> float:
	if qb.slot != "QB":
		return 0.0
	var sig := float(K.get("misread", 0.9)) * maxf(1.2 - clampf(float(qb.body.get("iq", 1.0)), 0.6, 1.4), 0.0)
	return rng.randfn(0.0, sig) if sig > 0.0 else 0.0


func _best_read(qb: P, need: float, min_depth := -99.0, max_depth := 99.0, value := false) -> Dictionary:
	var best: P = null
	var bs := -1e9
	var order: Array = reads if not reads.is_empty() else ["WR1", "WR2", "WR3", "TE", "RB"]
	for i in order.size():
		var r: P = by_slot["o:" + order[i]]
		var depth := _predict(r, 0.8).y
		if depth < min_depth or depth > max_depth:
			continue
		var o := _open(qb, r) + _misread(qb) - _care(qb, r)
		if o < need:
			continue
		# reads earlier in the order and further downfield are worth a little more
		var s := minf(o, 4.0) * (0.6 + 0.4 * qb.d("vision")) - i * 0.35 + clampf(depth, -3.0, 25.0) * (0.04 + 0.07 * qb.d("risk"))
		if value:
			# what a smart passer weighs: where the catch is, plus the room to run after it
			s = _throw_value(depth, o) - i * 0.2
		if s > bs:
			bs = s
			best = r
	return {"r": best, "s": bs}


func _checkdown(qb: P) -> P:
	var best: P = null
	var bo := 1.0 - qb.d("risk")
	for s in ["RB", "TE"]:
		var r: P = by_slot["o:" + s]
		var o := _open(qb, r)
		if o > bo and _predict(r, 0.6).y < 7.0:
			bo = o
			best = r
	return best


func _free_rusher(p: P) -> P:
	var qb: P = by_slot["o:QB"]
	var best: P = null
	var bd := 1e9
	for e: P in dfn:
		if e.engaged != null or e.down or not _rushing(e):
			continue
		var d := e.pos.distance_to(qb.pos)
		if d < bd and d < 9.0:
			bd = d
			best = e
	return best


func _rushing(e: P) -> bool:
	var k := String(e.assign.get("kind", ""))
	return k == "rush" or k == "blitz" or e.intent in ["rush", "bull_rush", "speed_rush", "blitz", "contain"]


func _zone_threat(p: P) -> P:
	if String(p.assign.get("kind", "")) != "zone":
		return null
	var best: P = null
	var bs := -1e9
	var deep := DEEP_ZONES.has(String(p.assign["zone"]))
	for r: P in off:
		if not (r.group in ["WR", "TE", "RB"]) or r.assign.get("kind", "") != "route":
			continue
		var fut := _predict(r, 0.5)
		var d := fut.distance_to(p.zone_anchor)
		if d > p.zone_r * float(K.get("zone_reach", 1.35)) * (1.0 + 0.6 * (1.0 - p.d("discipline"))):
			continue
		var s := -d + (fut.y * 0.6 if deep else 0.0)
		if not deep and String(p.assign["zone"]).begins_with("curl"):
			# curl-to-flat: whoever comes out to the flat is his first - the deep curl can wait
			s -= maxf(fut.y, 0.0) * 0.6
		if s > bs:
			bs = s
			best = r
	return best


func _deepest_receiver_y() -> float:
	var y := -99.0
	for r: P in off:
		if r.group in ["WR", "TE", "RB"]:
			y = maxf(y, r.pos.y)
	return y


## ---- doing it --------------------------------------------------------------------------------

func _throw(qb: P, r: P) -> bool:
	if r == null or r == qb:
		return false
	# a sharp passer sees the window close as he winds up and pulls it down (twice a play at
	# most, and not with a rusher on him); a dull one lets it go
	if qb.slot == "QB" and qb.side == 0 and int(qb.mem.get("_pulled", 0)) < 2 and _rusher_d(qb) > 2.0:
		var qiq := clampf(float(qb.body.get("iq", 1.0)), 0.6, 1.4)
		if _open(qb, r) < float(K.get("pull_margin", -0.3)) and rng.randf() < clampf((qiq - 0.75) * float(K.get("pull", 1.6)), 0.0, 0.85):
			qb.mem["_pulled"] = int(qb.mem.get("_pulled", 0)) + 1
			qb.mem["_next_qb"] = t + 0.25
			stat.erase("path")
			return false
	# the throwing motion takes a moment: a free rusher arriving in it, or one who has walked
	# his blocker into the quarterback's lap, can get him before the ball is out
	if qb.slot == "QB" and qb.side == 0 and not handed and not scrambling and qb.pos.y < 0.0:
		var rel := float(K.get("release_r", 2.8))
		for e: P in dfn:
			if e.down:
				continue
			var de := e.pos.distance_to(qb.pos)
			var free_rush := e.engaged == null and e.pos.y < -0.3
			var caving := e.engaged != null and float(e.mem.get("_rate", 0.0)) > 0.5 and de < rel * 0.8
			if not (free_rush or caving) or de > rel:
				continue
			var ps := float(K.get("release_sack", 0.8)) * (1.0 - de / rel) * (1.0 + 0.5 * _skill(e, "rush")) * (0.6 if caving else 1.0)
			if rng.randf() < ps:
				stat["tackler"] = e.slot
				stat["sack_by"] = e.group
				stat["sack_how"] = "release"
				_fx("sack", e, qb)
				_knock_down(qb, 99.0)
				_bump("sack", e)
				_end("sack", qb.pos)
				return true
			break
	stat["throw_open"] = _open(qb, r)
	var lc := _lead(qb, r)
	# a tight window: a bullet gets there before the defender does, but it is harder to catch -
	# the passer weighs the two (a sharp one reads it right, a dull one guesses)
	var bullet := false
	var dist0 := qb.pos.distance_to(lc[0])
	if dist0 > 6.0 and dist0 < 30.0 and float(K.get("bullet", 1.0)) > 0.0:
		var bm := 1.25 + 0.15 * float(qb.body.get("arm", QB_ARM))
		var lb := _lead(qb, r, bm)
		var w0 := _window(lc[0], float(lc[1]))
		var w1 := _window(lb[0], float(lb[1]))
		var keep := _sig(w0)
		var fire := _sig(w1) * _bullet_catch(r)
		var qiq := clampf(float(qb.body.get("iq", 1.0)), 0.6, 1.4)
		if fire + rng.randfn(0.0, 0.12 * (1.45 - qiq)) > keep + 0.03:
			bullet = true
			lc = lb
	var c: Vector2 = lc[0]
	var T: float = lc[1]
	var dist := qb.pos.distance_to(c)
	stat["throw_depth"] = c.y
	# a big arm keeps the long ball on line
	var long_k := clampf(1.0 - float(K.get("arm_long", 0.3)) * _skill(qb, "arm"), 0.6, 1.4)
	var sigma := (0.25 + 0.012 * dist + 0.0009 * dist * dist * long_k) * (1.3 - float(qb.body.get("acc", QB_ACC))) * float(K["throw_err"])
	if _rusher_d(qb) < 2.0:
		sigma *= float(K.get("hurry_err", 2.3))   # hit as he throws: it sails
	elif _pushed_back(qb) >= 1:
		sigma *= 1.5                               # the pocket caved in on him: no room to step into it
	if scrambling or qb.vel.length() > 3.0:
		sigma *= float(K.get("run_throw_err", 1.5)) - 0.25 * clampf(_mobility(qb), -1.0, 1.0)
	var err := Vector2(rng.randfn(0.0, sigma), rng.randfn(0.0, sigma))
	var to := c + err
	ball_state = "air"
	thrown = true
	air = {"from": qb.pos, "to": to, "t0": t, "T": T, "lob": dist > 28.0 and not bullet, "dist": dist, "d0": r.pos.distance_to(to), "spd0": r.spd(), "bullet": bullet}
	if bullet:
		stat["bullet"] = true
	air_target = r
	stat["target"] = r.slot
	stat["air_y"] = to.y
	stat["air_dist"] = dist
	_fx("throw", qb, r, to)
	_bump("att", qb)
	_say("%s %s to %s" % [qb.slot, "fires a bullet" if bullet else "throws", r.slot])
	carrier = null
	return true


## How much room a receiver has where the ball would meet him: yards between the nearest
## defender and the spot, less what that defender can cover before the ball gets there.
func _window(c: Vector2, T: float) -> float:
	var w := 99.0
	for e: P in dfn:
		if e.down:
			continue
		w = minf(w, e.pos.distance_to(c) - e.spd() * T * 0.9 - REACH)
	return w


func _sig(x: float) -> float:
	return 1.0 / (1.0 + exp(-x * 1.4))


## A bullet comes in hot: good hands hold it, poor hands drop it more.
func _bullet_catch(r: P) -> float:
	return clampf((0.66 + 0.3 * float(r.body.get("hands", 0.7))) * (1.0 + 0.1 * _skill(r, "hands")), 0.6, 0.98)


## A defender's play on the ball: a corner's ball skills, a safety's or linebacker's coverage.
func _ball_play(e: P) -> float:
	if e.group == "CB":
		return _skill(e, "ball_skills")
	if e.group in ["S", "LB"]:
		return 0.7 * _skill(e, "coverage")
	return 0.0


## How well a defender stays with his man and reads the throw: his coverage rating.
func _cover_skill(e: P) -> float:
	return _skill(e, "coverage") if e.group in ["CB", "S", "LB"] else -0.5


var miss_info := {}
var away_pressure := -1.0     # how near the nearest rusher was when he threw it away (-1: he didn't)


func _throw_away(qb: P) -> void:
	away_pressure = _rusher_d(qb)
	var sx := SIDELINE + 4.0 if qb.pos.x >= 0 else -SIDELINE - 4.0
	var to := Vector2(sx, qb.pos.y + 6.0)
	ball_state = "air"
	thrown = true
	air = {"from": qb.pos, "to": to, "t0": t, "T": qb.pos.distance_to(to) / 18.0, "lob": false, "dist": 20.0, "away": true}
	air_target = null
	_bump("att", qb)
	_say("thrown away")
	carrier = null


func _bump(k: String, p: P, v := 1.0) -> void:
	var key := "%s:%s" % [k, p.slot if p != null else "-"]
	stat[key] = float(stat.get(key, 0.0)) + v


func _say(text: String) -> void:
	events.append({"t": t, "text": text})


## ---- what each player wants ----------------------------------------------------------------

func _drive(p: P) -> void:
	if p.down:
		if t >= p.down_until:
			p.down = false
		else:
			p.mem["_want"] = Vector2.ZERO
			return
	if p.engaged != null:
		if ball_state == "air" and p == air_target:
			_unlock(p)       # the ball is coming to him: he breaks off whatever he was tangled in
		else:
			return
	var want := Vector2.ZERO
	var frac := 1.0
	if ball_state == "fg" or (ball_state == "air" and air.get("fg", false)):
		_drive_fg(p)
		return
	if ball_state == "punt":
		_drive_punt(p)
		return
	if ball_state == "air" and air.has("punt_land"):
		var land2: Vector2 = air["to"]
		if p.side == 1:
			_toward(p, land2 + Vector2(0, 1.0), 1.0)
		else:
			_toward(p, Vector2(clampf(land2.x, -SIDELINE + 2.0, SIDELINE - 2.0), land2.y - 6.0), 0.6)
		return
	# the kicker (or punter) on a kick: the last man back - he trails the coverage as a safety,
	# fifteen yards behind it, and only comes up when the returner breaks toward him
	if air.get("kick", false) and p.side == 1 and p.slot == "FS" and not air.has("fg") and not p.down and p.engaged == null:
		var thr: Vector2 = carrier.pos if carrier != null else (air_target.pos if air_target != null else ball_pos)
		if carrier == null or p.pos.distance_to(thr) > 9.0:
			_toward(p, Vector2(thr.x * 0.6, thr.y + 15.0), 0.75 if carrier == null else 0.9)
			return
	if ball_state == "dead":
		p.mem["_want"] = Vector2.ZERO
		return
	if ball_state == "bounce":
		_drive_bounce(p)
		return
	if ball_state == "tip":
		# a loose ball in the air: the men around it go for it, the rest ease up
		if p.pos.distance_to(ball_pos) < 7.0:
			_toward(p, ball_pos + ball_vel * 0.3, 1.0, 0.0)
		else:
			_set_want(p, p.vel * 0.8)
		return
	if ball_state == "loose":
		want = (ball_pos - p.pos)
		p.mem["_want"] = want.normalized() * p.spd()
		return
	if carrier == p:
		_drive_carrier(p)
		return
	if ball_state == "air":
		if p == air_target and not p.blockers.is_empty():
			for e: P in p.blockers.duplicate():
				_unlock(e)   # a jam lets go when the ball is in the air to him
		_drive_air(p)
		return
	var live_pass := carrier != null and carrier.slot == "QB" and carrier.side == 0 and not thrown and not handed and not qb_runner
	if p.side == 0:
		if carrier == null or carrier.side == 1:
			_pursue(p)           # turnover: chase
		elif p.slot == "QB" and handed:
			_drive_handoff_qb(p)
		elif live_pass:
			_drive_offense_pre(p)
		else:
			_drive_blocker_for_carrier(p)
	else:
		if carrier != null and carrier.side == 1:
			_drive_blocker_for_carrier(p)
		elif live_pass and not _run_read(p):
			_drive_defense_pre(p)
		else:
			_drive_defense_run(p)


func _set_want(p: P, v: Vector2) -> void:
	p.mem["_want"] = v


func _toward(p: P, target: Vector2, frac := 1.0, arrive := 0.6) -> void:
	var d := target - p.pos
	var L := d.length()
	if L < 0.05:
		_set_want(p, Vector2.ZERO)
		return
	var sp := p.spd() * frac
	if L < arrive:
		sp *= L / arrive
	var dir := d / L
	if L > 2.0:
		dir = _avoid(p, dir)
	_set_want(p, dir * sp)


## Step round the bodies in the way (a pile of linemen, a teammate) instead of walking into them.
func _avoid(p: P, dir: Vector2) -> Vector2:
	var push := Vector2.ZERO
	for q: P in players:
		if q == p or q == carrier or q == p.block_target or q.down:
			continue
		var rel := q.pos - p.pos
		var ahead := rel.dot(dir)
		if ahead <= 0.0 or ahead > 2.2:
			continue
		var lat := rel - dir * ahead
		var off := lat.length()
		if off > 1.0:
			continue
		var side := -lat.normalized() if off > 0.01 else Vector2(-dir.y, dir.x)
		var w := (1.0 - off) * (1.0 - ahead / 2.2) * (1.6 if q.engaged != null else 0.9)
		push += side * w
	if push == Vector2.ZERO:
		return dir
	return (dir + push * 1.4).normalized()


## Offense before the ball is out (pass) or before the handoff (run).
func _drive_offense_pre(p: P) -> void:
	var k := String(p.assign.get("kind", ""))
	var qb: P = by_slot["o:QB"]
	match p.intent:
		"hold":
			_set_want(p, Vector2.ZERO)
			return
		"go_deep":
			_toward(p, Vector2(p.pos.x, p.pos.y + 20.0))
			return
		"settle":
			_settle(p)
			return
		"break_off":
			# come back toward the QB's side of the field, staying in front of him
			var aim := Vector2(lerpf(p.pos.x, qb.pos.x, 0.35), maxf(qb.pos.y + 6.0, p.pos.y - 3.0))
			_toward(p, aim, 0.9)
			return
		"block", "pass_block", "drive_block", "cut_block", "double_team", "pick_up_blitz":
			if p.slot != "QB":
				_drive_block(p)
				return
		"block_downfield":
			_drive_blocker_for_carrier(p)
			return
	if p.slot == "QB":
		_drive_qb(p)
		return
	if p == carrier:
		return
	match k:
		"route":
			if not p.released:
				if t > 1.1 or p.mem.get("_chipped", false):
					p.released = true
				else:
					_drive_block(p)
					return
			_run_route(p)
			if scrambling and p.route_done and p.d("discipline") < 0.8:
				var aim := Vector2(lerpf(p.pos.x, qb.pos.x, 0.25), maxf(qb.pos.y + 7.0, 3.0))
				_toward(p, aim, 0.8)
		"block", "lead", "pull":
			_drive_block(p)
		"carry":
			_drive_carry_path(p)
		"handoff":
			_set_want(p, Vector2.ZERO)
		_:
			_drive_block(p)


func _run_route(p: P) -> void:
	if t < float(p.mem.get("_jam_until", 0.0)):
		_set_want(p, Vector2(0, 1.5))
		return
	if p.wp >= p.route.size():
		p.route_done = true
		if p.route_stop:
			_settle(p)
		elif p.route.size() >= 2:
			var dir := (p.route[p.route.size() - 1] - p.route[p.route.size() - 2] as Vector2).normalized()
			_set_want(p, dir * p.spd())
			if absf(p.pos.x) > SIDELINE - ROUTE_EDGE - 1.0:
				_set_want(p, Vector2(0, p.spd()))
		else:
			_settle(p)
		return
	var w: Vector2 = p.route[p.wp]
	if p.pos.distance_to(w) < 0.7:
		p.wp += 1
		if p.wp >= p.route.size():
			p.route_done = true
		elif p.vel.length() > 2.0:
			# a real cut: the man on him has to read it - a sharp route runner wins a step here
			var nd := (p.route[p.wp] as Vector2 - p.pos).normalized()
			if nd.dot(p.vel.normalized()) < 0.8:
				p.mem["_break_t"] = t
		return
	_toward(p, w, 1.0, 0.0 if p.wp < p.route.size() - 1 or not p.route_stop else 2.5)


## Find the soft spot: drift away from the nearest defender, across, not up.
func _settle(p: P) -> void:
	var e := _nearest_enemy(p, true)
	if e == null or p.pos.distance_to(e.pos) > 6.0:
		_set_want(p, Vector2.ZERO)
		return
	var away := (p.pos - e.pos)
	away.y *= 0.3
	_set_want(p, away.normalized() * p.spd() * 0.45)


func _drive_qb(p: P) -> void:
	var a := p.assign
	var k := String(a.get("kind", ""))
	if k == "handoff" or (k == "pass" and false):
		_drive_handoff_qb(p)
		return
	if k == "carry":
		# QB keeper / sneak: he is the runner from the snap
		qb_runner = true
		return
	# pass: the drop
	var gun := off_play.formation != "under center"
	var drop := float(a.get("drop", 5))
	var depth := -(1.3 + drop * 0.9) if not gun else -(5.0 + drop * 0.45)
	if not p.mem.has("_drop_target"):
		p.mem["_drop_target"] = Vector2(p.pos.x, depth)
	var fake := bool(a.get("fake", false))
	if fake and t < 1.05:
		var rb: P = by_slot["o:RB"]
		_toward(p, rb.pos + Vector2(0, 0.6), 0.8)
		p.mem["_faked"] = true
		return
	var dt: Vector2 = p.mem["_drop_target"]
	if p.intent == "scramble" or scrambling:
		_drive_scramble(p)
		return
	if p.intent == "step_up":
		_toward(p, Vector2(p.pos.x, dt.y + 1.5), 0.5)
		return
	if not p.mem.get("_drop_done", false):
		_toward(p, dt, 0.9, 0.2)
		if p.pos.distance_to(dt) < 0.35 or t > 0.3 + 0.5 + drop * 0.2:
			p.mem["_drop_done"] = true
			read_t = t
		return
	if _try_escape(p):
		_drive_scramble(p)
		return
	# in the pocket: slide away from the nearest free rusher
	var e := _nearest_enemy(p, true)
	if e != null and p.pos.distance_to(e.pos) < 3.5:
		var away := (p.pos - e.pos).normalized()
		away.y = clampf(away.y, -0.3, 0.6)
		_set_want(p, away * p.spd() * 0.5)
	else:
		_set_want(p, Vector2.ZERO)
	_qb_default(p)


## The QB's own read when no rule decided: go through the reads, throw when one is open enough,
## hold on as long as his patience lets him, then throw it away, check down or run.
func _qb_default(p: P) -> void:
	if p.last_rule >= 0 and p.intent != "assignment":
		return
	if not (ball_state == "held" and carrier == p and not thrown):
		return
	if t < float(p.mem.get("_next_qb", 0.0)):
		return
	p.mem["_next_qb"] = t + BRAIN_EVERY
	if reads.is_empty():
		reads = ["WR1", "WR2", "WR3", "TE", "RB"]
	var need := 1.2 - 1.2 * p.d("risk") + (float(K.get("run_need", 0.8)) if scrambling else 0.0)
	# IQ: how fast he gets through his reads, how much of the field he takes in, and how
	# often he picks the best of what is open rather than the first thing that is
	var qiq := clampf(float(p.body.get("iq", 1.0)), 0.6, 1.4)
	var per_read := (0.45 + 0.35 * float(p.dial.get("patience", 0.5))) / pow(qiq, float(K.get("read_iq", 1.0)))
	if t - read_t > per_read:
		read_t = t
		read_idx = mini(read_idx + 1, reads.size() - 1)
	var cur: P = by_slot["o:" + reads[read_idx]]
	var since := t - 0.3
	var pressure := _rusher_d_seen(p)
	# he reads the rush a beat late (how late depends on his IQ): a rusher who has just beaten
	# his man is on him before he reacts, so a beaten block costs sacks, not just a hurried throw
	# vision lets him see an open man who isn't his current read
	var smart := clampf((qiq - 0.7) * float(K.get("qb_smart", 1.4)), 0.05, 0.8)
	if _open(p, cur) + _misread(p) - _care(p, cur) > need:
		if _smart_wait(p, cur):
			return
		if rng.randf() < smart:
			# a look at the whole field first: someone clearly better?
			var bb := _best_read(p, need, -99.0, 99.0, true)
			if bb["r"] != null and bb["r"] != cur and float(bb["s"]) > _throw_value(_predict(cur, 0.8).y, _open(p, cur)) + 1.5:
				stat["path"] = "qb1"
				_throw(p, bb["r"])
				return
		stat["path"] = "qb2"
		_throw(p, cur)
		return
	# nobody open yet, and a hole in front of him: he can take the yards himself. Any quarterback
	# can (a quick one more readily); a smart one sees the hole sooner
	if not scrambling and pass_play and t > 1.0 and float(K.get("qb_run", 0.0)) > 0.0:
		# a real hole: wide open, and nobody free bearing down on him
		var free := _nearest_enemy(p, true)
		var hole := _hole_ahead(p, 9.0, float(K.get("pocket_hole", 2.0))) if (free == null or free.pos.distance_to(p.pos) > 4.0) else Vector2.INF
		if hole != Vector2.INF:
			var take := (0.15 + 0.2 * maxf(_mobility(p), 0.0) + 0.25 * (qiq - 0.8)) * float(K.get("qb_run", 1.0))
			if rng.randf() < clampf(take, 0.03, 0.6):
				qb_runner = true          # he is a runner now: he runs like one
				p.intent = "daylight"
				_set_want(p, (hole - p.pos).normalized() * p.spd())
				_say("QB sees the hole and takes off")
				stat["scramble"] = true
				return
	var look := clampf(0.25 * float(p.dial.get("vision", 0.5)) + float(K.get("qb_look", 0.6)) * (qiq - 0.8), 0.05, 0.6)
	if rng.randf() < look:
		# he takes in the field beyond his current read: a man open anywhere gets it
		var bv := _best_read(p, need + 0.3 - 0.3 * (qiq - 1.0), 2.0, 99.0, true)
		if bv["r"] != null:
			stat["path"] = "qb3"
			_throw(p, bv["r"])
			return
	var limit := 2.6 + 1.6 * p.d("patience")
	# a blitzer coming free: get it out to the hot read before he arrives
	if pressure < float(K.get("hot_read", 3.2)) and pressure >= 1.6 and since > 0.35:
		var hb := _best_read(p, need - 0.6 - 0.6 * p.d("risk"), -99.0, 9.0)
		if hb["r"] != null:
			stat["path"] = "qb4"
			_throw(p, hb["r"])
			return
	if pressure < 1.6 or since > limit:
		var b := _best_read(p, need - 1.2 - 0.8 * p.d("risk"))
		if b["r"] != null:
			stat["path"] = "qb5"
			_throw(p, b["r"])
			return
		var cd := _checkdown(p)
		if cd != null:
			stat["path"] = "qb6"
			_throw(p, cd)
			return
		if pressure < 1.6 and rng.randf() < 0.3 + 0.4 * (1.0 - p.d("discipline")):
			scrambling = true
			p.intent = "scramble"
			return
		if since > limit + 0.8 or pressure < 1.0:
			if p.d("discipline") > 0.35 and rng.randf() < 0.75:
				_throw_away(p)
			elif _open_field(p) or rng.randf() < 0.5:
				qb_runner = true
				p.intent = "daylight"


## A hole upfield for a scrambling quarterback: the clearest spot 3 yards past the line within
## 6 yards of him across (INF if every one has a free defender near it).
func _hole_ahead(p: P, depth := -1.0, min_gap := -1.0) -> Vector2:
	var best := Vector2.INF
	var best_gap := min_gap if min_gap > 0.0 else float(K.get("hole_gap", 2.6))
	if p.pos.y < -(depth if depth > 0.0 else float(K.get("hole_depth", 6.5))):
		return best              # too deep in the backfield to run it from here
	for dx in [-3.0, -1.5, 0.0, 1.5, 3.0]:
		var spot := Vector2(clampf(p.pos.x + dx, -SIDELINE + 2.0, SIDELINE - 2.0), 0.5)
		var gap := 99.0
		# from the pocket (min_gap given) it must still be open when he gets there: each defender's
		# distance to the spot less how far he can go while the quarterback runs to it
		var arrive := p.pos.distance_to(spot) / maxf(p.spd(), 0.1) if min_gap > 0.0 else 0.0
		for e: P in dfn:
			if e.down:
				continue
			var lag := (0.25 if e.engaged != null else 0.85) * e.spd() * arrive
			gap = minf(gap, e.pos.distance_to(spot) - lag + (1.1 if e.engaged != null and min_gap > 0.0 else 0.0))
		for o: P in off:
			if o != p and o.engaged != null:
				# a block in progress fills the gap too (from the pocket: he can slip between two
				# blocks if there is a yard of room)
				gap = minf(gap, o.pos.distance_to(spot) + (0.4 if min_gap <= 0.0 else 1.1))
		# and nobody free standing on the way there
		var path_ok := true
		for e2: P in dfn:
			if e2.down or e2.engaged != null:
				continue
			var seg := spot - p.pos
			var u := clampf((e2.pos - p.pos).dot(seg) / maxf(seg.length_squared(), 0.01), 0.0, 1.0)
			if e2.pos.distance_to(p.pos + seg * u) < 1.3:
				path_ok = false
		if path_ok and gap > best_gap:
			best_gap = gap
			best = spot
	return best


## A lane upfield for a scrambling quarterback: nobody free in front of him within 5 yards.
func _lane_ahead(p: P) -> bool:
	for e: P in dfn:
		if e.down or e.engaged != null:
			continue
		var rel := e.pos - p.pos
		if rel.y > -0.5 and rel.length() < 4.5 and absf(rel.x) < rel.y + 1.0:
			return false
	return true


## How well a quarterback moves: his speed and strength against a normal quarterback's
## (about -1 slow .. 0 normal .. +1 quick and strong); 0 for a body with no robot.
func _mobility(p: P) -> float:
	if p.robot.is_empty():
		return 0.0
	var sp := (Robot.eff(p.robot, "speed") - Robot.mean_for("QB", "speed")) / 30.0
	var st := (Robot.eff(p.robot, "strength") - Robot.mean_for("QB", "strength")) / 30.0
	return clampf(sp * 0.7 + st * 0.3, -1.0, 1.5)


## A free rusher closing on him: a mobile quarterback may break out of the pocket. `forced`:
## he was about to throw it away. true if he is now scrambling.
func _try_escape(p: P, forced := false) -> bool:
	if scrambling or thrown or handed or p.slot != "QB" or t < float(p.mem.get("_next_escape", 0.0)):
		return false
	var e := _nearest_enemy(p, true)
	if e == null or p.pos.distance_to(e.pos) > float(K.get("escape_r", 3.5)):
		return false
	p.mem["_next_escape"] = t + 0.3
	var mob := _mobility(p)
	var chance := clampf(float(K.get("escape_base", 0.12)) + float(K.get("escape_mob", 0.8)) * mob, 0.02, 0.85)
	if forced:
		chance *= 0.7
	if rng.randf() >= chance:
		return false
	# the move itself: his feet against the rusher's - beat him and he grasps at air
	var beat := clampf(0.45 + 0.35 * mob - 0.3 * (float(e.body.get("agility", 0.5)) - 0.5) - 0.15 * _skill(e, "rush"), 0.1, 0.9)
	if rng.randf() >= beat:
		return false
	e.stumble_until = t + float(K.get("escape_stumble", 0.5))
	p.juke_until = t + 0.6
	scrambling = true
	p.intent = "scramble"
	p.mem["_scr_t"] = t
	p.mem.erase("_scr_dir")
	p.mem.erase("_scr_side")
	_say("QB escapes the pocket")
	_fx("juke", p, e)
	return true


## On the move: away from the rushers. He throws on the run if someone comes open (less
## accurately), takes off upfield if there's room and he can run, or, once clear, resets his
## feet and throws from the new spot.
func _drive_scramble(p: P) -> void:
	var push := Vector2.ZERO
	var near := 99.0
	for e: P in dfn:
		if e.down or e.engaged != null:
			continue
		var d := p.pos.distance_to(e.pos)
		if d < 8.0:
			push += (p.pos - e.pos) / maxf(d * d, 0.5)
			near = minf(near, d)
	# someone closing on him: another move, or get rid of it rather than take the sack
	if near < float(K.get("scr_bail", 1.9)) and t - float(p.mem.get("_scr_t", t)) > 0.25 and t >= float(p.mem.get("_next_move", 0.0)):
		p.mem["_next_move"] = t + 0.35
		var e2 := _nearest_enemy(p, true)
		var mob2 := _mobility(p)
		if e2 != null and rng.randf() < clampf(0.35 + 0.35 * mob2 - 0.3 * (float(e2.body.get("agility", 0.5)) - 0.5), 0.1, 0.8):
			e2.stumble_until = t + float(K.get("escape_stumble", 0.5))
			p.juke_until = t + 0.5
			_fx("juke", p, e2)
		elif p.pos.y < 0.0 and rng.randf() < 0.35 + 0.5 * p.d("discipline"):
			_say("QB throws it away on the run")
			_throw_away(p)
			return
	# out of the pocket: break for the edge on the side away from the pressure, past the tackles
	if not p.mem.has("_scr_side"):
		var lw := 0.0
		for e3: P in dfn:
			if not e3.down and e3.engaged == null and e3.pos.distance_to(p.pos) < 8.0:
				lw += (1.0 if e3.pos.x < p.pos.x else -1.0) / maxf(e3.pos.distance_to(p.pos), 0.5)
		p.mem["_scr_side"] = 1.0 if lw >= 0.0 else -1.0
	var side := float(p.mem["_scr_side"])
	var edge := 0.0
	for o2: P in off:
		if o2.group == "OL":
			edge = maxf(edge, (o2.pos.x - ball_x) * side)
	var outside := (p.pos.x - ball_x) * side > edge + 1.5
	var dir := (Vector2(side, 0.15) if not outside else Vector2(side * 0.55, 0.45)).normalized()
	if push.length() > 0.01:
		dir = (dir * 0.65 + push.normalized() * 0.35).normalized()
	dir.y = clampf(dir.y, -0.35, 0.6)     # out and around, not back into his own end zone
	if absf(p.pos.x) > SIDELINE - 3.0:
		dir = Vector2(0, 1)
	p.mem["_scr_dir"] = side
	var mob := _mobility(p)
	# room to run and the legs for it: take off
	# a hole upfield and the legs for it: take off through it
	var hole := _hole_ahead(p)
	if hole == Vector2.INF and outside and _lane_ahead(p):
		hole = p.pos + Vector2(side * 0.5, 5.0)      # outside the pocket with room: up the edge
	if mob > -0.4 and hole != Vector2.INF and rng.randf() < (0.15 + 0.25 * maxf(mob, 0.0)) * DT * 10.0:
		qb_runner = true
		p.intent = "daylight"
		_set_want(p, (hole - p.pos).normalized() * p.spd())
		_say("QB takes off through the hole")
		return
	_set_want(p, dir.normalized() * p.spd())
	# clear of them: set the feet and throw from here
	if near > float(K.get("reset_r", 3.0)) and t - float(p.mem.get("_scr_t", t)) > float(K.get("reset_t", 0.7)):
		scrambling = false
		p.intent = "assignment"
		p.mem["_drop_target"] = p.pos
		p.mem["_drop_done"] = true
		p.mem["_reset_t"] = t
		read_t = t
		_say("QB resets")
		return
	# getting away first; then, on the run, only to a man clearly open
	if t - float(p.mem.get("_scr_t", t)) > float(K.get("scr_settle", 0.6)):
		_qb_default(p)
	if p.pos.y > 0.3:
		qb_runner = true


func _drive_handoff_qb(p: P) -> void:
	var rb: P = by_slot["o:" + (carry_slot if carry_slot != "" else "RB")]
	if handed:
		# carry out the fake: bootleg away from the run
		var away := -signf(rb.pos.x - p.pos.x)
		_toward(p, p.pos + Vector2(away * 3.0, -1.5), 0.5)
		return
	var draw := String(rb.assign.get("gap", "")) == "draw"
	if draw and t < 1.0:
		_toward(p, Vector2(p.pos.x, -6.5), 0.8)
		return
	# meet the back on his path; the exchange happens at the mesh, a beat after the snap
	_toward(p, rb.pos + rb.vel * 0.15, 0.85, 0.3)
	var mesh_t := 0.3 + (1.0 if draw else (0.55 if off_play.formation == "under center" else 0.45))
	if t >= mesh_t and p.pos.distance_to(rb.pos) < 3.5:
		_handoff(p, rb)


func _handoff(qb: P, rb: P) -> void:
	handed = true
	handoff_t = t
	carrier = rb
	ball_state = "held"
	_bump("rush_att", rb)
	_fx("handoff", qb, rb)
	_say("handoff to %s" % rb.slot)


## The carrier, before he has the ball, heads for the mesh and then the hole.
func _drive_carry_path(p: P) -> void:
	var gap := String(p.assign.get("gap", "middle"))
	var gx: float = ball_x + gap_x_of(p.assign) * flip
	if gap == "draw" and t < 0.9:
		_set_want(p, Vector2.ZERO)
		return
	if gap_wide(p.assign):
		_toward(p, Vector2(gx, -2.5), 1.0, 0.0)
	else:
		_toward(p, Vector2(gx, -1.2), 0.9, 0.0)


func _drive_carrier(p: P) -> void:
	# a QB with the ball behind the line before he decides to run is driven by _drive_qb
	if p.slot == "QB" and p.side == 0 and not handed and not thrown and not qb_runner:
		_drive_qb(p)
		return
	if p.intent == "go_down":
		_set_want(p, Vector2.ZERO)
		_end("down", p.pos)
		return
	var dir := _attack_dir(p)
	var since_handoff := t - handoff_t
	# patience: follow the called hole for a beat before freelancing
	var keeper := carry_slot == "QB" and p.slot == "QB" and not handed
	if keeper:
		since_handoff = t - 0.3
	# (his brain's running rules wait until he has pressed the hole he was called to)
	if (handed or keeper) and p == by_slot.get("o:" + carry_slot) and since_handoff < 0.25 + 0.6 * p.d("patience") and p.intent in ["assignment", "follow_blocker", "daylight", "cut_upfield"] and p.side == 0 and p.pos.y < 0.5:
		var gap := String(p.assign.get("gap", "middle"))
		var gx: float = ball_x + gap_x_of(p.assign) * flip
		var aim := Vector2(gx, p.pos.y + 3.0)
		if gap_wide(p.assign):
			# get to the edge at the line, then turn it up
			aim = Vector2(gx, 1.0) if absf(p.pos.x - gx) > 1.5 else Vector2(gx, p.pos.y + 4.0)
		_toward(p, aim, 1.0, 0.0)
		return
	var sp := p.spd() * float(K["carry_speed"])
	if t >= p.steer_t:
		p.steer_t = t + 0.15
		var nh := _steer(p)
		# a hard cut costs speed: less for an agile runner
		var turn := acos(clampf(nh.dot(p.heading), -1.0, 1.0))
		if turn > 0.35 and p.vel.length() > 3.0:
			p.slow_until = maxf(p.slow_until, t + turn * 0.25 * (1.2 - float(p.body["agility"])))
		p.heading = nh
	if p.manner.get("protect", false):
		sp *= 0.93
	if _lead_spot(p) != Vector2.INF and p.pos.distance_to(_lead_spot(p)) < 1.5:
		sp *= float(K.get("lead_pace", 1.0))
	if t < p.slow_until:
		sp *= 0.7
	_set_want(p, p.heading * sp)


## The run: score headings by ground gained against how soon a defender gets there.
func _steer(p: P) -> Vector2:
	var dir := _attack_dir(p)
	var vision := p.d("vision")
	var best := Vector2(0, dir)
	var bs := -1e9
	var angs := [-90, -70, -52, -36, -22, -10, 0, 10, 22, 36, 52, 70, 90]
	if p.intent == "reverse_field":
		angs += [-130, 130]
	var wide_side := -1.0 if p.pos.x > 0 else 1.0
	var sight := (7.0 + 9.0 * vision) * float(K["sight"])
	var seen: Array = []
	var crowd := 0
	for e: P in _enemies(p):
		if e.down:
			continue
		var rel := e.pos - p.pos
		var dd := rel.length()
		# he sees what is ahead of him and close by; a man coming from behind is a surprise
		if dd < 2.5 or (dd < sight and rel.normalized().dot(p.heading) > 0.25):
			seen.append(e)
		if dd < 5.0 and e.engaged == null:
			crowd += 1
	# a kick returner boxed in takes what's there: a smart one stops dancing and gets north for
	# what yards he can (a dull one keeps looking for the big one)
	var take_it := 0.0
	if air.get("kick", false) and p == carrier and p.side == 0 and crowd >= 2:
		take_it = clampf(float(p.body.get("iq", 1.0)) - 0.4, 0.0, 1.0) * float(K.get("ret_north", 2.5))
	# a runner heading for the sideline who sees a defender will beat him to the edge turns it
	# up for what he can get instead of running out of room going sideways (the brighter he is,
	# the sooner he sees it)
	var turn_up := 0.0
	var lat := signf(p.heading.x)
	if not air.get("kick", false) and p == carrier and p.side == 0 and absf(p.heading.x) > 0.55 \
			and float(K.get("run_north", 2.0)) > 0.0 and _edge_lost(p, lat, dir):
		turn_up = clampf(float(p.body.get("iq", 1.0)) - 0.4, 0.0, 1.0) * float(K.get("run_north", 2.0))
	for ad in angs:
		var a := deg_to_rad(float(ad))
		var h := Vector2(sin(a), cos(a) * dir)
		var prog := h.y * dir
		var risk := 0.0
		var shield: bool = air.get("kick", false) and p.side == 0 and float(K.get("ret_shield", 0.0)) > 0.0
		for e: P in _enemies(p):
			if e.down:
				continue
			var w := 0.2 if e.engaged != null else 1.0
			for tau in [0.35, 0.7, 1.1, 1.6]:
				var cp: Vector2 = p.pos + h * p.spd() * tau
				var reach: float = e.spd() * tau * 0.9 + TACKLE_R
				var m: float = cp.distance_to(e.pos) - reach
				var we := w
				# a kick returner reads his blocks: a tackler with one of his men in the way (on the
				# line from where he'd be to the tackler) is much less of a threat that way
				if shield and e.engaged == null and _screened(cp, e):
					we *= float(K.get("ret_shield_w", 0.35))
				risk += we * exp(-maxf(m, -2.0) * 0.9) * (1.6 - tau * 0.6) * 0.25
		var end: Vector2 = p.pos + h * p.spd() * 1.2
		var oob := absf(end.x) > SIDELINE - 0.5
		var s := prog * (2.2 + 0.6 * (1.0 - vision)) - risk * (0.25 + 0.45 * vision) * float(K["evade"])
		if take_it > 0.0:
			s += prog * take_it - maxf(-prog, 0.0) * take_it * 2.0
		if turn_up > 0.0:
			s += prog * turn_up - maxf(h.x * lat, 0.0) * turn_up * 0.8 - maxf(-prog, 0.0) * turn_up * 2.0
		match p.intent:
			"cut_upfield":
				s += prog * 2.0
			"bounce":
				s += h.x * wide_side * 1.5
			"follow_blocker":
				var b := _blocker_ahead(p)
				if b != null:
					s -= (p.pos + h * 2.0).distance_to(b.pos + Vector2(0, -dir * 0.8)) * 0.6
			"out_of_bounds":
				s += h.x * signf(p.pos.x if p.pos.x != 0 else 1.0) * 3.0
				oob = false
			"pylon":
				var py := Vector2(signf(p.pos.x) * SIDELINE, to_goal if dir > 0 else -own_goal)
				s -= (p.pos + h * 3.0).distance_to(py) * 0.5
			"daylight":
				s -= risk * 0.3
		# a kick returner follows his lead blockers while they are in front of him and free
		var lead := _lead_spot(p)
		if lead != Vector2.INF:
			s -= (p.pos + h * 2.0).distance_to(lead) * float(K.get("lead_follow", 0.5))
		if oob:
			s -= 6.0
		s -= maxf(absf(end.x) - 21.0, 0.0) * 0.35
		# a called run goes where it was called: until he is through the line, the hole his
		# blockers are opening pulls him (a disciplined back trusts it longer; a free-lancer less)
		if p == carrier and p.side == 0 and handed and (p.pos.y - 0.0) * dir < 1.5 and String(p.assign.get("gap", "")) != "" \
				and float(K.get("hole_follow", 0.0)) > 0.0:
			var hx: float = ball_x + gap_x_of(p.assign) * flip
			var hp := Vector2(hx, 1.5 * dir)
			s -= (p.pos + h * 2.0).distance_to(hp) * float(K.get("hole_follow", 0.0)) * (0.5 + p.d("discipline"))
		# behind the line on an inside run, going sideways is going nowhere
		if p.side == 0 and p.pos.y < 1.0 and not gap_wide(p.assign):
			s -= absf(h.x) * 1.2
		# keep going the way he is going unless something is clearly better: a runner who
		# re-decides every tenth of a second dithers, cuts, slows and is caught behind the line
		s += h.dot(p.heading) * float(K.get("commit", 0.6)) * (1.0 - 0.5 * float(p.body["agility"]))
		if s > bs:
			bs = s
			best = h
	return best


## Will a free defender get to the edge first? The corner is where the runner would turn up,
## a few yards on the way he is going; a defender level with or outside him, ahead of him or
## near the line, who can get there sooner, has the edge.
func _edge_lost(p: P, lat: float, dir: float) -> bool:
	var corner := p.pos + Vector2(lat * 5.0, dir * 1.0)
	var mine := p.pos.distance_to(corner) / maxf(p.spd(), 0.1)
	for e: P in _enemies(p):
		if e.down or e.engaged != null:
			continue
		if (e.pos.x - p.pos.x) * lat < -1.0:
			continue          # inside him: chasing, not containing
		var ahead := (e.pos.y - p.pos.y) * dir
		if ahead < -1.0 or ahead > 9.0:
			continue
		if e.pos.distance_to(corner) / maxf(e.spd(), 0.1) <= mine + 0.1:
			return true
	return false


## Where a kick returner aims to follow his lead blockers: just behind the pair of them, while
## they are free and in front of him. INF when there is no one to follow.
func _lead_spot(p: P) -> Vector2:
	if p != carrier or not air.has("escorts"):
		return Vector2.INF
	var dir := _attack_dir(p)
	var sum := Vector2.ZERO
	var n := 0
	for q: P in off:
		if q.idx in (air["escorts"] as Array) and not q.down and q.engaged == null:
			var ahead := (q.pos.y - p.pos.y) * dir
			if ahead > 0.5 and ahead < 7.0 and absf(q.pos.x - p.pos.x) < 5.0:
				sum += q.pos
				n += 1
	if n == 0:
		return Vector2.INF
	return sum / n - Vector2(0, dir * 1.2)


## Is there one of the returner's men between spot `cp` and tackler `e` - near the line between
## them and nearer the tackler - to get in his way?
func _screened(cp: Vector2, e: P) -> bool:
	var seg := e.pos - cp
	var L := seg.length()
	if L < 1.0:
		return false
	var u := seg / L
	for b: P in off:
		if b.down or b == carrier or b.engaged != null:
			continue
		var rel := b.pos - cp
		var along := rel.dot(u)
		if along < 0.6 or along > L - 0.2:
			continue
		if absf(rel.cross(u)) < 1.1:
			return true
	return false


## Blocking: the target is picked by _assign_blocks; here we close on him.
func _drive_block(p: P) -> void:
	var tgt := p.block_target
	if tgt == null:
		var qb: P = by_slot["o:QB"]
		if pass_play and not handed:
			# no one to block: sit between the QB and the line
			_toward(p, Vector2(lerpf(p.pos.x, qb.pos.x, 0.2), clampf(p.pos.y, qb.pos.y + 1.5, -0.6)), 0.6)
		else:
			_toward(p, p.pos + Vector2(0, 2.0), 0.6)
		return
	if pass_play and not handed and not thrown and p.intent != "drive_block":
		# pass set: get between the rusher and the QB
		var qb: P = by_slot["o:QB"]
		var line := (qb.pos - tgt.pos).normalized()
		_toward(p, tgt.pos + line * 0.9, 1.0, 0.3)
	else:
		_toward(p, tgt.pos + Vector2(0, -0.5), 1.0, 0.0)


func _drive_blocker_for_carrier(p: P) -> void:
	if p.group == "OL" and p.block_target != null and p.engaged != null:
		return
	var tgt := p.block_target
	if tgt != null and p.idx in (air.get("escorts", []) as Array):
		# a lead blocker gets between his man and the returner, close to the returner
		var to_t := tgt.pos - carrier.pos
		_toward(p, carrier.pos + carrier.vel * 0.2 + to_t.normalized() * clampf(to_t.length() * 0.45, 1.2, 4.0), 1.0, 0.0)
	elif tgt != null:
		_toward(p, tgt.pos - (tgt.pos - carrier.pos).normalized() * 0.6, 1.0, 0.0)
	else:
		# escort: stay ahead of the carrier (a kickoff's lead blockers one each side of his path)
		var dir := _attack_dir(carrier)
		var esc: Array = air.get("escorts", [])
		var sx := 0.0
		if p.idx in esc:
			sx = -1.5 if esc.find(p.idx) == 0 else 1.5
		_toward(p, carrier.pos + carrier.vel * 0.35 + Vector2(sx, dir * float(K.get("lead_gap", 3.5))), 1.0, 0.0)


func _pursue(p: P) -> void:
	if carrier == null:
		_set_want(p, Vector2.ZERO)
		return
	var c := carrier
	var d := p.pos.distance_to(c.pos)
	var aim := _intercept_point(p, c)
	# kick coverage: the two outside men keep contain - outside him, turning him back inside
	if air.get("kick", false) and p.side == 1 and (p.idx == int(air.get("contain_l", -1)) or p.idx == int(air.get("contain_r", -1))):
		var side := -1.0 if p.idx == int(air.get("contain_l", -1)) else 1.0
		if (p.pos.x - c.pos.x) * side < 1.5 or d > 6.0:
			aim.x = c.pos.x + side * maxf(2.5, absf(aim.x - c.pos.x))
	elif air.get("kick", false) and p.side == 1 and float(K.get("lanes", 1.0)) > 0.0:
		# kick coverage keeps its lanes: each man runs straight down his own strip of the field
		# and only squeezes in on the returner as he gets near him, so there's no outside to
		# run round
		if not p.mem.has("_lane_x"):
			p.mem["_lane_x"] = p.pos.x
		var gap_y := p.pos.y - c.pos.y
		if gap_y > 3.0:
			var squeeze := clampf(1.0 - (gap_y - 4.0) / float(K.get("lane_close", 20.0)), 0.2, 1.0)
			aim.x = lerpf(float(p.mem["_lane_x"]), aim.x, squeeze)
	var dir := _attack_dir(c)
	if (p.pos.y - c.pos.y) * dir > 1.5 and d > 4.0 and (p.intent == "stay_deep" or (p.group == "S" and p.d("discipline") > 0.6 and d > 7.0)):
		# keep leverage: match him across the field, stay between him and the goal, close in
		var lead := d / p.spd()
		aim = Vector2(c.pos.x + c.vel.x * lead, c.pos.y + dir * clampf(d * 0.35, 1.0, 5.0))
	# a deep defender coming down on a runner keeps the top: never gets beneath him (he'd turn
	# upfield over him) until he is close enough to make the tackle
	if p.group in ["S", "CB"] and (p.pos.y - c.pos.y) * dir > 1.0 and d > 2.5 and float(K.get("leverage", 1.0)) > 0.0:
		var floor_y := c.pos.y + dir * clampf(d * 0.3, 1.0, 4.0)
		if (aim.y - floor_y) * dir < 0.0:
			aim.y = floor_y
	# break down as he closes, rather than overrun the runner and let him cut back past
	_toward(p, aim, float(K.get("breakdown", 0.92)) if d < 4.5 and d > 1.6 and air.get("kick", false) else 1.0, 0.0)


## Where to run to meet the carrier: the earliest point on his line (at his current velocity)
## that I can reach no later than he does; if none, cut him off further along.
func _intercept_point(p: P, c: P) -> Vector2:
	# where he is really going: his velocity over the last half second (a runner on a straight
	# line keeps going that way at that pace), only a little bent towards the end zone
	var dirg := _attack_dir(c)
	var v := c.vel
	if c.hist.size() >= 12:
		v = (c.pos - (c.hist[c.hist.size() - 12] as Vector2)) / (11.0 * DT)
	var straight := clampf(v.normalized().dot(c.vel.normalized()) if v.length() > 0.5 and c.vel.length() > 0.5 else 0.0, 0.0, 1.0)
	v = v.lerp(c.vel, 0.4).lerp(Vector2(0, dirg) * c.spd(), 0.12 + 0.2 * (1.0 - straight))
	var close := p.pos.distance_to(c.pos)
	if close < 3.0:
		# break down and go at him: aim at where he'll be in a blink
		return c.pos + v * (0.1 + 0.06 * close)
	var sp := p.spd() * (0.92 + 0.08 * p.d("vision")) * float(K["pursuit"])
	var tt := 0.0
	while tt <= 4.0:
		var q := c.pos + v * tt
		if p.pos.distance_to(q) <= sp * tt + TACKLE_R:
			return q
		tt += 0.1
	# can't catch him on that line: run to cut him off further along it
	return c.pos + v * minf(close / maxf(sp, 1.0) + 0.5, 4.0)


## Defense before the throw.
func _drive_defense_pre(p: P) -> void:
	var qb: P = by_slot["o:QB"]
	var k := String(p.assign.get("kind", ""))
	var it := p.intent
	if it == "assignment":
		it = {"rush": "rush", "blitz": "blitz", "man": "cover_man", "zone": "drop_zone", "spy": "spy"}.get(k, "drop_zone")
		if k == "rush" and bool(p.assign.get("contain", false)):
			it = "contain"
		# play action: an aggressive linebacker in coverage bites (a blitzer is coming into the
		# backfield anyway - he used to stop at the line and stand in front of the quarterback)
		if qb.mem.get("_faked", false) and t < 1.3 and p.group in ["LB", "S"] and k not in ["blitz", "rush"] and p.mem.get("_bit", -1) == -1:
			p.mem["_bit"] = 1 if rng.randf() < p.d("aggression") * 0.8 else 0
			if p.mem["_bit"] == 1:
				p.bitten_until = t + 0.9
	if t < p.bitten_until:
		_toward(p, Vector2(p.pos.x, 0.5), 0.9)
		return
	match it:
		"rush", "bull_rush", "speed_rush", "blitz", "shed":
			var aim := qb.pos
			if it == "speed_rush" or (p.group == "DL" and p.slot.begins_with("DE")):
				# arc around the edge
				var o := signf(p.pos.x - ball_x) if absf(p.pos.x - ball_x) > 0.5 else 1.0
				if p.pos.y > qb.pos.y + 1.5 and it == "speed_rush":
					aim = qb.pos + Vector2(o * 2.0, 1.0)
			_toward(p, aim, 1.0, 0.0)
		"contain":
			var o := signf(p.pos.x - ball_x) if absf(p.pos.x - ball_x) > 0.5 else 1.0
			var aim := Vector2(qb.pos.x + o * 2.5, qb.pos.y + 0.8)
			if absf(qb.pos.x - ball_x) > 3.0 and signf(qb.pos.x - ball_x) == o:
				aim = qb.pos
			_toward(p, aim, 0.95, 0.0)
		"spy":
			_toward(p, Vector2(qb.pos.x, maxf(qb.pos.y + 6.0, 4.0)), 0.8)
			if qb_runner or (scrambling and qb.pos.y > -1.0):
				_pursue(p)
		"cover_man":
			_cover_man(p)
		"drop_zone":
			_cover_zone(p)
		"stay_deep":
			_toward(p, Vector2(p.pos.x, maxf(p.pos.y, _deepest_receiver_y() + 3.0)), 0.8)
		"jump_route":
			if p.cover != null:
				var fut := _predict(p.cover, 0.6)
				_toward(p, fut + (qb.pos - fut).normalized() * 0.8, 1.0, 0.0)
			else:
				var th := _zone_threat(p)
				if th != null:
					var fut2 := _predict(th, 0.6)
					_toward(p, fut2 + (qb.pos - fut2).normalized() * 0.8, 1.0, 0.0)
				else:
					_cover_zone(p)
		"pursue", "fill_gap":
			if carrier != null and carrier.slot != "QB":
				_pursue(p)
			else:
				_toward(p, qb.pos, 1.0, 0.0)
		_:
			if k == "zone":
				_cover_zone(p)
			elif k == "man":
				_cover_man(p)
			else:
				_toward(p, qb.pos, 1.0, 0.0)


func _cover_man(p: P) -> void:
	var m := p.cover
	if m == null:
		_cover_zone(p)
		return
	var lag := clampf((0.38 - 0.28 * float(p.body["agility"])) / float(p.body.get("iq", 1.0)), 0.05, 0.45)
	# a good cover man stays closer to his man all the way (he reads him sooner)
	lag = clampf(lag * (1.0 - float(K.get("cover_stick", 0.3)) * _cover_skill(p)), 0.03, 0.55)
	# just after his man's break: routes against coverage decide who gains the step
	if t - float(m.mem.get("_break_t", -9.0)) < 0.7:
		lag = clampf(lag + float(K.get("route_win", 0.24)) * clampf(_skill(m, "routes") - _cover_skill(p), -1.0, 1.5), 0.03, 0.65)
	var n := clampi(int(round(lag / DT)), 0, m.hist.size() - 1)
	var seen: Vector2 = m.hist[m.hist.size() - 1 - n]
	var seen_v := m.vel
	var cushion := 1.0 + 1.6 * (1.0 - p.d("aggression"))
	var inside := signf(ball_x - seen.x) * 0.6
	if m.pos.y > 12.0:
		cushion = 0.6 + 0.8 * (1.0 - p.d("aggression"))
	var aim := seen + seen_v * 0.1 + Vector2(inside, cushion)
	# off coverage: give ground, never come up to meet a man who is still coming at you
	# (only to a man still running at speed: one slowing into his break is about to stop or
	# come back, and backpedalling on carries the corner right past it)
	if m.pos.y < p.pos.y and m.vel.y > float(K.get("give_ground_v", 5.0)):
		aim.y = maxf(aim.y, p.pos.y + clampf(m.vel.y * 0.08, 0.0, 0.8) * (1.0 if p.pos.y - m.pos.y < cushion + 1.0 else 0.0))
	if m.pos.y > p.pos.y - 0.5 and m.pos.y > 4.0:
		# he's even or past me: run with him, in phase, on his inside hip - going by where he
		# was a beat ago, so a sharp cut gains the receiver a step
		var k0 := maxi(m.hist.size() - 1 - n - 3, 0)
		var lag_v: Vector2 = (seen - (m.hist[k0] as Vector2)) / maxf(float(m.hist.size() - 1 - n - k0) * DT, DT)
		# trail technique: on his hip, a half step behind - he follows the man, he doesn't
		# guess where the man is going and run there first
		aim = seen + lag_v * float(K.get("trail_lead", 0.12)) + Vector2(inside * 0.6, -0.4)
		_peek(p)
	if m.slot == "RB" and m.route.is_empty() and not handed:
		# back stays in to block: sit on him / spy
		aim = Vector2(m.pos.x, maxf(m.pos.y + 4.0, 3.0))
	_plant_if_past(p, aim)
	_toward(p, aim, 1.0, 0.3)


## A trailing corner peeks back at the quarterback now and then. A smart one peeks more and
## at the right moments (as the man breaks); while he looks he is a touch slower - and if the
## ball goes up while he's looking, he sees it at once. Back turned, he finds it late.
func _peek(p: P) -> void:
	var iq := clampf((float(p.body.get("iq", 1.0)) - 0.6) / 0.8, 0.0, 1.0)
	var until := float(p.mem.get("_peek_until", -1.0))
	if t < until:
		var qb: P = by_slot.get("o:QB")
		if qb != null:
			p.face = (qb.pos - p.pos).normalized()
		p.vel *= 0.985
		return
	var next := float(p.mem.get("_peek_next", 0.0))
	var breaking := p.cover != null and p.cover.vel.length() < 4.5     # his man is settling or cutting
	if t >= next or (breaking and iq > 0.5 and t >= next - 0.4):
		p.mem["_peek_until"] = t + 0.25 + 0.1 * iq
		p.mem["_peek_next"] = t + lerpf(1.6, 0.7, iq) + rng.randf_range(0.0, 0.3)


## A defender carrying on past where he wants to be (his man cut, or stopped) plants and
## drives back: he brakes harder than he speeds up - more so the quicker he is.
func _plant_if_past(p: P, aim: Vector2) -> void:
	if p.vel.length() > 2.0 and (aim - p.pos).dot(p.vel) < 0.3 * p.vel.length():
		p.mem["_plant_until"] = t + DT * 2.0


func _cover_zone(p: P) -> void:
	var anchor := p.zone_anchor
	var k := String(p.assign.get("kind", ""))
	if k != "zone":
		anchor = p.pos
	var th := _zone_threat(p)
	var deep := k == "zone" and DEEP_ZONES.has(String(p.assign["zone"]))
	var aim := anchor
	if th != null:
		var fut := _predict(th, 0.35)
		var w := 0.55 + 0.35 * (1.0 - p.d("discipline"))
		aim = anchor.lerp(fut, w)
		if deep:
			# a deep defender only shades across; he comes up only for a receiver already deep
			aim.x = lerpf(anchor.x, fut.x, w)
			# (a step or two over the top of him - not five yards, which gives him everything underneath)
			aim.y = maxf(anchor.y - 2.0 * (1.0 - p.d("discipline")), fut.y + 1.0 + 1.0 * p.d("discipline"))
			if p.group == "CB":
				# a deep-third corner keeps a cushion on his man rather than running to a spot:
				# he gives ground as the man comes, and sits on anything short in front of him
				var cush := float(K.get("zone_cushion", 3.5)) + 1.5 * (1.0 - p.d("aggression"))
				aim = Vector2(lerpf(anchor.x, fut.x, 0.8), clampf(fut.y + cush, 4.0, maxf(anchor.y, fut.y + 1.5)))
		else:
			# pattern match: a man in my area is mine until he leaves it - I play him almost like
			# man, underneath and inside him (between him and the quarterback), not from my spot
			var wm := float(K.get("zone_match", 0.85))
			var qp: P = by_slot.get("o:QB")
			var qpos := qp.pos if qp != null else Vector2(ball_x, -5.0)
			aim = anchor.lerp(fut, wm) + (qpos - fut).normalized() * 1.0 + Vector2(0, 0.4)
			# underneath men wall off and pass the deep man on; they don't run with him
			# (a cover-2 corner sinks with a vertical outside man until the safety gets there)
			aim.y = minf(aim.y, anchor.y + (9.0 if p.group == "CB" else 4.0))
	var frac := 0.85 if p.pos.distance_to(aim) > 4.0 else 1.0
	_plant_if_past(p, aim)
	_toward(p, aim, frac, 0.5)


## Defense once the run is read, or a scramble.
func _drive_defense_run(p: P) -> void:
	if p.intent == "spy" and carrier != null and carrier.slot == "QB":
		_pursue(p)
		return
	if p.intent == "cover_man" and p.cover != null and p.d("discipline") > 0.6 and t - handoff_t < 0.8 and handed:
		_cover_man(p)
		return
	if p.intent == "stay_deep":
		_pursue(p)
		return
	if (p.intent == "contain" or (p.intent == "assignment" and bool(p.assign.get("contain", false)))) and carrier != null:
		var o := signf(p.pos.x - ball_x) if absf(p.pos.x - ball_x) > 0.5 else 1.0
		if (carrier.pos.x - ball_x) * o < absf(p.pos.x - ball_x):
			_toward(p, Vector2(carrier.pos.x + o * 2.0, carrier.pos.y + 1.0), 1.0, 0.0)
			return
	# deep defenders hold their depth a moment (play action)
	if p.group in ["CB", "S"] and t - handoff_t < 0.5 * p.d("discipline") and handed and not bool(ctx.get("set_edge", false)):
		_set_want(p, Vector2.ZERO)
		return
	if _forcing(p):
		# the run is going wide and he is the edge: get outside him and turn him back in
		var o2 := signf(carrier.pos.x - ball_x)
		_toward(p, Vector2(carrier.pos.x + o2 * 1.6, carrier.pos.y + 1.5) + carrier.vel * 0.25, 1.0, 0.0)
		return
	_pursue(p)


## Is `p` the defender who sets the edge on a run heading wide: the outermost one on that
## side who is still ahead of the carrier and free? (On a "set the edge" call - the defense
## has seen the sweeps - the two outermost on each side play it.)
func _forcing(p: P) -> bool:
	if carrier == null or carrier.side != 0 or p.engaged != null or p.down or float(K.get("force", 0.0)) <= 0.0:
		return false
	var o := signf(carrier.pos.x - ball_x)
	var wide := absf(carrier.pos.x - ball_x) > 2.5 and carrier.vel.x * o > 2.0
	if not wide or (p.pos.x - ball_x) * o < 0.0 or p.pos.y < carrier.pos.y - 0.5:
		return false
	var outer := 0
	for q: P in dfn:
		if q != p and not q.down and q.engaged == null and (q.pos.x - ball_x) * o > (p.pos.x - ball_x) * o and q.pos.y > carrier.pos.y - 0.5:
			outer += 1
	return outer < (2 if bool(ctx.get("set_edge", false)) else 1)


## How long a defender takes to pick up a thrown ball and break on it: quicker with vision and
## IQ, quickest for one already jumping the route or playing the ball.
func _ball_react(p: P) -> float:
	if p.intent in ["play_ball", "jump_route"]:
		return 0.05            # jumping it: he's already going
	if p.cover != null and p.cover == air_target:
		# on the very man it's thrown to: looking back as it went up, he has it at once; back
		# turned, he reads it off his man's eyes and hands - quicker the smarter he is
		if float(air["t0"]) <= float(p.mem.get("_peek_until", -1.0)) or p.pos.y < p.cover.pos.y - 1.0:
			return 0.05
		var iq := clampf((float(p.body.get("iq", 1.0)) - 0.6) / 0.8, 0.0, 1.0)
		return clampf(float(K.get("trail_react", 0.32)) - 0.2 * iq - float(K.get("cover_react", 0.15)) * _cover_skill(p), 0.05, 0.45)
	return clampf(float(K.get("air_react", 0.3)) - 0.25 * p.d("vision") - float(K.get("cover_react", 0.15)) * _cover_skill(p), 0.05, 0.55)


func _drive_air(p: P) -> void:
	var to: Vector2 = air["to"]
	var left := float(air["t0"]) + float(air["T"]) - t
	if air.get("kick", false) and p.side == 0:
		# the returner waits under it; his wall drifts upfield to meet the coverage, so it is
		# well out in front of him when he catches it
		if p == air_target:
			_set_want(p, Vector2.ZERO)
		elif p.idx in (air.get("escorts", []) as Array) and p.block_target == null:
			# a lead blocker: set up just in front of the returner and wait for him
			var sx2 := -1.5 if (air["escorts"] as Array).find(p.idx) == 0 else 1.5
			_toward(p, air_target.pos + Vector2(sx2, float(K.get("lead_gap", 3.5)) + 1.0), 0.9)
		elif p.block_target != null:
			# go and meet your man, keeping between him and the returner
			var tgt := p.block_target
			var aim := tgt.pos + (air_target.pos - tgt.pos).normalized() * 1.0
			_toward(p, aim, 0.75 if left > 0.5 else 1.0, 0.0)
		else:
			_set_want(p, Vector2(0, 1) * p.spd() * 0.4)
		return
	if p == air_target:
		# get there as the ball does, not before and past it
		var dv := to - p.pos
		var need := dv / maxf(left, 0.12)
		if need.length() > p.spd():
			need = need.normalized() * p.spd()
		_set_want(p, need)
		return
	if p.side == 1 and air.get("kick", false):
		# kick coverage keeps its lanes on the way down, so the field stays covered from
		# sideline to sideline; each man closes on the ball only in the last 15 yards
		var dy := absf(p.pos.y - to.y)
		var lane_x := lerpf(p.pos.x, to.x, clampf(1.0 - (dy - 6.0) / 25.0, 0.04, 1.0) * 0.25)
		_toward(p, Vector2(lane_x, to.y + 4.0), 1.0)
		return
	if p.side == 1 and not air.get("away", false) and t - float(air["t0"]) < _ball_react(p):
		# he hasn't picked up the ball yet: still playing his man / his zone as he was
		_set_want(p, p.vel)
		return
	if p.side == 1:
		var reachable := p.pos.distance_to(to) - REACH < p.spd() * (left + 0.25)
		if p.intent == "play_ball" or p.intent == "jump_route" or reachable:
			_toward(p, to, 1.0, 0.2)
		else:
			# can't get there in time: close on the spot from just behind it, to make the tackle
			_toward(p, to + Vector2(0, 0.8), 1.0)
		return
	# offense: drift toward where it is coming down to block for the catch
	if p.group in ["WR", "TE", "RB"] and p.pos.distance_to(to) < 15.0:
		_toward(p, to, 0.6)
	elif p.group != "OL":
		_set_want(p, p.vel * 0.8)
	else:
		_set_want(p, Vector2.ZERO)


## ---- blocks ----------------------------------------------------------------------------------

## Who blocks whom, re-decided every tenth of a second.
func _assign_blocks() -> void:
	if int(t / DT) % 3 != 0:
		return
	if air.get("kick", false):
		_assign_return_blocks()
		return
	var blocking: Array = []
	var carrier_side := carrier.side if carrier != null else 0
	var live_pass := pass_play and not handed and not thrown and not qb_runner
	var ball_out := ball_state == "held" and carrier != null and not (carrier.slot == "QB" and carrier.side == 0 and not handed and not qb_runner)
	for p: P in players:
		if p == carrier or p.down:
			continue
		if p.side != carrier_side:
			if p.engaged == null:
				p.block_target = null
			continue
		var k := String(p.assign.get("kind", ""))
		var blocks := false
		if p.side == 0 and not ball_out:
			blocks = k in ["block", "lead", "pull"] or (k == "route" and not p.released) or p.intent in ["block", "pass_block", "drive_block", "cut_block", "double_team", "pick_up_blitz"]
			if not pass_play and p.group == "WR" and k != "route":
				blocks = true
		elif ball_out:
			blocks = p.group in ["OL", "TE", "WR", "RB", "QB"] if p.side == 0 else true
			if p.side == 1 and p.group == "DL":
				blocks = false
		if blocks:
			blocking.append(p)
		elif p.engaged == null:
			p.block_target = null
	if blocking.is_empty():
		return
	var targets: Array = []
	for e: P in players:
		if e.side == carrier_side or e.down:
			continue
		if live_pass:
			if _rushing(e) or e.pos.y < 2.5:
				targets.append(e)
		elif not ball_out:
			if e.pos.y < 9.0 and absf(e.pos.x - ball_x) < 12.0:
				targets.append(e)
		else:
			targets.append(e)
	var qb: P = by_slot["o:QB"]
	if not ball_out and not live_pass and carrier != null and carrier.side == 0:
		_assign_run_blocks(blocking)
		return
	var taken := {}
	# engaged pairs keep each other; a blocker who has just picked up a blitzer stays on him
	for b: P in blocking:
		if b.engaged != null:
			b.block_target = b.engaged
			taken[b.engaged.idx] = int(taken.get(b.engaged.idx, 0)) + 1
		elif b.block_target != null and t - float(b.mem.get("_picked", -9.0)) < 1.2 and not b.block_target.down:
			taken[b.block_target.idx] = int(taken.get(b.block_target.idx, 0)) + 1
	var free: Array = blocking.filter(func(b): return b.engaged == null and not (b.block_target != null and t - float(b.mem.get("_picked", -9.0)) < 1.2))
	# greedy: cheapest pair first
	var pairs: Array = []
	for b: P in free:
		for e in targets:
			var d: float = b.pos.distance_to(e.pos)
			var cost := d
			if live_pass:
				cost = d + e.pos.distance_to(qb.pos) * 0.35
				if b.group == "OL" and absf(e.pos.x - b.pos.x) > 4.5:
					cost += 6.0
			elif not ball_out:
				cost = d + absf(e.pos.x - b.pos.x) * 0.8
				if String(b.assign.get("kind", "")) == "pull":
					var side := float(b.assign.get("dir", 1)) * flip
					cost = absf(e.pos.x - (ball_x + side * 6.0)) + e.pos.y * 0.3
			else:
				cost = d + e.pos.distance_to(carrier.pos) * 0.8
				if (e.pos.y - carrier.pos.y) * _attack_dir(carrier) < -2.0:
					cost += 8.0   # already beaten: leave him
			if b.intent == "pick_up_blitz" and e.group in ["LB", "S", "CB"]:
				cost -= 3.0
			if b.block_target == e:
				cost -= 3.5   # stick with your man
			if not ball_out and not live_pass and b.group == "OL" and e.group == "DL":
				cost -= 2.0   # linemen take the down linemen first
			pairs.append([cost, b, e])
	pairs.sort_custom(func(x, y): return x[0] < y[0])
	var done := {}
	for pr in pairs:
		var b: P = pr[1]
		var e: P = pr[2]
		if done.has(b.idx):
			continue
		var cap := 2 if (b.intent == "double_team" or (live_pass and free.size() > targets.size())) else 1
		if int(taken.get(e.idx, 0)) >= cap:
			continue
		if pr[0] > 18.0:
			continue
		b.block_target = e
		done[b.idx] = true
		taken[e.idx] = int(taken.get(e.idx, 0)) + 1
	for b: P in free:
		if not done.has(b.idx):
			b.block_target = null


## A kick return: every man in the returner's wall takes one man in the coverage - the nearest
## free one, however far off he still is - and goes to meet him; pairs that are locked up stay so.
func _assign_return_blocks() -> void:
	var ret: P = air_target
	var blockers: Array = []
	for p: P in off:
		if p != ret and not p.down:
			blockers.append(p)
	var taken := {}
	for b: P in blockers:
		if b.engaged != null:
			b.block_target = b.engaged
			taken[b.engaged.idx] = true
	var escorts: Array = []
	# a kickoff return: the two blockers nearest the returner lead him - just in front, one each
	# side - and take whoever comes at him first; the rest go and find a man
	if bool(ctx.get("kickoff", false)) and ret != null and float(K.get("lead_blockers", 1.0)) > 0.0:
		if not air.has("escorts"):
			var near: Array = blockers.filter(func(b): return b.engaged == null)
			near.sort_custom(func(a, b): return a.pos.distance_to(ret.pos) < b.pos.distance_to(ret.pos))
			air["escorts"] = near.slice(0, 2).map(func(b): return b.idx)
		escorts = air["escorts"]
	var pairs: Array = []
	for b: P in blockers:
		if b.engaged != null or b.idx in escorts:
			continue
		for e: P in dfn:
			if e.down or taken.has(e.idx):
				continue
			# already past the returner: no use chasing him
			if ret != null and (e.pos.y - ret.pos.y) < -1.0:
				continue
			var cost := b.pos.distance_to(e.pos) + absf(e.pos.x - b.pos.x) * 0.6
			if b.block_target == e:
				cost -= 4.0
			pairs.append([cost, b, e])
	pairs.sort_custom(func(x, y): return x[0] < y[0])
	var done := {}
	for pr in pairs:
		var b: P = pr[1]
		var e: P = pr[2]
		if done.has(b.idx) or taken.has(e.idx):
			continue
		b.block_target = e
		done[b.idx] = true
		taken[e.idx] = true
	# the lead blockers take the men nobody else has - the free runners - nearest the returner first
	for b: P in blockers:
		if not (b.idx in escorts) or b.engaged != null:
			continue
		var best: P = null
		var bd := 1e9
		for e: P in dfn:
			if e.down or taken.has(e.idx) or e.engaged != null:
				continue
			var d_ret := e.pos.distance_to(ret.pos)
			if d_ret < float(K.get("lead_r", 12.0)) and e.pos.y > ret.pos.y - 1.0 and d_ret < bd:
				bd = d_ret
				best = e
		b.block_target = best
		if best != null:
			taken[best.idx] = true
	for b: P in blockers:
		if b.engaged == null and not done.has(b.idx) and not (b.idx in escorts):
			b.block_target = null


## Run blocking by area: blockers left to right take the box defenders left to right; the men
## left over are the ones furthest from the hole (the backside). A puller takes the first man
## outside on the play side.
func _assign_run_blocks(blocking: Array) -> void:
	var cs := by_slot.get("o:" + carry_slot) as P
	var gap := String(cs.assign.get("gap", "middle")) if cs != null else "middle"
	var hole := ball_x + (gap_x_of(cs.assign) * flip if cs != null else 0.0)
	var side := signf(hole - ball_x)
	var box: Array = []
	for e: P in dfn:
		if not e.down and e.pos.y < 7.5 and absf(e.pos.x - ball_x) < 9.0:
			box.append(e)
	var line: Array = []
	var pullers: Array = []
	for b: P in blocking:
		if b.engaged != null:
			continue
		if String(b.assign.get("kind", "")) == "pull":
			pullers.append(b)
		elif b.group in ["OL", "TE", "RB", "QB"] or absf(b.pos.x - ball_x) < 9.0:
			line.append(b)
		else:
			# a wide receiver blocks the man on him
			var best: P = null
			var bd := 1e9
			for e: P in dfn:
				var d := b.pos.distance_to(e.pos)
				if d < bd:
					bd = d
					best = e
			b.block_target = best if bd < 12.0 else null
	var engaged_on := {}
	for b: P in blocking:
		if b.engaged != null:
			engaged_on[b.engaged.idx] = true
	box = box.filter(func(e): return not engaged_on.has(e.idx))
	box.sort_custom(func(a, b): return a.pos.x < b.pos.x)
	line.sort_custom(func(a, b): return a.pos.x < b.pos.x)
	# leave the backside men unblocked first
	while box.size() > line.size():
		if side < 0.0:
			box.pop_back()
		elif side > 0.0:
			box.pop_front()
		else:
			# middle: the deepest goes
			var deepest := 0
			for i in box.size():
				if box[i].pos.y > box[deepest].pos.y:
					deepest = i
			box.remove_at(deepest)
	# pullers: the first man outside on the play side
	for pl: P in pullers:
		var best: P = null
		var bd := 1e9
		for e: P in dfn:
			if e.down:
				continue
			var d: float = absf(e.pos.x - (hole + side * 1.5)) + e.pos.y * 0.4
			if d < bd:
				bd = d
				best = e
		pl.block_target = best
	if box.is_empty():
		return
	# pair in order; extra blockers help on the man nearest the hole
	var off_i := 0
	if line.size() > box.size():
		var extra := line.size() - box.size()
		off_i = extra if side < 0.0 else 0
	for i in line.size():
		var b: P = line[i]
		var k := i - off_i
		if k >= 0 and k < box.size():
			b.block_target = box[k]
		else:
			var near: P = box[0]
			for e: P in box:
				if absf(e.pos.x - hole) < absf(near.pos.x - hole):
					near = e
			b.block_target = near


func _resolve_blocks() -> void:
	_blitz_pickup()
	# new engagements
	for b: P in players:
		if b.engaged != null or b.block_target == null or b.down or b == carrier:
			continue
		var e := b.block_target
		if e.down or e == carrier or e.blockers.size() >= 2:
			continue
		if float(e.shed_from.get(b.idx, 0.0)) > t:
			continue
		if b.pos.distance_to(e.pos) < ENGAGE_R + (0.35 if b.group == "OL" else 0.0):
			b.engaged = e
			if e.blockers.is_empty():
				e.mem["_eng_t"] = t      # the block starts: it can only be held so long
			if e.engaged == null:
				e.engaged = b
			e.blockers.append(b)
			if b.intent == "cut_block":
				# all or nothing: he goes down, or the blocker does
				if rng.randf() < 0.45 + (float(b.body["power"]) - float(e.body["agility"])) * 0.5:
					_knock_down(e, 1.1)
					_fx("pancake", b, e)
				else:
					_knock_down(b, 1.2)
				_unlock(b)
	# locked pairs: push and shed
	for e: P in players:
		if e.blockers.is_empty():
			continue
		var bl: Array = e.blockers.filter(func(x): return x.engaged == e and not x.down)
		e.blockers = bl
		if bl.is_empty():
			e.engaged = null
			continue
		var b: P = bl[0]
		var qb: P = by_slot["o:QB"]
		var goal: Vector2
		var e_on_d := e.side != (carrier.side if carrier != null else 0)
		if carrier != null and carrier != qb or handed or qb_runner:
			goal = carrier.pos if carrier != null else ball_pos
		else:
			goal = qb.pos
		if ball_state == "air":
			goal = air["to"]
		var dirE := (goal - e.pos).normalized()
		var bpow := 0.0
		var bskill := 0.0
		for x: P in bl:
			bpow += float(x.body["power"]) * (1.08 if x.intent == "drive_block" else 1.0)
			bskill = maxf(bskill, _skill(x, "blocking"))
		var epow := float(e.body["power"]) * (1.15 if e.intent == "bull_rush" else 1.0)
		# the man's craft counts as well as his strength: a rusher's rush against a blocker's
		# blocking (each -1 at a rating of 20 .. +1 at 100)
		var eskill := _skill(e, "rush" if pass_play and not handed else "tackling")
		var double := bl.size() >= 2
		var run_block := not pass_play or handed or ball_out_of_qb()
		var rate := 0.35 + (epow - bpow) * 3.0 + (eskill - bskill) * float(K.get("skill_push", 1.2))
		if run_block:
			rate -= float(K.get("run_edge", 0.35))     # the line knows the snap count on a run
		if double:
			rate -= 0.6
		if not run_block and rate > 0.0:
			rate *= float(K.get("collapse", 2.0))   # a pass rusher winning walks his man back into the pocket
		elif not run_block and rate < 0.0 and e.pos.y > float(K.get("pass_set_depth", 1.5)):
			rate = 0.0     # a pass blocker who has won holds his ground: he doesn't drive his man off downfield
		rate = clampf(rate, -1.6, 2.2)
		e.mem["_rate"] = rate
		if rate < 0.0 and run_block and carrier != null and e.side == 1:
			# the blocker is winning: he turns his man away from the hole and opens it
			var hole := carrier.pos.x
			if carrier.side == 0 and carrier.pos.y < 0.5 and String(carrier.assign.get("gap", "")) != "":
				hole = ball_x + gap_x_of(carrier.assign) * flip
			var away := signf(e.pos.x - hole) if absf(e.pos.x - hole) > 0.1 else signf(e.pos.x - b.pos.x + 0.001)
			var pd := Vector2(away, 0.6).normalized()
			# a run block that is won is seen: the man is driven off the ball, out of the hole
			e.mem["_push"] = pd * -rate * float(K.get("run_push", 2.5))
			e.mem["_bface"] = -pd
		else:
			e.mem["_push"] = dirE * rate
			e.mem["_bface"] = dirE
		# shed
		var sh := 0.12 + (epow - float(b.body["power"])) * 0.6 + float(e.body["agility"]) * 0.12 \
			+ (eskill - bskill) * float(K.get("skill_shed", 0.35)) \
			- float(K.get("ol_iq_shed", 0.08)) * _skill(b, "iq")
		if e.intent == "speed_rush":
			sh += float(e.body["agility"]) * 0.15
		if e.intent == "shed" or e.group in ["LB", "S", "CB"]:
			sh += 0.12
		if carrier != null and carrier.side != e.side and e.pos.distance_to(carrier.pos) < 2.5 and not _qb_holding():
			# the runner is right there: worth letting go of the block, unless the blocker has him sealed
			var seal := (carrier.pos - e.pos).normalized().dot((b.pos - e.pos).normalized())
			sh += (0.5 + 0.4 * e.d("aggression")) * (0.3 if seal > 0.3 else 1.0) * float(K.get("near_shed", 1.0)) * (0.6 if rate < 0.0 else 1.0)
		# no block holds for ever: past what this blocker can hold against this man, it gets
		# easier and easier to get off - sooner for a stronger, craftier defender, later for a
		# stronger, better blocker (a double team holds longer)
		var held := t - float(e.mem.get("_eng_t", t))
		var edge := (epow - bpow) * 1.5 + (eskill - bskill) * 0.5
		var hold := float(K.get("block_hold", 2.0)) * clampf(1.0 - edge, 0.4, 1.5) * (1.4 if double else 1.0)
		if held > hold:
			sh += (held - hold) * float(K.get("block_tire", 3.0)) * clampf(1.0 + edge, 0.8, 2.5)
		if double:
			sh *= 0.35
		if run_block:
			sh *= float(K.get("run_shed", 0.6))   # a drive block on a run is harder to get off than a pass set
		if bool(ctx.get("set_edge", false)) and e.group in ["CB", "LB", "S"] and carrier != null and absf(carrier.pos.x - ball_x) > 2.5:
			sh += float(K.get("edge_shed", 0.6))   # told to set the edge: fight off the perimeter block
		if not e_on_d:
			sh = 0.4
		if rng.randf() < maxf(sh, 0.01) * DT * float(K["shed"]):
			_shed(e)
	# a blocker whose man has left him lets go
	for b: P in players:
		if b.engaged != null and not b.engaged.blockers.has(b) and b.engaged.engaged != b:
			b.engaged = null


## Blitz pickup in pass protection: a blocker who sees a free rusher coming through his area
## leaves the man he is on (if a team-mate has that man too, or the free man is the bigger
## danger) and takes the free one. How often he sees it in time comes from his blocking.
func _blitz_pickup() -> void:
	if not pass_play or handed or thrown or qb_runner:
		return
	var qb: P = by_slot["o:QB"]
	for b: P in off:
		if b.group != "OL" and b.intent != "pick_up_blitz":
			continue
		if b.engaged == null or b.down:
			continue
		var free: P = null
		var fd := 3.0 if float(b.engaged.mem.get("_rate", 0.0)) >= -0.3 else 4.5
		for e: P in dfn:
			if e.down or e.engaged != null or not _rushing(e):
				continue
			var d := b.pos.distance_to(e.pos)
			if d < fd and e.pos.distance_to(qb.pos) < b.engaged.pos.distance_to(qb.pos) + 1.5:
				fd = d
				free = e
		if free == null:
			continue
		var cur := b.engaged
		var shared := cur.blockers.size() >= 2
		var worse := free.pos.distance_to(qb.pos) + 1.5 < cur.pos.distance_to(qb.pos)
		# a blocker who has his own man beaten can let him go for the blitzer
		var winning := float(cur.mem.get("_rate", 0.0)) < -0.3
		if not (shared or worse or winning):
			continue
		var see := (0.8 + 2.2 * clampf(_skill(b, "blocking") + 0.5, 0.0, 1.5)) * float(K.get("pickup", 1.0)) * clampf(1.0 + 0.5 * _skill(b, "iq"), 0.5, 1.6)
		stat["pickup_chances"] = int(stat.get("pickup_chances", 0)) + 1
		if rng.randf() < see * DT:
			stat["pickups"] = int(stat.get("pickups", 0)) + 1
			_unlock(b)
			b.block_target = free
			b.mem["_picked"] = t


## A rating as -1 (20) .. 0 (60) .. +1 (100), with his parts; 0 for a body with no robot.
func _skill(p: P, k: String) -> float:
	if p.robot.is_empty() or not (p.robot.get("ratings", {}) as Dictionary).has(k):
		return 0.0
	return clampf((Robot.eff(p.robot, k) - 60.0) / 40.0, -1.2, 1.5)


func ball_out_of_qb() -> bool:
	return carrier != null and carrier.slot != "QB"


func _shed(e: P) -> void:
	e.mem["_shed_t"] = t
	for b: P in e.blockers:
		e.shed_from[b.idx] = t + 1.0
		b.engaged = null
		b.block_target = null
		b.stumble_until = t + 0.4
	e.blockers.clear()
	e.engaged = null
	# a step past the blocker
	e.vel += Vector2(rng.randf_range(-1.5, 1.5), 0)


func _unlock(b: P) -> void:
	if b.engaged != null:
		b.engaged.blockers.erase(b)
		if b.engaged.engaged == b:
			b.engaged.engaged = null if b.engaged.blockers.is_empty() else b.engaged.blockers[0]
	b.engaged = null


func _knock_down(p: P, secs: float) -> void:
	if secs < 50.0:
		secs *= 1.0 - 0.3 * float(p.body.get("tough", 0.0))   # tough robots get up sooner
	p.down = true
	p.down_until = t + secs
	if p.engaged != null:
		_unlock(p)
	for b: P in p.blockers:
		b.engaged = null
	p.blockers.clear()
	p.engaged = null


## ---- movement --------------------------------------------------------------------------------

## How fast a robot's core sheds heat (per second): a better core runs cooler.
const CORE_COOL := {"Junk": 0.25, "Stock": 0.45, "Mk II": 0.6, "Mk III": 0.75, "Prototype": 0.95}
static func core_cooling(rb: Dictionary) -> float:
	if rb.is_empty():
		return CORE_COOL["Stock"]
	if Robot.part_lost(rb, "core"):
		return CORE_COOL["Junk"]
	return float(CORE_COOL.get(String(Robot.ensure_parts(rb)["core"]["tier"]), CORE_COOL["Stock"]))


## Running hard heats a robot (a full sprint about 1 a second), his core cools him all the time.
func _heat(p: P) -> void:
	var top := float(p.body["speed"]) * p.spd_scale
	var effort := clampf(p.vel.length() / maxf(top, 0.1), 0.0, 1.2)
	p.heat = maxf(p.heat + (maxf(effort - 0.5, 0.0) * 2.0 - p.cool) * DT, 0.0)
	if not p.hot_said and p.heat_mult() < 0.95 and p == carrier:
		p.hot_said = true
		_say("%s is overheating - slowing down" % p.slot)


func _move_all() -> void:
	for p: P in players:
		if float(K.get("heat_on", 1.0)) > 0.0:
			_heat(p)
		var want: Vector2 = p.mem.get("_want", Vector2.ZERO)
		if p.down:
			p.vel = p.vel.move_toward(Vector2.ZERO, 20.0 * DT)
		elif p.engaged != null or not p.blockers.is_empty():
			# locked: the pair moves together with the defender's push
			var e := p if not p.blockers.is_empty() else p.engaged
			var push: Vector2 = e.mem.get("_push", Vector2.ZERO)
			p.vel = p.vel.move_toward(push, 8.0 * DT)
		else:
			var acc := float(p.body["accel"])
			if t < p.stumble_until:
				want *= 0.3
			if p == carrier and t < p.juke_until:
				acc *= 1.6
			if p == air_target and ball_state == "air":
				acc *= 1.8   # breaking on the ball
			if t < float(p.mem.get("_plant_until", -1.0)):
				acc *= float(K.get("plant", 1.6)) * (0.75 + 0.5 * float(p.body.get("agility", 0.5)))
			p.vel = p.vel.move_toward(want, acc * DT * (2.5 if want.length() < p.vel.length() - 0.5 else 1.0))
		p.pos += p.vel * DT
		_wall(p)
		if p.vel.length() > 0.5 and t >= float(p.mem.get("_peek_until", -1.0)):
			p.face = p.face.slerp(p.vel.normalized(), 0.2)
	# a blocker stays square in front of his man
	for e: P in players:
		if e.blockers.is_empty():
			continue
		var b: P = e.blockers[0]
		var face: Vector2 = e.mem.get("_bface", (b.pos - e.pos).normalized())
		var spot := e.pos + face * 0.85
		b.pos = b.pos.lerp(spot, 0.3)
		if e.blockers.size() > 1:
			var b2: P = e.blockers[1]
			b2.pos = b2.pos.lerp(e.pos + face.rotated(0.9) * 0.9, 0.3)
	# bodies don't overlap (a light push; the ball carrier is not slowed by his own men)
	for i in players.size():
		var a: P = players[i]
		for j in range(i + 1, players.size()):
			var b: P = players[j]
			if a.down or b.down:
				continue
			var d := b.pos - a.pos
			var L := d.length()
			if L < BODY_R * 2.0 and L > 0.0001:
				if (a.engaged == b or b.engaged == a):
					continue
				var push := d / L * (BODY_R * 2.0 - L) * 0.5
				a.pos -= push
				b.pos += push
	for p: P in players:
		p.hist.append(p.pos)
		if p.hist.size() > 16:
			p.hist.pop_front()


## ---- the ball --------------------------------------------------------------------------------

func _ball() -> void:
	if ball_state == "punt":
		var pp: P = by_slot.get("d:FS")
		ball_pos = (pp.pos if pp != null else Vector2(0, 13.5)) + Vector2(0, -0.4)
		ball_h = 0.9
		if t >= float(punt["kick_t"]):
			_kick_punt()
		return
	if ball_state == "fg":
		ball_pos = by_slot["o:QB"].pos + Vector2(0, 0.6)
		ball_h = 0.3
		if t >= float(fg["kick_t"]):
			_kick_fg()
		return
	if ball_state == "air" and air.has("punt_land"):
		var u2 := clampf((t - float(air["t0"])) / float(air["T"]), 0.0, 1.0)
		ball_pos = (air["from"] as Vector2).lerp(air["to"], u2)
		ball_h = 0.6 + 4.0 * (3.0 + float(air["dist"]) * 0.22) * u2 * (1.0 - u2)
		if u2 >= 1.0:
			if String(air["punt_land"]) == "out":
				_end("punt_out", Vector2(signf(ball_pos.x) * SIDELINE, ball_pos.y))
			else:
				# it bounces on toward the goal line before the coverage gets a hand on it
				var spot := ball_pos + Vector2(0, -rng.randf_range(2.0, 10.0))
				ball_pos = spot
				_end("punt_downed", spot)
		return
	if ball_state == "air" and air.get("fg", false):
		var u := clampf((t - float(air["t0"])) / float(air["T"]), 0.0, 1.0)
		ball_pos = (air["from"] as Vector2).lerp(air["to"], u)
		ball_h = 0.3 + (float(air["end_h"]) - 0.3) * u + 4.0 * (2.5 + float(air["dist"]) * 0.1) * u * (1.0 - u)
		if u >= 1.0:
			_end("fg_good" if bool(fg.get("good", false)) else "fg_miss", air["to"])
		return
	match ball_state:
		"held":
			if carrier != null:
				ball_pos = carrier.pos
				ball_h = 1.0
				if carrier.side == 0 and not thrown and not stat.has("fumbler"):
					stat["rusher"] = carrier.slot
				if carrier.side == 0 and carrier.pos.y > 0.0 and not crossed_los:
					crossed_los = true
		"air":
			var from: Vector2 = air["from"]
			var to: Vector2 = air["to"]
			var u := clampf((t - float(air["t0"])) / float(air["T"]), 0.0, 1.0)
			ball_pos = from.lerp(to, u)
			var apex := 2.0 + float(air["dist"]) * (0.18 if air["lob"] else (0.03 if air.get("bullet", false) else 0.08))
			if air.get("bullet", false):
				apex = 1.0 + float(air["dist"]) * 0.03
			ball_h = 1.9 + 4.0 * apex * u * (1.0 - u) - 0.6 * u
			if not air.get("kick", false) and not air.get("away", false) and u > 0.12 and u < 1.0:
				# the ball meets a defender's body on its way: it can't go on to the receiver
				for e: P in dfn:
					if e.down:
						continue
					var hr := float(K.get("reach_h", 2.3)) + (0.4 if e.intent in ["play_ball", "jump_route"] else 0.0)
					if ball_h < hr and e.pos.distance_to(ball_pos) < BODY_R + float(K.get("hit_r", 0.35)):
						_ball_hits(e)
						return
			if u >= 1.0:
				_arrive()
		"tip":
			_tip_ball()
		"bounce":
			_bounce_ball()
		"loose":
			ball_h = 0.2
			for p: P in players:
				if not p.down and p.pos.distance_to(ball_pos) < 0.8 and rng.randf() < 0.3:
					_recover(p)
					break
			if t > loose_until + 3.0:
				_end("fumble_dead", ball_pos)


func _arrive() -> void:
	if air.get("kick", false):
		var rr: P = air_target
		carrier = rr
		ball_state = "held"
		handed = true                  # he runs it like a handoff: his hole first, then daylight
		handoff_t = t
		_say("fielded by the returner")
		_fx("catch", rr, null, rr.pos)
		var fair_now: bool = air.get("fair", false)
		if not fair_now and air.get("decide", false):
			# his own call as it comes down: a man on him already - wave it, take the catch
			# after an all-out block try nobody is back to hold up the coverage: he waves it sooner
			var gap := float(K.get("fair_gap", 2.0)) * (2.2 if bool(air.get("after_block", false)) else 1.0)
			# on a punt he reads the coverage as it comes down: if a man will be on him about as
			# soon as he has it, he waves - no point catching it just to be flattened
			var reach_t := float(K.get("fair_read_t", 1.0)) if bool(air.get("punted", false)) else 0.0
			for e: P in dfn:
				var de := e.pos.distance_to(rr.pos)
				var closing := e.vel.dot((rr.pos - e.pos).normalized())
				if not e.down and (de < gap or (reach_t > 0.0 and closing > 1.0 and de / maxf(closing, 1.0) < reach_t)):
					fair_now = true
					_say("he waves for the fair catch")
					break
		if fair_now:
			_end("fair", rr.pos)
		return
	var to: Vector2 = air["to"]
	if air.get("away", false) or absf(to.x) > SIDELINE or to.y > to_goal + 10.0:
		_incomplete("incomplete")
		return
	var best_d: P = null
	var dd := 1e9
	var best_o: P = null
	var od := 1e9
	for p: P in players:
		if p.down:
			continue
		var d := p.pos.distance_to(to)
		if d > REACH:
			continue
		if p.side == 1 and d < dd:
			dd = d
			best_d = p
		elif p.side == 0 and p.group != "OL" and p.slot != "QB" and d < od:
			od = d
			best_o = p
	stat["def_d"] = dd if best_d != null else _nearest_def(to)
	if best_d != null and dd < BODY_R + float(K.get("hit_r", 0.35)) and (best_o == null or dd < od):
		_ball_hits(best_d)       # it comes down on him, not his man
		return
	if best_d != null:
		var q := 1.0 - dd / REACH
		var bp := _ball_play(best_d)
		var p_int := float(best_d.body["hands"]) * 0.42 * q * _placement(true) * clampf(1.0 + float(K.get("ball_int", 0.6)) * bp, 0.4, 2.0)
		if best_d.intent in ["play_ball", "jump_route"]:
			p_int *= 1.35
		if best_o == null:
			p_int *= 1.7
		if rng.randf() < p_int:
			_intercept(best_d)
			return
		var p_pbu := 0.45 * q * (0.5 + float(best_d.body["agility"]) * 0.6) * _placement(true) * clampf(1.0 + float(K.get("ball_pbu", 0.5)) * bp, 0.4, 1.8)
		if best_o == null or rng.randf() < p_pbu * (0.7 if best_o.manner.get("high_point", false) else 1.0):
			_say("broken up by %s" % best_d.slot)
			_fx("pbu", best_d, best_o, to)
			stat["pbu_by"] = best_d.slot
			_incomplete("broken up")
			return
	if best_o == null:
		var tr := air_target
		_say("nobody there (target %s %.1f yd away)" % [tr.slot if tr != null else "-", tr.pos.distance_to(to) if tr != null else -1.0])
		if tr != null:
			miss_info = {"slot": tr.slot, "down": tr.down, "intent": tr.intent, "eng": tr.engaged != null, "kind": String(tr.assign.get("kind", "")), "d": tr.pos.distance_to(to), "spd": tr.vel.length(), "d0": float(air.get("d0", -1)), "T": float(air["T"]), "max": float(air.get("spd0", 0)) * float(air["T"])}
	if best_o != null:
		var q := 1.0 - od / REACH
		var pc := (0.86 + 0.12 * float(best_o.body["hands"])) * (0.7 + 0.3 * q) * float(K["catch"]) * _placement(false)
		# his hands: good ones hold what poor ones drop
		var hs := _skill(best_o, "hands")
		pc *= clampf(1.0 + float(K.get("hands_catch", 0.16)) * hs, 0.75, 1.25)
		# a covered ball is a fight: a defender close to where it comes down (even a step outside
		# his reach) gets a hand in or rattles him; and a long ball is harder to bring in. Good
		# hands win more of the fights.
		var cd := float(stat.get("def_d", 99.0))
		if cd < CONTEST:
			var cq := 1.0 - cd / CONTEST
			pc *= 1.0 - 0.5 * cq * clampf(1.0 - float(K.get("hands_contest", 0.4)) * hs, 0.5, 1.4)
			if best_d == null and rng.randf() < 0.3 * cq:
				_say("knocked away")
				_fx("pbu", best_o, null, to)
				_incomplete("broken up")
				return
		pc *= 1.0 - clampf((float(air.get("dist", 0.0)) - 18.0) * 0.008, 0.0, 0.25)
		if air.get("bullet", false):
			pc *= _bullet_catch(best_o)
		if best_o.manner.get("secure", false):
			pc *= 1.06
		if best_o.manner.get("high_point", false) and best_d != null:
			pc *= 1.1
		if rng.randf() < minf(pc, 0.98):
			_catch(best_o)
			return
		_say("dropped by %s" % best_o.slot)
		_fx("drop", best_o, null, to)
	_incomplete("incomplete")


## The passer's ball placement (his IQ): a sharp one puts it where only his man can get it -
## fewer picks and break-ups, more catches; a dull one leaves it up for grabs.
## `for_defense`: the factor on the defender's chances, else on the receiver's.
func _placement(for_defense: bool) -> float:
	var qb: P = by_slot.get("o:QB", null)
	if qb == null or qb.robot.is_empty():
		return 1.0
	# placement: his read (IQ) and his touch (accuracy) - the ball where only his man gets it
	var q := clampf(float(qb.body.get("iq", 1.0)), 0.6, 1.4) - 1.0 + float(K.get("place_acc", 0.3)) * _skill(qb, "accuracy")
	if for_defense:
		return clampf(1.0 - float(K.get("place_def", 1.3)) * q, 0.45, 1.6)
	return clampf(1.0 + float(K.get("place_catch", 0.3)) * q, 0.85, 1.15)


## The thrown ball meets defender `e`: he may catch it (an interception); if not, it comes off
## him - up and away, a loose ball anyone can catch until it hits the ground.
func _ball_hits(e: P) -> void:
	var p_int := float(e.body["hands"]) * float(K.get("hit_int", 0.22)) * _placement(true) * clampf(1.0 + float(K.get("ball_int", 0.6)) * _ball_play(e), 0.4, 2.0)
	if e.intent in ["play_ball", "jump_route"]:
		p_int *= 1.3
	if rng.randf() < p_int:
		_intercept(e)
		return
	# thrown low and right at him: he swats it down to the ground
	var p_bat := (0.65 if ball_h < 2.0 else 0.3) * (0.6 + 0.6 * float(e.body.get("agility", 0.5)))
	if air.get("bullet", false):
		p_bat *= 0.8                  # there and gone
	if rng.randf() < p_bat:
		stat["pbu_by"] = e.slot
		stat["batted_by"] = e.slot
		_say("batted down by %s" % e.slot)
		_fx("pbu", e, air_target, ball_pos)
		air["to"] = ball_pos
		_incomplete("batted down")
		return
	var from: Vector2 = air.get("from", ball_pos)
	var dir := (ball_pos - from).normalized()
	ball_vel = dir.rotated(rng.randfn(0.0, 1.1)) * rng.randf_range(1.0, 4.0)
	ball_vz = rng.randf_range(1.0, 4.5)
	ball_h = maxf(ball_h, 0.8)
	ball_state = "tip"
	air["tip_t"] = t
	air["tipper"] = e.idx
	stat["tipped_by"] = e.slot
	stat["pbu_by"] = e.slot
	_say("tipped by %s" % e.slot)
	_fx("pbu", e, air_target, ball_pos)


## A tipped ball in the air: it falls; whoever gets hands on it may catch it.
func _tip_ball() -> void:
	ball_pos += ball_vel * DT
	ball_vz -= GRAVITY * DT
	ball_h += ball_vz * DT
	if ball_h <= 0.15:
		ball_h = 0.15
		air["to"] = ball_pos
		_incomplete("broken up")
		return
	if ball_h > 2.5:
		return
	for p: P in players:
		if p.down or p.slot == "QB" or (p.idx == int(air.get("tipper", -1)) and t - float(air.get("tip_t", 0.0)) < 0.3):
			continue
		if p.pos.distance_to(ball_pos) > 0.9:
			continue
		var pc := float(p.body["hands"]) * float(K.get("tip_catch", 0.06))
		if rng.randf() < pc:
			air["to"] = ball_pos
			if p.side == 0:
				_say("caught off the deflection by %s" % p.slot)
				_catch(p)
			else:
				_intercept(p)
			return


func _nearest_def(to: Vector2) -> float:
	var b := 99.0
	for e: P in dfn:
		b = minf(b, e.pos.distance_to(to))
	return b


func _catch(r: P) -> void:
	carrier = r
	ball_state = "held"
	r.pos = r.pos.lerp(air["to"], 0.5)
	_bump("comp", by_slot["o:QB"])
	_bump("rec", r)
	stat["catch_y"] = r.pos.y
	stat["catch_slot"] = r.slot
	_say("caught by %s" % r.slot)
	_fx("catch", r, null, air["to"])
	if r.manner.get("secure", false):
		r.slow_until = t + 0.4
	if r.pos.y >= to_goal:
		_end("td", r.pos)


func _intercept(d: P) -> void:
	carrier = d
	ball_state = "held"
	_bump("int", by_slot["o:QB"])
	_bump("int_by", d)
	stat["turnover"] = "int"
	_say("INTERCEPTED by %s" % d.slot)
	_fx("int", d, air_target, air["to"])
	for p: P in players:
		if p.engaged != null:
			_unlock(p)
		p.block_target = null


func _incomplete(why: String) -> void:
	if not air.is_empty() and not air.get("away", false):
		_fx("incomplete", null, null, air["to"])
	ball_state = "dead"
	_end(why, Vector2(ball_x, 0))


func _recover(p: P) -> void:
	_fx("recover", p)
	if p.side == 1:
		stat["turnover"] = "fumble"
		stat["fr_by"] = p.slot
		_say("FUMBLE recovered by the defense (%s)" % p.slot)
	else:
		_say("fumble, recovered by %s" % p.slot)
	carrier = p
	ball_state = "held"
	_end("recovered", p.pos)


## ---- contact ---------------------------------------------------------------------------------

func _contacts() -> void:
	if ball_state != "held" or carrier == null:
		return
	var c := carrier
	var gang := 0
	for e: P in _enemies(c):
		if not e.down and e.pos.distance_to(c.pos) < 1.6:
			gang += 1
	for e: P in _enemies(c):
		if e.down or t < e.tackle_cd:
			continue
		var d := e.pos.distance_to(c.pos)
		var dive := false
		# a rusher who has walked his blocker back into the quarterback's lap can get him down
		var collapsing := e.engaged != null and c.slot == "QB" and not handed and float(e.mem.get("_rate", 0.0)) > 0.5 and d < float(K.get("collapse_reach", 2.2))
		if e.engaged != null and d > float(K.get("eng_reach", 0.9)) and not collapsing:
			continue   # a blocked man can only reach out an arm
		if d > TACKLE_R:
			# a diving tackle: closing on him and nearly there
			if d < TACKLE_R + 0.75 and (c.pos - e.pos).dot(e.vel - c.vel) > 0.0 and rng.randf() < 0.12:
				dive = true
			else:
				continue
		e.tackle_cd = t + 0.55
		var p := float(K["tackle"]) + (float(e.body["tackle"]) - 0.6) * 0.7 + (float(e.body["power"]) - float(c.body["power"])) * 0.25 - float(c.body["agility"]) * 0.1
		if collapsing:
			p *= float(K.get("collapse_tackle", 0.8)) * clampf(float(e.mem.get("_rate", 0.0)) / 1.5, 0.3, 1.0)
		elif e.engaged != null:
			p *= float(K.get("eng_tackle", 0.3))
		if e.manner.get("wrap_up", false):
			p += 0.12
		if c.manner.get("lower_shoulder", false):
			p -= 0.15 * clampf(float(c.body["power"]) - float(e.body["power"]) + 0.3, 0.0, 1.0)
		if e.manner.get("hit_hard", false):
			p -= 0.05
		if e.manner.get("strip", false):
			p -= 0.15
		# a slippery back makes men miss
		p -= float(K.get("elusive_tackle", 0.18)) * _skill(c, "elusiveness")
		if t < c.juke_until:
			p -= 0.26 * float(c.body["agility"]) + 0.10 * _skill(c, "elusiveness")
		if t < c.stiff_until:
			p -= 0.25 * clampf(float(c.body["power"]) - float(e.body["power"]) + 0.6, 0.0, 1.0)
		if c.slot == "QB" and not handed and c.pos.y < 0.5:
			if scrambling:
				p -= float(K.get("scr_slip", 0.25)) * clampf(_mobility(c), 0.0, 1.5)   # on the move he's slippery
			else:
				p += float(K.get("pocket_tackle", 0.32))   # in the pocket he can't get away
		p += (gang - 1) * 0.12
		if dive:
			p *= 0.5
		if rng.randf() < clampf(p, 0.05, 0.97):
			# tackled - did it come out?
			var pf := 0.008 + (0.03 if e.manner.get("hit_hard", false) else 0.0) + (0.07 if e.manner.get("strip", false) else 0.0)
			if c.manner.get("protect", false):
				pf *= 0.3
			pf *= clampf(1.0 - 0.5 * float(c.body.get("tough", 0.0)) - 0.6 * (float(c.body["hands"]) - float(BODY[c.group]["hands"])), 0.3, 2.0)
			var dir := _attack_dir(c)
			var fall := 0.4 + clampf(float(c.body["power"]) - float(e.body["power"]), -0.3, 0.5)
			# a pile at the line surges forward behind its blockers
			if c.side == 0 and absf(c.pos.y) < 2.0:
				var mates := 0
				for m: P in off:
					if m != c and m.engaged != null and m.pos.distance_to(c.pos) < 3.0 and m.pos.y > c.pos.y - 0.5:
						mates += 1
				fall += mates * rng.randf_range(0.15, 0.45)
			if c.manner.get("lower_shoulder", false):
				fall += 0.8
			if e.manner.get("hit_hard", false):
				fall -= 0.4
			var spot := c.pos + Vector2(0, dir * maxf(fall, 0.0))
			stat["tackler"] = e.slot
			if not e.robot.is_empty():
				stat["tackler_who"] = "%s #%d %s" % [e.slot, int(e.robot.get("number", 0)), e.robot.get("name", "")]
			var is_sack := c.slot == "QB" and c.side == 0 and not handed and not thrown and c.pos.y < 0.0 and String(c.assign.get("kind", "")) == "pass"
			_fx("sack" if is_sack else ("dive_tackle" if dive else ("big_hit" if e.manner.get("hit_hard", false) or (e.vel - c.vel).length() > 11.5 else "tackle")), e, c)
			if fumble_forced or rng.randf() < pf:
				_fumble(c, e)
				return
			_knock_down(c, 99.0)
			if c.slot == "QB" and c.side == 0 and not handed and not thrown and c.pos.y < 0.0 and String(c.assign.get("kind", "")) == "pass":
				_bump("sack", e)
				stat["sack_by"] = e.group
				stat["sack_how"] = "collapse" if e.engaged != null else ("free" if not e.mem.has("_shed_t") else "shed")
				_end("sack", spot)
			else:
				_end("tackle", spot)
			return
		else:
			if dive:
				_knock_down(e, 0.6)
			else:
				e.stumble_until = t + 0.35
			c.slow_until = t + 0.3
			_fx("dive_miss" if dive else "miss", e, c)
			_bump("missed", e)
			if c.manner.get("lower_shoulder", false) and float(c.body["power"]) > float(e.body["power"]):
				_say("%s runs through %s" % [c.slot, e.slot])


func _fumble(c: P, by: P) -> void:
	_say("FUMBLE! %s strips it" % by.slot)
	stat["ff_by"] = by.slot
	stat["fumbler"] = c.slot
	_fx("fumble", c, by)
	_bump("fumble", c)
	ball_state = "loose"
	ball_pos = c.pos + Vector2(rng.randf_range(-2.5, 2.5), rng.randf_range(-2.0, 2.0))
	ball_pos.x = clampf(ball_pos.x, -SIDELINE + 0.3, SIDELINE - 0.3)
	loose_until = t
	carrier = null
	_knock_down(c, 99.0)


## ---- the whistle ----------------------------------------------------------------------------

func _check_end() -> void:
	if over or ball_state != "held" or carrier == null:
		return
	var c := carrier
	if absf(c.pos.x) > SIDELINE:
		_end("out", Vector2(signf(c.pos.x) * SIDELINE, c.pos.y))
		return
	if c.side == 0 and c.pos.y >= to_goal:
		_end("td", c.pos)
	elif c.side == 1 and c.pos.y <= -own_goal:
		_end("td", c.pos)
	elif c.side == 1 and c.pos.y > to_goal + 10.0:
		_end("out", c.pos)


func _end(why: String, spot: Vector2) -> void:
	if over:
		return
	over = true
	# names for the men in the stat line, so the booth can say who
	for pr in [["pbu_by", "d:", "pbu_who"], ["target", "o:", "target_who"]]:
		if stat.has(pr[0]) and by_slot.has(String(pr[1]) + String(stat[pr[0]])):
			var q: P = by_slot[String(pr[1]) + String(stat[pr[0]])]
			if not q.robot.is_empty():
				stat[pr[2]] = "%s #%d %s" % [q.slot, int(q.robot.get("number", 0)), q.robot.get("name", "")]
	if ball_state != "dead":
		ball_state = "dead"
	var c := carrier
	var turnover := String(stat.get("turnover", ""))
	var r := {"why": why, "y": spot.y, "x": spot.x, "t": t, "turnover": turnover, "td": why == "td",
		"carrier": c.slot if c != null else "", "carrier_side": c.side if c != null else 0, "events": events, "stat": stat,
		"incomplete": why in ["incomplete", "broken up", "batted down"], "pass": thrown, "sack": why == "sack"}
	if why == "td" and c != null and c.side == 1:
		r["def_td"] = true
	if why.begins_with("fg_"):
		r["fg"] = why.substr(3)
		r["fg_how"] = String(fg.get("how", "blocked"))
	# a safety: the offense's carrier brought down in his own end zone
	# (not on a kick: a kick downed in the end zone, or a returner brought down in it, is a touchback)
	if c != null and c.side == 0 and spot.y <= -own_goal and why != "td" and not air.get("kick", false):
		r["safety"] = true
	# yards for the box score
	if c != null and c.side == 0 and not r["incomplete"]:
		var gain := spot.y
		if thrown and stat.has("catch_slot"):
			r["pass_yds"] = gain
		elif why == "sack":
			r["sack_yds"] = gain
		else:
			r["rush_yds"] = gain
	r["clock_stops"] = r["incomplete"] or why in ["out", "td"] or turnover != "" or r.get("safety", false)
	result = r
	_say({"td": "TOUCHDOWN", "out": "out of bounds", "tackle": "tackled", "sack": "SACKED", "whistle": "whistle", "down": "down"}.get(why, why))
