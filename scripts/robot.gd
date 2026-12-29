class_name Robot
extends RefCounted
## A robot player: a name, a number, a position and ratings from 1 to 100. A rating of 60 plays
## exactly like the equal bodies of Gridiron Bots; every 10 points either way moves the engine
## numbers that rating stands for (see RATING_HELP and apply()).
##
## Stored as a plain Dictionary so a roster saves straight to JSON:
##   {id, name, number, slot, group, ratings: {speed, strength, toughness, iq, <skills>}}

const BASE := 60.0
const CORE := ["speed", "strength", "toughness", "iq"]
## What an average robot at each position rates in the core qualities: a corner is quick and
## light, a lineman strong and slow. The engine reads each rating against his position's
## average (so an average lineman still plays like an average lineman); the position skills
## average 60 everywhere.
const POS_MEAN := {
	"QB": {"speed": 55, "strength": 50, "toughness": 55, "iq": 72},
	"RB": {"speed": 72, "strength": 62, "toughness": 64, "iq": 58},
	"WR": {"speed": 76, "strength": 46, "toughness": 54, "iq": 58},
	"TE": {"speed": 60, "strength": 68, "toughness": 64, "iq": 58},
	"OL": {"speed": 40, "strength": 80, "toughness": 68, "iq": 62},
	"DL": {"speed": 50, "strength": 78, "toughness": 68, "iq": 56},
	"LB": {"speed": 62, "strength": 68, "toughness": 66, "iq": 62},
	"CB": {"speed": 78, "strength": 46, "toughness": 54, "iq": 58},
	"S": {"speed": 70, "strength": 56, "toughness": 60, "iq": 62},
	"K": {"speed": 50, "strength": 40, "toughness": 45, "iq": 58, "leg": 66},
	"P": {"speed": 50, "strength": 40, "toughness": 45, "iq": 58, "leg": 66},
}


static func mean_for(group: String, k: String) -> float:
	return float((POS_MEAN.get(group, {}) as Dictionary).get(k, BASE))
## The skills that matter for each position group.
const SKILLS := {
	"QB": ["arm", "accuracy"], "RB": ["hands", "elusiveness"], "WR": ["hands", "routes"],
	"TE": ["hands", "blocking"], "OL": ["blocking"], "DL": ["rush", "tackling"],
	"LB": ["tackling", "coverage"], "CB": ["coverage", "ball_skills"], "S": ["coverage", "tackling"],
	"K": ["leg", "accuracy"], "P": ["leg", "accuracy"],
}
const LABEL := {"speed": "Speed", "strength": "Strength", "toughness": "Toughness", "iq": "IQ",
	"arm": "Arm", "accuracy": "Accuracy", "hands": "Hands", "elusiveness": "Elusiveness", "routes": "Routes",
	"blocking": "Blocking", "rush": "Pass rush", "tackling": "Tackling", "coverage": "Coverage",
	"ball_skills": "Ball skills", "leg": "Leg"}
## What each rating does in the engine, for the details screen.
const RATING_HELP := {
	"speed": "Top speed and acceleration",
	"leg": "How far he kicks: punt distance, deep kickoffs and touchbacks",
	"strength": "Blocking and shedding, making and breaking tackles, the pile",
	"toughness": "Gets up faster after a knock-down; holds on to the ball",
	"iq": "Caps the brain's vision, patience and discipline; quicker reactions",
	"arm": "How hard and far he throws",
	"accuracy": "How close the ball lands to where he aimed",
	"hands": "Catching, and holding on when hit",
	"elusiveness": "Jukes, cuts and making tacklers miss",
	"routes": "Sharp cuts and getting open",
	"blocking": "Winning blocks and holding them",
	"rush": "Beating blocks to get to the passer",
	"tackling": "Wrapping up and bringing him down",
	"coverage": "Staying with receivers and breaking on the ball",
	"ball_skills": "Interceptions and getting a hand on it",
}

const FIRST := ["Rivet", "Torque", "Sprocket", "Gizmo", "Piston", "Bolt", "Widget", "Ratchet", "Cog",
	"Servo", "Diode", "Flux", "Gasket", "Axle", "Chrome", "Turbo", "Volt", "Clank", "Socket", "Drive",
	"Cam", "Crank", "Spark", "Ohm", "Pixel", "Byte", "Rotor", "Tesla", "Ampere", "Hex", "Nitro", "Cable",
	"Lever", "Gauge", "Dynamo", "Coil", "Valve", "Flange", "Sensor", "Laser", "Turret", "Rocket", "Bearing",
	"Joule", "Watt", "Kilo", "Mega", "Giga", "Nano", "Quark", "Photon", "Magnet", "Plunger", "Spindle",
	"Gimbal", "Pulley", "Hinge", "Static", "Solder", "Fuse"]
const LAST := ["McGrease", "Steelhead", "Ironside", "Boltman", "Wrenchley", "O'Rust", "Copperfield",
	"Gearhart", "Sparkplug", "Von Chassis", "Tinbottom", "Ampsworth", "Cranky", "Nutsby", "Oilcan",
	"Framewell", "Weldmore", "Hydro", "Magnetti", "Circuitson", "Brassington", "Cogsworth", "Leadbelly",
	"Chromeworth", "Hammerfist", "Titanski", "Voltaire", "Rustbucket", "Gearbox", "Pistonberg", "Kilowatt",
	"Diesel", "Turbocharge", "Steamwright", "Ironhide", "Nickelby", "Zincworth", "Cobalt", "Platinum",
	"Alloyson", "Socketeer", "Riveter", "Grindstone", "Sparksworth", "Lugnut", "Crankshaft", "Flywheel",
	"Overdrive", "Mainframe", "Motherboard"]


## Every robot's name is his own: names in use are kept here (Career fills it from the save).
static var used_names := {}


static func unique_name(rng: RandomNumberGenerator) -> String:
	for i in 400:
		var n := "%s %s" % [FIRST[rng.randi() % FIRST.size()], LAST[rng.randi() % LAST.size()]]
		if not used_names.has(n):
			used_names[n] = true
			return n
	var n2 := "%s %s %s" % [FIRST[rng.randi() % FIRST.size()], LAST[rng.randi() % LAST.size()], ["II", "III", "IV", "Jr.", "Sr."][rng.randi() % 5]]
	used_names[n2] = true
	return n2


const START_ARMOR := 3


static func make(rng: RandomNumberGenerator, slot: String, number: int, id: String, mixed_parts := false) -> Dictionary:
	var g: String = Play.SLOT_GROUP.get(slot, slot)
	# a robot is the sum of his parts: every robot of a position starts from the same ratings
	# (his position's average) and only his parts, their condition and bought plating change them
	var r := base_ratings(g)
	var robot := {"id": id, "name": unique_name(rng),
		"number": number, "slot": slot, "group": g, "ratings": r}
	ensure_parts(robot)
	# the back is hit on every carry: he comes with armour plating already bolted on (the same
	# plating anyone can buy, +5 toughness a plate) - tougher, not unbreakable
	if g == "RB" and START_ARMOR > 0:
		robot["armor"] = START_ARMOR
		reset_ratings(robot)
	if mixed_parts:
		# a drafted robot comes as he is: mostly Stock, some Junk, now and then something better
		for k in PARTS:
			var roll := rng.randf()
			var tier := "Junk" if roll < 0.15 else ("Stock" if roll < 0.85 else ("Mk II" if roll < 0.97 else "Mk III"))
			robot["parts"][k] = {"tier": tier, "hp": TIER_HP[tier]}
	return robot


## The ratings every robot of a position has before his parts: the position's averages.
static func base_ratings(g: String) -> Dictionary:
	var r := {}
	for k in CORE + (SKILLS[g] as Array):
		r[k] = int(roundf(mean_for(g, k)))
	return r


## Put a robot's ratings back to his position's base, plus any armour plating he carries.
static func reset_ratings(robot: Dictionary) -> void:
	var g := String(robot["group"])
	var r := base_ratings(g)
	r["toughness"] = mini(int(r.get("toughness", 60)) + 5 * int(robot.get("armor", 0)), 99)
	robot["ratings"] = r


static func keys(robot: Dictionary) -> Array:
	return CORE + (SKILLS[String(robot["group"])] as Array)


static func rating(robot: Dictionary, k: String) -> float:
	return float((robot["ratings"] as Dictionary).get(k, BASE))


## What each rating is worth to a robot at his position, for choosing upgrades: a guard wants
## strength and blocking, not speed; a defensive end strength, rush and tackling before IQ. From
## how hard the engine leans on each rating (apply() below) and football sense; the clear cases
## checked with tests/rating_value_study.gd (linemen: blocking and strength; backs and receivers:
## speed; tight ends: blocking; linebackers: coverage). Toughness keeps parts on.
const VALUE_W := {
	# from tests/rating_study.gd v3 (data/rating_study_v3.txt: +15 against -15 on the same
	# 4,000 plays): weights in proportion to the measured value per play; toughness kept at 0.6
	# (it keeps parts on, and the study had wear off). Then the game-level study
	# (data/game_rating_study_v1.txt: points a game over 420 paired games) moved the defensive
	# line to strength and rush, linebackers and safeties to speed, the QB's arm up, and routes
	# and corner coverage down.
	"QB": {"iq": 3.0, "accuracy": 1.8, "arm": 1.6, "toughness": 0.6, "speed": 0.3, "strength": 0.3},
	"RB": {"speed": 3.0, "elusiveness": 1.0, "iq": 0.9, "strength": 0.4, "hands": 0.3, "toughness": 0.6},
	"WR": {"speed": 2.5, "hands": 2.5, "strength": 1.0, "routes": 0.3, "iq": 0.6, "toughness": 0.6},
	"TE": {"hands": 2.0, "blocking": 2.0, "strength": 1.0, "speed": 1.0, "toughness": 0.6, "iq": 0.5},
	"OL": {"blocking": 3.0, "strength": 1.6, "iq": 0.6, "toughness": 0.6, "speed": 0.2},
	"DL": {"strength": 2.5, "rush": 2.5, "tackling": 1.5, "speed": 1.3, "toughness": 0.6, "iq": 0.2},
	"LB": {"speed": 3.0, "tackling": 1.5, "strength": 1.5, "coverage": 0.8, "toughness": 0.6, "iq": 0.3},
	"CB": {"speed": 3.0, "ball_skills": 0.7, "coverage": 0.3, "strength": 0.5, "toughness": 0.6, "iq": 0.3},
	"S": {"speed": 3.0, "coverage": 0.6, "tackling": 0.7, "strength": 0.6, "iq": 0.6, "toughness": 0.6},
	"K": {"leg": 3.0, "accuracy": 3.0, "toughness": 0.2, "speed": 0.1, "strength": 0.1, "iq": 0.1},
	"P": {"leg": 3.0, "accuracy": 3.0, "toughness": 0.2, "speed": 0.1, "strength": 0.1, "iq": 0.1},
}


## His worth at his position: the ratings weighted by VALUE_W, on the same scale as overall
## (an average robot is a 60). For choosing upgrades; the overall shown stays the plain mean.
static func value(robot: Dictionary) -> float:
	var g := String(robot.get("group", ""))
	var w: Dictionary = VALUE_W.get(g, {})
	var s := 0.0
	var tw := 0.0
	for k in keys(robot):
		var wk := float(w.get(k, 1.0))
		s += wk * (eff(robot, k) - mean_for(g, k) + BASE)
		tw += wk
	return s / maxf(tw, 0.001)


## One number for the robot: his ratings, each against his position's average (so an average
## robot is a 60 anywhere) and weighted by how much it matters there (VALUE_W) - a guard's
## strength and blocking count, his speed hardly.
static func overall(robot: Dictionary) -> int:
	return int(roundf(value(robot)))


static func _f(robot: Dictionary, k: String) -> float:
	# how far above or below an average robot of his position (-0.9 .. +0.9 for 35 points)
	return (eff(robot, k) - mean_for(String(robot.get("group", "")), k)) / 40.0


## ---- upgraded parts add to the ratings they carry ------------------------------------------------
const TIERS := ["Junk", "Stock", "Mk II", "Mk III", "Prototype"]
const TIER_BONUS := {"Junk": 0, "Stock": 0, "Mk II": 6, "Mk III": 12, "Prototype": 20}
## Which ratings each part carries. An arm or a leg gives half its bonus (he has two).
const PART_RATINGS := {
	"head": ["iq"], "core": ["strength", "toughness"],
	"larm": ["hands", "tackling", "arm", "accuracy", "ball_skills", "blocking"],
	"rarm": ["hands", "tackling", "arm", "accuracy", "ball_skills", "blocking"],
	"lleg": ["speed", "elusiveness", "routes", "coverage", "rush", "leg"],
	"rleg": ["speed", "elusiveness", "routes", "coverage", "rush", "leg"],
}


## How much his parts add to a rating.
static func bonus(robot: Dictionary, k: String) -> float:
	if not robot.has("parts"):
		return 0.0
	var b := 0.0
	for pk in PART_RATINGS:
		if k in PART_RATINGS[pk] and not part_lost(robot, pk):
			var tb := float(TIER_BONUS.get(String(robot["parts"][pk]["tier"]), 0))
			b += tb * (0.5 if pk.ends_with("arm") or pk.ends_with("leg") else 1.0)
	return b


## The rating he plays at: his own, plus what his parts add.
## A kicking skill (leg / accuracy). A kicker or punter has his own; anyone else pressed into
## the job kicks like an amateur - a strong one gets a little more leg.
static func kick_skill(robot: Dictionary, k: String) -> float:
	if robot.is_empty():
		return 60.0
	if String(robot.get("group", "")) in ["K", "P"]:
		return eff(robot, k)
	return 30.0 + 0.2 * eff(robot, "strength") if k == "leg" else 35.0


static func eff(robot: Dictionary, k: String) -> float:
	return minf(rating(robot, k) + bonus(robot, k), 120.0)


## Turn the ratings into the engine's body numbers (a copy of the position's body) and the
## IQ factor that scales the brain's thinking dials.
static func apply(robot: Dictionary, body: Dictionary) -> Dictionary:
	var b := body.duplicate()
	var sp := _f(robot, "speed")
	b["speed"] = float(b["speed"]) * (1.0 + 0.10 * sp)
	b["accel"] = float(b["accel"]) * (1.0 + 0.12 * sp)
	b["power"] = clampf(float(b["power"]) + 0.15 * _f(robot, "strength"), 0.05, 1.3)
	b["tough"] = _f(robot, "toughness")
	b["iq"] = clampf(1.0 + 0.55 * _f(robot, "iq"), 0.35, 1.5)   # (0.35 before the rating study: too faint to matter)
	var sk: Array = SKILLS[String(robot["group"])]
	if "hands" in sk:
		b["hands"] = clampf(float(b["hands"]) + 0.12 * _f(robot, "hands"), 0.05, 0.99)
	if "ball_skills" in sk:
		b["hands"] = clampf(float(b["hands"]) + 0.12 * _f(robot, "ball_skills"), 0.05, 0.99)
	if "elusiveness" in sk:
		b["agility"] = clampf(float(b["agility"]) + 0.25 * _f(robot, "elusiveness"), 0.05, 1.2)
	if "routes" in sk:
		b["agility"] = clampf(float(b["agility"]) + 0.10 * _f(robot, "routes"), 0.05, 1.1)
	if "coverage" in sk:
		b["agility"] = clampf(float(b["agility"]) + 0.10 * _f(robot, "coverage"), 0.05, 1.1)
	if "blocking" in sk:
		b["power"] = clampf(float(b["power"]) + 0.10 * _f(robot, "blocking"), 0.05, 1.3)
	if "rush" in sk:
		b["power"] = clampf(float(b["power"]) + 0.07 * _f(robot, "rush"), 0.05, 1.3)
		b["agility"] = clampf(float(b["agility"]) + 0.07 * _f(robot, "rush"), 0.05, 1.1)
	if "tackling" in sk:
		b["tackle"] = clampf(float(b["tackle"]) + 0.12 * _f(robot, "tackling"), 0.05, 1.1)
	if "arm" in sk:
		b["arm"] = clampf(PlaySim.QB_ARM + 0.35 * _f(robot, "arm"), 0.4, 1.4)
	if "accuracy" in sk:
		b["acc"] = clampf(PlaySim.QB_ACC + 0.25 * _f(robot, "accuracy"), 0.3, 1.15)
	return apply_parts(robot, b)


## ---- parts ------------------------------------------------------------------------------------
## Six parts, each with a tier and a condition (hp). A part at 0 hp is gone: it came off on the
## field. A Junk part is a cheap spare bolted on in its place - it works, badly, and breaks sooner.

const PARTS := ["head", "core", "larm", "rarm", "lleg", "rleg"]
const PART_LABEL := {"head": "Head", "core": "Core", "larm": "Left arm", "rarm": "Right arm", "lleg": "Left leg", "rleg": "Right leg"}
const TIER_HP := {"Junk": 50, "Stock": 100, "Mk II": 140, "Mk III": 180, "Prototype": 240}
const PART_HELP := {
	"head": "Sensors and CPU. Without it: IQ near zero - he only follows his assignment.",
	"core": "The power plant. Without it he shuts down and can't play. A better core runs cooler: he keeps his speed on a long run instead of overheating.",
	"larm": "Catching, tackling, stiff arms, throwing. Lose one: about half as good. Lose both: hopeless.",
	"rarm": "Catching, tackling, stiff arms, throwing. Lose one: about half as good. Lose both: hopeless.",
	"lleg": "Speed and cuts. Lose one: he hops, at under half speed.",
	"rleg": "Speed and cuts. Lose one: he hops, at under half speed.",
}


static func ensure_parts(robot: Dictionary) -> Dictionary:
	if not robot.has("parts"):
		var p := {}
		for k in PARTS:
			p[k] = {"tier": "Stock", "hp": 100}
		robot["parts"] = p
	return robot["parts"]


static func part_lost(robot: Dictionary, k: String) -> bool:
	return float(ensure_parts(robot)[k]["hp"]) <= 0.0


static func part_junk(robot: Dictionary, k: String) -> bool:
	return String(ensure_parts(robot)[k]["tier"]) == "Junk" and not part_lost(robot, k)


static func lost_parts(robot: Dictionary) -> Array:
	var out: Array = []
	for k in PARTS:
		if part_lost(robot, k):
			out.append(k)
	return out


## Can he take the field at all? (no core, or no legs, and he can't)
static func can_play(robot: Dictionary) -> bool:
	return not part_lost(robot, "core") and not (part_lost(robot, "lleg") and part_lost(robot, "rleg"))


static func bolt_on_junk(robot: Dictionary, k: String) -> void:
	var old: Dictionary = ensure_parts(robot)[k]
	var was := String(old.get("was", old.get("tier", "Stock")))
	# a stop-gap: a fix puts a proper part back (and remembers what he had, to restore it)
	ensure_parts(robot)[k] = {"tier": "Junk", "hp": TIER_HP["Junk"], "spare": true, "was": was}


## What this part was before it was lost or swapped for a junk spare (its tier now otherwise).
static func original_tier(robot: Dictionary, k: String) -> String:
	var p: Dictionary = ensure_parts(robot)[k]
	return String(p.get("was", p["tier"]))


## Fix it where it's at: a worn part back to full at its tier (junk stays junk), a lost one
## replaced with a stock part.
static func patch(robot: Dictionary, k: String) -> void:
	var p: Dictionary = ensure_parts(robot)[k]
	if float(p["hp"]) <= 0.0:
		# a lost part comes back stock - or junk, if junk is what he had (never a step up)
		p["tier"] = "Junk" if original_tier(robot, k) == "Junk" else "Stock"
		p.erase("spare")
		p.erase("was")
	p["hp"] = TIER_HP.get(String(p["tier"]), 100)


## Fix it to what he had: a lost or junk-spared part back at its original tier, like new.
static func restore(robot: Dictionary, k: String) -> void:
	var p: Dictionary = ensure_parts(robot)[k]
	var t := original_tier(robot, k)
	p["tier"] = t
	p.erase("spare")
	p.erase("was")
	p["hp"] = TIER_HP.get(t, 100)


## A repair is a fix where it's at (see patch): it never turns junk into stock - that is an
## upgrade, bought as one.
static func repair(robot: Dictionary, k: String) -> void:
	patch(robot, k)


## Overall, less what missing and junk parts cost him - what a coach looks at when choosing a sub.
static func effective_overall(robot: Dictionary) -> float:
	var o := float(overall(robot))
	var cost := {"head": 30.0, "core": 60.0, "larm": 14.0, "rarm": 14.0, "lleg": 25.0, "rleg": 25.0}
	for k in PARTS:
		if part_lost(robot, k):
			o -= float(cost[k])
		elif part_junk(robot, k):
			o -= 4.0
	return o


## His overall as he would be: "healthy" (every lost part replaced with a new Stock one),
## "junk" (junk spares on the lost parts) or "now" (as he is). Missing and junk parts count.
static func overall_if(robot: Dictionary, state := "now") -> int:
	var r: Dictionary = robot.duplicate(true)
	for k in lost_parts(r):
		if state == "healthy":
			patch(r, k)       # as a fix leaves him: stock (junk if junk is what he had)
		elif state == "stock":
			ensure_parts(r)[k] = {"tier": "Stock", "hp": TIER_HP["Stock"]}
		elif state == "restore":
			restore(r, k)     # back as he was
		elif state == "junk":
			bolt_on_junk(r, k)
	return maxi(int(roundf(effective_overall(r))), 1)


## How he would rate playing `group`: his core ratings and that position's skills - a skill he
## was never built for counts as 35 - less what missing and junk parts cost him.
static func overall_at(robot: Dictionary, group: String) -> int:
	if String(robot.get("group", "")) == group:
		return overall_if(robot, "now")
	var ks: Array = CORE + (SKILLS.get(group, []) as Array)
	var own := keys(robot)
	var w: Dictionary = VALUE_W.get(group, {})
	var s := 0.0
	var tw := 0.0
	for k in ks:
		# his own qualities measured against what that position needs (a corner is quick but
		# nowhere near strong enough for the line), weighted as that position weighs them; a
		# skill he was never built for counts as 35
		var wk := float(w.get(k, 1.0))
		s += wk * ((eff(robot, k) - mean_for(group, k) + BASE) if own.has(k) else 35.0 + bonus(robot, k))
		tw += wk
	var o := s / maxf(tw, 0.001)
	return int(roundf(o - (float(overall(robot)) - effective_overall(robot))))


## What missing and junk parts do to his body (after his ratings are applied).
static func apply_parts(robot: Dictionary, b: Dictionary) -> Dictionary:
	if not robot.has("parts"):
		return b
	var legs_lost := int(part_lost(robot, "lleg")) + int(part_lost(robot, "rleg"))
	var legs_junk := int(part_junk(robot, "lleg")) + int(part_junk(robot, "rleg"))
	var arms_lost := int(part_lost(robot, "larm")) + int(part_lost(robot, "rarm"))
	var arms_junk := int(part_junk(robot, "larm")) + int(part_junk(robot, "rarm"))
	var leg_f: float = [1.0, 0.45, 0.2][legs_lost] * pow(0.94, legs_junk)
	b["speed"] = float(b["speed"]) * leg_f
	b["accel"] = float(b["accel"]) * leg_f
	b["agility"] = maxf(float(b["agility"]) - 0.25 * legs_lost - 0.05 * legs_junk, 0.05)
	b["hands"] = clampf(float(b["hands"]) * float([1.0, 0.55, 0.05][arms_lost]) - 0.05 * arms_junk, 0.02, 0.99)
	b["tackle"] = clampf(float(b["tackle"]) * float([1.0, 0.6, 0.1][arms_lost]) - 0.04 * arms_junk, 0.02, 1.1)
	b["arm"] = float(b.get("arm", PlaySim.QB_ARM)) * float([1.0, 0.65, 0.1][arms_lost])
	b["acc"] = float(b.get("acc", PlaySim.QB_ACC)) * float([1.0, 0.6, 0.1][arms_lost])
	b["one_arm"] = arms_lost > 0
	if part_lost(robot, "head"):
		b["iq"] = 0.25
	elif part_junk(robot, "head"):
		b["iq"] = float(b.get("iq", 1.0)) * 0.8
	if part_lost(robot, "core"):
		b["power"] = float(b["power"]) * 0.3
		b["speed"] = float(b["speed"]) * 0.5
	elif part_junk(robot, "core"):
		b["power"] = maxf(float(b["power"]) - 0.08, 0.05)
		b["tough"] = float(b.get("tough", 0.0)) - 0.3
	return b



## His armour: how well he stands up to hits - his toughness, with what his core adds.
static func armour(robot: Dictionary) -> int:
	return int(roundf(eff(robot, "toughness")))


## Condition of all his parts together: [now, most].
static func condition(robot: Dictionary) -> Array:
	var now := 0.0
	var most := 0.0
	for k in PARTS:
		var pt: Dictionary = ensure_parts(robot)[k]
		now += maxf(float(pt["hp"]), 0.0)
		most += float(TIER_HP.get(String(pt["tier"]), 100))
	return [int(now), int(most)]


## His parts by tier, short: "1 Junk, 4 Stock, 1 Mk II".
static func tiers_text(robot: Dictionary, short := false) -> String:
	var counts := {}
	for k in PARTS:
		var tier := "lost" if part_lost(robot, k) else String(ensure_parts(robot)[k]["tier"])
		counts[tier] = int(counts.get(tier, 0)) + 1
	var out: Array = []
	for tier in ["lost"] + TIERS:
		if counts.has(tier):
			var nm: String = {"lost": "GONE", "Junk": "J", "Stock": "S", "Mk II": "M2", "Mk III": "M3", "Prototype": "P"}[tier] if short else tier
			out.append(("%s%d" % [nm, counts[tier]]) if short else ("%d %s" % [counts[tier], nm]))
	return (" " if short else ", ").join(out)
