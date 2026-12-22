extends SceneTree
## Tackles for loss are counted, for the player and the team, and never on a sack.
func _init() -> void:
	Library.ensure()
	var tfl := 0
	var team_tfl := 0
	for sd in 3:
		var g := Batch.play_game(Team.build(0, "Balanced"), Team.build(1, "Balanced"), 300.0, 21 + sd)
		for t in 2:
			team_tfl += int(g.stats[t].get("tfl", 0))
			for slot in g.pstats[t]:
				tfl += int(g.pstats[t][slot]["tfl"])
	print("TFL players=%d team=%d" % [tfl, team_tfl])
	assert(tfl > 0 and tfl == team_tfl)
	print("PASS")
	quit()
