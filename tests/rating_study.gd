extends SceneTree
## The big rating study, play level. For every rating at every position: +BOOST to that rating
## for every robot of the group on one side, against plain average sides, on the same plays
## (same plays, same seeds) as the plain run, so each play gives a paired difference. Reports
## the mean difference and its standard error, in value per play (yards; a turnover -45; a
## touchdown +7 more) from the boosted side's point of view, plus the other measures (completion,
## sack, interception, turnover, touchdown, explosive-play rates, yards).
##
## Shardable: SHARD=i SHARDS=n runs cells i, i+n, ... (cell 0..). N plays per cell. One JSON
## line per cell on stdout, prefixed "CELL ".
const Side := preload("res://tests/_ls_side.gd")
const OFF_G := ["QB", "RB", "WR", "TE", "OL"]
const GROUPS := ["QB", "RB", "WR", "TE", "OL", "DL", "LB", "CB", "S"]

var boost := 15


func _measures(res: Dictionary) -> Dictionary:
	var inc: bool = res.get("incomplete", false)
	var y := 0.0 if inc else float(res["y"])
	var to := String(res.get("turnover", "")) != ""
	var v := y - (45.0 if to else 0.0) + (7.0 if res.get("td", false) else 0.0)
	var thrown: bool = res.get("pass", false)
	return {
		"value": v, "yards": y,
		"pass": 1.0 if thrown else 0.0,
		"complete": 1.0 if thrown and not inc and not to else 0.0,
		"sack": 1.0 if res.get("sack", false) else 0.0,
		"int": 1.0 if String(res.get("turnover", "")) == "int" else 0.0,
		"turnover": 1.0 if to else 0.0,
		"td": 1.0 if res.get("td", false) else 0.0,
		"explosive": 1.0 if y >= 15.0 else 0.0,
		"stuffed": 1.0 if not thrown and not res.get("sack", false) and y <= 0.0 else 0.0,
	}


func _situation(i: int) -> Dictionary:
	var r := RandomNumberGenerator.new()
	r.seed = 7919 * i + 13
	var down := 1 + r.randi() % 3
	var to_go: float = 10.0 if down == 1 else [2.0, 4.0, 7.0, 10.0, 14.0][r.randi() % 5]
	return {"yl": r.randf_range(15.0, 85.0), "down": down, "to_go": to_go, "ball_x": r.randf_range(-6.0, 6.0),
		"quarter": 1 + r.randi() % 4, "clock": 600, "score_diff": 0}


func _run(g: String, k: String, n: int, offs: Array, defs: Array, delta := 0) -> Array:
	var rng := RandomNumberGenerator.new()
	rng.seed = 11
	var off := Side.side(0, "average", "average", rng)
	var dfn := Side.side(1, "average", "average", rng)
	var shake := int(k.substr(1)) + 1 if g == "placebo" else 0
	if g != "" and g != "placebo":
		var tm: Dictionary = off if g in OFF_G else dfn
		for s in tm["roster"]:
			var r: Dictionary = tm["roster"][s]
			if String(r["group"]) == g:
				r["ratings"][k] = int(r["ratings"][k]) + delta
	var out: Array = []
	for i in n:
		var s := PlaySim.new()
		var r2 := RandomNumberGenerator.new()
		r2.seed = 100003 * i + 1
		for _s in shake:
			r2.randi()
		var pr := RandomNumberGenerator.new()
		pr.seed = 31 * i + 5
		s.setup(off, dfn, Library.play(offs[pr.randi() % offs.size()]), Library.play(defs[pr.randi() % defs.size()]), _situation(i), r2)
		s.run_to_end()
		out.append(_measures(s.result))
	return out


func _init() -> void:
	Library.ensure()
	PlaySim.K["wear"] = 0.0
	var env := func(k: String, d: String) -> String: return OS.get_environment(k) if OS.get_environment(k) != "" else d
	var n := int(env.call("N", "300"))
	var shard := int(env.call("SHARD", "0"))
	var shards := int(env.call("SHARDS", "1"))
	boost = int(env.call("BOOST", "15"))
	var offs: Array = Library.plays_for("offense")
	var defs: Array = Library.plays_for("defense")
	var cells: Array = []
	for g in GROUPS:
		for k in Robot.CORE + (Robot.SKILLS[g] as Array):
			cells.append([g, k])
	var only := String(env.call("ONLY", ""))
	if only != "":
		cells = cells.filter(func(c): return (String(c[0]) + ":" + String(c[1])) in only.split(","))
	var mine: Array = []
	for ci in cells.size():
		if ci % shards == shard:
			mine.append(cells[ci])
	if mine.is_empty():
		quit()
		return
	var t0 := Time.get_ticks_msec()
	# each rating +boost and -boost on the same plays: half the difference is the effect of
	# +boost, and no plain run's luck comes into it (both sides of the comparison are moved)
	for cell in mine:
		var g := String(cell[0])
		var k := String(cell[1])
		if g == "placebo":
			continue
		var up := _run(g, k, n, offs, defs, boost)
		var dn := _run(g, k, n, offs, defs, -boost)
		var sign := 1.0 if g in OFF_G else -1.0
		var rec := {"group": g, "rating": k, "n": n, "boost": boost, "design": "plus_minus"}
		for m in up[0]:
			var sum := 0.0
			var sum2 := 0.0
			for i in n:
				var d := sign * (float(up[i][m]) - float(dn[i][m])) * 0.5
				sum += d
				sum2 += d * d
			var mean := sum / n
			var sd := sqrt(maxf(sum2 / n - mean * mean, 0.0))
			rec[m] = mean
			rec[m + "_se"] = sd / sqrt(float(n))
		print("CELL " + JSON.stringify(rec))
	print("SHARD %d done in %ds" % [shard, (Time.get_ticks_msec() - t0) / 1000])
	quit()
