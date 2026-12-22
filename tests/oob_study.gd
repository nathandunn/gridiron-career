extends SceneTree
## How do plays end? Share out of bounds, by run / pass / scramble, and the average gain of each.
const Side := preload("res://tests/_ls_side.gd")

func _init() -> void:
	Library.ensure()
	PlaySim.K["wear"] = 0.0
	var n := int(OS.get_environment("N")) if OS.get_environment("N") != "" else 600
	var offs: Array = Library.plays_for("offense")
	var defs: Array = Library.plays_for("defense")
	var rng := RandomNumberGenerator.new()
	rng.seed = 7
	var off := Side.side(0, "average", "average", rng)
	var dfn := Side.side(1, "average", "average", rng)
	var tally := {}
	var yds := {}
	var tot := {}
	var tfl := 0
	for i in n:
		var s := PlaySim.new()
		var r := RandomNumberGenerator.new()
		r.seed = rng.randi()
		var op: Play = Library.play(offs[rng.randi() % offs.size()])
		s.setup(off, dfn, op, Library.play(defs[rng.randi() % defs.size()]),
			{"yl": 35.0, "down": 1, "to_go": 10.0, "ball_x": rng.randf_range(-8, 8), "quarter": 1, "clock": 600, "score_diff": 0}, r)
		var guard := 0
		var seen := {}
		while not s.over and guard < 3000:
			s.step()
			guard += 1
			for pp: PlaySim.P in s.players:
				if absf(pp.pos.x) > PlaySim.SIDELINE + 0.3 and not seen.has(pp):
					seen[pp] = true
					var gk := "OUT/" + ("o:" if pp.side == 0 else "d:") + pp.group + ("/carrier" if pp == s.carrier else "") + "/" + ("air" if s.ball_state == "air" else ("thrown" if s.thrown else "pre"))
					tally[gk] = int(tally.get(gk, 0)) + 1
					yds[gk] = 0.0
					tot["OUT"] = n
		var res: Dictionary = s.result
		var kind := "pass" if res["pass"] else ("sack" if res["sack"] else "run")
		if res.has("pass_yds"):
			kind = "catch"
		var why := String(res["why"])
		var key := kind + "/" + why
		tally[key] = int(tally.get(key, 0)) + 1
		yds[key] = float(yds.get(key, 0.0)) + (0.0 if res.get("incomplete", false) else float(res["y"]))
		tot[kind] = int(tot.get(kind, 0)) + 1
		var ex := absf(s.ball_pos.x) if why != "incomplete" else absf(float(s.stat.get("aim_x", s.ball_pos.x)))
		if why == "incomplete" and ex > PlaySim.SIDELINE - 2.0:
			var ak := "EDGEINC/" + ("away" if s.air.get("away", false) else "aimed")
			tally[ak] = int(tally.get(ak, 0)) + 1
			yds[ak] = 0.0
			tot["EDGEINC"] = 1
		var band := "edge<2" if ex > PlaySim.SIDELINE - 2.0 else ("edge2-5" if ex > PlaySim.SIDELINE - 5.0 else "mid")
		tally["X/" + kind + "/" + band] = int(tally.get("X/" + kind + "/" + band, 0)) + 1
		yds["X/" + kind + "/" + band] = float(yds.get("X/" + kind + "/" + band, 0.0))
		tot["X"] = int(tot.get("X", 0)) + 1
		if why == "tackle" and (0.0 if res.get("incomplete", false) else float(res["y"])) < 0.0 and not res["sack"]:
			tfl += 1
	var keys := tally.keys()
	keys.sort()
	for k in keys:
		var kind := String(k).split("/")[0]
		print("%-22s %4d  %5.1f%% of %s   avg %+.1f" % [k, tally[k], 100.0 * tally[k] / tot[kind], kind, yds[k] / tally[k]])
	print("TFL ", tfl, " of ", n)
	quit()
