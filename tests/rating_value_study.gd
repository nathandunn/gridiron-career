extends SceneTree
## What each rating is worth at each position: +15 to that rating for every robot of the group on
## one side, paired seeds against a plain side; the change in value per play (yards, a turnover
## -45, a touchdown +7 more) from that side's point of view. Prints one line per group.
const Side := preload("res://tests/_ls_side.gd")
const BOOST := 15

func _value(res: Dictionary) -> float:
	var y := 0.0 if res.get("incomplete", false) else float(res["y"])
	if String(res.get("turnover", "")) != "":
		y -= 45.0
	if res.get("td", false):
		y += 7.0
	return y

func _run(boost_g: String, boost_k: String, n: int, offs: Array, defs: Array) -> float:
	var rng := RandomNumberGenerator.new()
	rng.seed = 11
	var off := Side.side(0, "average", "average", rng)
	var dfn := Side.side(1, "average", "average", rng)
	var on_off := boost_g in ["QB", "RB", "WR", "TE", "OL"]
	var tm: Dictionary = off if on_off else dfn
	if boost_g != "":
		for s in tm["roster"]:
			var r: Dictionary = tm["roster"][s]
			if String(r["group"]) == boost_g:
				r["ratings"][boost_k] = int(r["ratings"][boost_k]) + BOOST
	var tot := 0.0
	var pr := RandomNumberGenerator.new()
	pr.seed = 99
	for i in n:
		var s := PlaySim.new()
		var r2 := RandomNumberGenerator.new()
		r2.seed = 1000 + i
		s.setup(off, dfn, Library.play(offs[i % offs.size()]), Library.play(defs[(i * 7) % defs.size()]),
			{"yl": 35.0, "down": 1 + i % 3, "to_go": 10.0 if i % 3 != 2 else 4.0, "ball_x": 0.0, "quarter": 1, "clock": 600, "score_diff": 0}, r2)
		s.run_to_end()
		tot += _value(s.result)
	return tot / n

func _init() -> void:
	Library.ensure()
	PlaySim.K["wear"] = 0.0
	var n := int(OS.get_environment("N")) if OS.get_environment("N") != "" else 300
	var offs: Array = Library.plays_for("offense")
	var defs: Array = Library.plays_for("defense")
	var base := _run("", "", n, offs, defs)
	print("base %.2f" % base)
	var only := OS.get_environment("GROUPS")
	for g in ["QB", "RB", "WR", "TE", "OL", "DL", "LB", "CB", "S"]:
		if only != "" and not (g in only.split(",")):
			continue
		var parts: Array = []
		for k in Robot.CORE + (Robot.SKILLS[g] as Array):
			var v := _run(g, k, n, offs, defs)
			var d := (v - base) if g in ["QB", "RB", "WR", "TE", "OL"] else (base - v)
			parts.append("%s %+.2f" % [k, d])
		print("%-3s %s" % [g, "  ".join(parts)])
	quit()
