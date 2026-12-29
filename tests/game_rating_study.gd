extends SceneTree
## The game-level rating study: what a rating is worth on the scoreboard. For each rating in
## CELLS, whole games (5-minute quarters, wear on) with that rating +BOOST for every robot of the
## group on one side, and again -BOOST, same seeds; half the difference in the margin (and in
## wins) is the worth of +BOOST. Plain average sides otherwise.
##
## Shardable by game: SHARD=i SHARDS=n plays games i, i+n, ... of N for every cell. Prints one
## "PART " JSON line per cell with sums (n, sum, sum of squares) to add up across shards.
const Side := preload("res://tests/_ls_side.gd")
const CELLS := [
	["QB", "iq"], ["QB", "accuracy"], ["QB", "arm"],
	["RB", "speed"], ["RB", "elusiveness"],
	["WR", "speed"], ["WR", "hands"], ["WR", "routes"],
	["TE", "hands"], ["TE", "blocking"],
	["OL", "blocking"], ["OL", "strength"], ["OL", "speed"],
	["DL", "tackling"], ["DL", "rush"], ["DL", "strength"],
	["LB", "tackling"], ["LB", "speed"],
	["CB", "speed"], ["CB", "coverage"],
	["S", "speed"], ["S", "coverage"],
]


func _side(index: int, g: String, k: String, delta: int) -> Dictionary:
	var rng := RandomNumberGenerator.new()
	rng.seed = 11 + index
	var tm := Side.side(index, "average", "average", rng)
	if g != "":
		for s in tm["roster"]:
			var r: Dictionary = tm["roster"][s]
			if String(r["group"]) == g:
				r["ratings"][k] = int(r["ratings"][k]) + delta
	return tm


func _game(g: String, k: String, delta: int, seed_v: int) -> Dictionary:
	var gm := Batch.play_game(_side(0, g, k, delta), _side(1, "", "", 0), 300.0, seed_v)
	var m := float(gm.score[0] - gm.score[1])
	return {"margin": m, "win": 1.0 if m > 0 else (0.5 if m == 0 else 0.0), "pf": float(gm.score[0]), "pa": float(gm.score[1])}


func _init() -> void:
	Library.ensure()
	var env := func(key: String, d: String) -> String: return OS.get_environment(key) if OS.get_environment(key) != "" else d
	var n := int(env.call("N", "20"))
	var shard := int(env.call("SHARD", "0"))
	var shards := int(env.call("SHARDS", "1"))
	var boost := int(env.call("BOOST", "15"))
	var t0 := Time.get_ticks_msec()
	for cell in CELLS:
		var g := String(cell[0])
		var k := String(cell[1])
		var acc := {"group": g, "rating": k, "boost": boost, "n": 0}
		for i in range(shard, n, shards):
			var up := _game(g, k, boost, 9000 + i)
			var dn := _game(g, k, -boost, 9000 + i)
			acc["n"] = int(acc["n"]) + 1
			for m in up:
				var d := (float(up[m]) - float(dn[m])) * 0.5
				acc[m] = float(acc.get(m, 0.0)) + d
				acc[m + "_sq"] = float(acc.get(m + "_sq", 0.0)) + d * d
		print("PART " + JSON.stringify(acc))
	print("SHARD %d done in %ds" % [shard, (Time.get_ticks_msec() - t0) / 1000])
	quit()
