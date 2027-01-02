extends SceneTree
## A replay runs exactly the play it replays: same yards, same ending, same carrier, same final
## spots - and the real robots are not touched by it.
const Side := preload("res://tests/_ls_side.gd")
func _init() -> void:
	Library.ensure()
	var rng := RandomNumberGenerator.new()
	rng.seed = 11
	var g := Game.new()
	g.setup(Side.side(0, "average", "average", rng), Side.side(1, "average", "average", rng), 300.0, 77)
	var same := 0
	var diff := 0
	var plays := 0
	while not g.over and plays < 150:
		var snap := g.next_snap({"coach_off": true, "coach_def": true})
		if snap["kind"] != "play":
			continue
		var s := g.make_sim()
		s.run_to_end()
		var before := JSON.stringify(g.teams[0]["roster"])
		var r := g.replay_sim()
		r.run_to_end()
		assert(JSON.stringify(g.teams[0]["roster"]) == before, "the replay touched the real robots")
		var a := [s.result.get("y"), s.result.get("why"), s.result.get("td", false), s.result.get("turnover", ""), s.ball_pos.snapped(Vector2(0.01, 0.01)), s.t]
		var b := [r.result.get("y"), r.result.get("why"), r.result.get("td", false), r.result.get("turnover", ""), r.ball_pos.snapped(Vector2(0.01, 0.01)), r.t]
		if a == b:
			same += 1
		else:
			diff += 1
			if diff <= 3:
				print("DIFF ", a, " vs ", b)
		Batch._fold_tally(g, s)
		g.finish(s)
		g.coach_fixes(0)
		g.coach_fixes(1)
		plays += 1
	print("REPLAY same=%d diff=%d" % [same, diff])
	assert(diff == 0)
	print("PASS")
	quit()
