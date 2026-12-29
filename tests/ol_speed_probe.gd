extends SceneTree
## Why do faster linemen do worse? Same plays, OL speed +15 vs plain: runs vs passes, sacks,
## and how far linemen are from their men / downfield.
const Side := preload("res://tests/_ls_side.gd")

func _situation(i: int) -> Dictionary:
	var r := RandomNumberGenerator.new()
	r.seed = 7919 * i + 13
	var down := 1 + r.randi() % 3
	var to_go: float = 10.0 if down == 1 else [2.0, 4.0, 7.0, 10.0, 14.0][r.randi() % 5]
	return {"yl": r.randf_range(15.0, 85.0), "down": down, "to_go": to_go, "ball_x": r.randf_range(-6.0, 6.0),
		"quarter": 1 + r.randi() % 4, "clock": 600, "score_diff": 0}


func _side_run(boost: int, n: int, offs: Array, defs: Array) -> Array:
	var rng := RandomNumberGenerator.new()
	rng.seed = 11
	var off := Side.side(0, "average", "average", rng)
	var dfn := Side.side(1, "average", "average", rng)
	for s in off["roster"]:
		var r: Dictionary = off["roster"][s]
		if String(r["group"]) == "OL":
			r["ratings"]["speed"] = int(r["ratings"]["speed"]) + boost
	var out: Array = []
	for i in n:
		var s := PlaySim.new()
		var r2 := RandomNumberGenerator.new()
		r2.seed = 100003 * i + 1
		var pr := RandomNumberGenerator.new()
		pr.seed = 31 * i + 5
		var op: Play = Library.play(offs[pr.randi() % offs.size()])
		var sit: Dictionary = _situation(i) if OS.get_environment("MIX") != "" else {"yl": 40.0, "down": 1, "to_go": 10.0, "ball_x": 0.0, "quarter": 1, "clock": 600, "score_diff": 0}
		s.setup(off, dfn, op, Library.play(defs[pr.randi() % defs.size()]), sit, r2)
		var eng_t := 0.0
		var ol_y := 0.0
		var steps := 0
		var unblocked := 0.0
		while not s.over and steps < 3000:
			s.step()
			steps += 1
			if s.t < 2.5:
				for p: PlaySim.P in s.off:
					if p.group == "OL":
						eng_t += (1.0 if p.engaged != null else 0.0)
						ol_y += p.pos.y
				for e: PlaySim.P in s.dfn:
					if e.group == "DL" and e.engaged == null and not e.down:
						unblocked += 1.0
		var res := s.result
		var inc: bool = res.get("incomplete", false)
		out.append({"kind": op.kind, "y": 0.0 if inc else float(res["y"]), "sack": 1.0 if res.get("sack", false) else 0.0,
			"to": 1.0 if String(res.get("turnover", "")) != "" else 0.0, "eng": eng_t, "oly": ol_y, "free_dl": unblocked})
	return out

func _init() -> void:
	Library.ensure()
	PlaySim.K["wear"] = 0.0
	var n := int(OS.get_environment("N")) if OS.get_environment("N") != "" else 400
	var offs: Array = Library.plays_for("offense")
	var defs: Array = Library.plays_for("defense")
	var a := _side_run(0, n, offs, defs)
	var b := _side_run(int(OS.get_environment("B")) if OS.get_environment("B") != "" else 15, n, offs, defs)
	for kind in ["run", "pass"]:
		var m := {}
		var c := 0
		for i in n:
			if a[i]["kind"] != kind:
				continue
			c += 1
			for k in ["y", "sack", "to", "eng", "oly", "free_dl"]:
				m[k] = float(m.get(k, 0.0)) + float(b[i][k]) - float(a[i][k])
				m[k + "_base"] = float(m.get(k + "_base", 0.0)) + float(a[i][k])
		var line := "%s (%d):" % [kind, c]
		for k in ["y", "sack", "to", "eng", "oly", "free_dl"]:
			line += "  %s %.2f (%+.3f)" % [k, m[k + "_base"] / c, m[k] / c]
		print(line)
	quit()
