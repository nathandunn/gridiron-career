extends SceneTree
## How much does the tight end do? On field, targeted, catches, run blocks engaged, pass pro.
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
	var c := {"plays": 0, "te_on": 0, "targets": 0, "te_target": 0, "te_catch": 0, "runs": 0, "te_runblock_eng": 0, "te_passblock": 0, "te_route": 0}
	for i in 600:
		var s := PlaySim.new()
		var r2 := RandomNumberGenerator.new()
		r2.seed = 100003 * i + 1
		var op: Play = Library.play(offs[i % offs.size()])
		s.setup(off, dfn, op, Library.play(defs[(i * 7) % defs.size()]), {"yl": 40.0, "down": 1, "to_go": 10.0, "ball_x": 0.0, "quarter": 1, "clock": 600, "score_diff": 0}, r2)
		var te: PlaySim.P = null
		for p: PlaySim.P in s.off:
			if p.group == "TE":
				te = p
		c["plays"] += 1
		var eng := false
		var miss_d := -1.0
		var lead := -1.0
		while not s.over:
			var was_air := s.ball_state == "air"
			var to_v: Vector2 = s.air.get("to", Vector2.ZERO) if was_air else Vector2.ZERO
			var tg0 := String(s.stat.get("target", ""))
			s.step()
			if te != null and te.engaged != null:
				eng = true
			if was_air and tg0 != "" and s.by_slot.has("o:" + tg0):
				var tp: PlaySim.P = s.by_slot["o:" + tg0]
				var gk := tp.group
				c[gk + "_airsteps"] = int(c.get(gk + "_airsteps", 0)) + 1
				c[gk + "_vfrac"] = float(c.get(gk + "_vfrac", 0.0)) + tp.vel.length() / maxf(tp.spd(), 0.1)
				if tp.engaged != null or tp.blockers.size() > 0:
					c[gk + "_held"] = int(c.get(gk + "_held", 0)) + 1
				c[gk + "_intent_" + tp.intent] = int(c.get(gk + "_intent_" + tp.intent, 0)) + 1
			if was_air and s.ball_state != "air" and tg0 != "" and s.by_slot.has("o:" + tg0) and miss_d < 0.0:
				miss_d = (s.by_slot["o:" + tg0] as PlaySim.P).pos.distance_to(to_v)
		if te == null:
			continue
		c["te_on"] += 1
		if te.route.size() > 0:
			c["te_route"] += 1
		elif op.kind == "pass":
			c["te_passblock"] += 1
		if op.kind == "run":
			c["runs"] += 1
			if eng:
				c["te_runblock_eng"] += 1
		if s.result.get("pass", false):
			c["targets"] += 1
			var tg := String(s.stat.get("target", ""))
			if tg != "" and s.by_slot.has("o:" + tg):
				var grp := String(s.by_slot["o:" + tg].group)
				c["t_" + grp] = int(c.get("t_" + grp, 0)) + 1
				var how := "pbu" if s.stat.has("pbu_by") else ("drop" if s.stat.get("drop", false) else ("int" if String(s.result.get("turnover", "")) == "int" else ("miss" if s.result.get("incomplete", false) else "")))
				if how != "":
					c[grp + "_" + how] = int(c.get(grp + "_" + how, 0)) + 1
				if miss_d >= 0.0:
					c[grp + "_missd"] = float(c.get(grp + "_missd", 0.0)) + miss_d
					c[grp + "_far"] = int(c.get(grp + "_far", 0)) + (1 if miss_d > PlaySim.REACH else 0)
				c[grp + "_defd"] = float(c.get(grp + "_defd", 0.0)) + minf(float(s.stat.get("def_d", 9.0)), 9.0)
				if not s.result.get("incomplete", false) and String(s.result.get("turnover", "")) == "":
					c["c_" + grp] = int(c.get("c_" + grp, 0)) + 1
					c["y_" + grp] = int(c.get("y_" + grp, 0)) + int(s.result["y"])
			if String(s.stat.get("target", "")) == te.slot:
				c["te_target"] += 1
				if not s.result.get("incomplete", false) and String(s.result.get("turnover", "")) == "":
					c["te_catch"] += 1
	print(c)
	quit()
