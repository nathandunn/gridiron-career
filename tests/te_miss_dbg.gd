extends SceneTree
const Side := preload("res://tests/_ls_side.gd")
func _init() -> void:
	Library.ensure()
	PlaySim.K["wear"] = 0.0
	var offs: Array = Library.plays_for("offense")
	var defs: Array = Library.plays_for("defense")
	var rng := RandomNumberGenerator.new()
	rng.seed = 11
	var off := Side.side(0, "average", "average", rng)
	var dfn := Side.side(1, "average", "average", rng)
	var shown := 0
	for i in 600:
		var s := PlaySim.new()
		var r2 := RandomNumberGenerator.new()
		r2.seed = 100003 * i + 1
		var op: Play = Library.play(offs[i % offs.size()])
		s.setup(off, dfn, op, Library.play(defs[(i * 7) % defs.size()]), {"yl": 40.0, "down": 1, "to_go": 10.0, "ball_x": 0.0, "quarter": 1, "clock": 600, "score_diff": 0}, r2)
		var info := {}
		while not s.over:
			var was_air := s.ball_state == "air"
			if was_air and info.is_empty():
				var tp: PlaySim.P = s.by_slot.get("o:" + String(s.stat.get("target", "")))
				if tp != null and tp.group == "TE":
					info = {"t": s.t, "pos": tp.pos, "vel": tp.vel, "to": s.air["to"], "T": float(s.air.get("T", 0.0)), "wp": tp.wp, "route": tp.route, "done": tp.route_done, "stop": tp.route_stop, "spd": tp.spd(), "te": tp}
			s.step()
			if was_air and s.ball_state != "air" and not info.is_empty() and not info.has("end"):
				var tp2: PlaySim.P = info["te"]
				info["end"] = tp2.pos
				info["t2"] = s.t
				info["wp2"] = tp2.wp
				info["intent2"] = tp2.intent
		if info.has("end") and (info["end"] as Vector2).distance_to(info["to"]) > PlaySim.REACH and shown < 8:
			shown += 1
			print("%s vs %s  throw t=%.2f air %.2fs  TE at %s vel %s spd %.1f  -> ball to %s ; TE ended %s (wp %d->%d of %d, done %s stop %s, intent %s)" % [op.name, s.def_play.name, info["t"], info["t2"] - info["t"], info["pos"], info["vel"], info["spd"], info["to"], info["end"], info["wp"], info["wp2"], (info["route"] as Array).size(), info["done"], info["stop"], info["intent2"]])
			print("    route: ", info["route"])
	quit()
