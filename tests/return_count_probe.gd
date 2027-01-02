extends SceneTree
## Every punt and kick: how it ended, and whether the returns add up in the team and player stats.
func _init() -> void:
	for p in [Career.PATH, Career.PREV_PATH, Slots.INDEX]:
		if FileAccess.file_exists(p):
			DirAccess.remove_absolute(ProjectSettings.globalize_path(p))
	Library.ensure()
	Career.ensure()
	var ends := {}
	var team_pr := 0
	var team_kr := 0
	var pl_pr := 0
	var pl_kr := 0
	var punts := 0
	for sd in 4:
		var g := Batch.play_game(Team.build(0, "Balanced"), Team.build(1, "Balanced"), 300.0, 31 + sd)
		for t in 2:
			team_pr += int(g.stats[t].get("pr", 0))
			team_kr += int(g.stats[t].get("kr", 0))
			punts += int(g.stats[t].get("punts", 0))
			for s in g.pstats[t]:
				pl_pr += int(g.pstats[t][s].get("pr", 0))
				pl_kr += int(g.pstats[t][s].get("kr", 0))
		for t in 2:
			var st: Dictionary = g.stats[t]
			print("game %d team %d: punts %d  pr %d  kr %d  fc %d  tb %d  returns %d  kickoffs %s  punt_downed %s  punt_oob %s" % [sd, t, int(st.get("punts", 0)), int(st.get("pr", 0)), int(st.get("kr", 0)), int(st.get("fc", 0)), int(st.get("tb", 0)), int(st.get("returns", 0)), str(st.get("kickoffs", "-")), str(st.get("downed", "-")), str(st.get("punt_oob", "-"))])
		for e in g.log:
			if bool(e.get("return", false)) or String(e.get("off", "")) in ["Punt", "Kickoff"]:
				var k2 := String(e.get("off", "?")) + " / " + String(e.get("why", "?"))
				ends["LOG " + k2] = int(ends.get("LOG " + k2, 0)) + 1
			var tx := String(e.get("text", ""))
			if tx.contains("unt"):
				var k := tx.substr(0, 38)
				k = k.split(":")[0].split(",")[0]
				ends[k] = int(ends.get(k, 0)) + 1
	print("punts=%d  team PR=%d players PR=%d   team KR=%d players KR=%d" % [punts, team_pr, pl_pr, team_kr, pl_kr])
	var ks := ends.keys()
	ks.sort_custom(func(a, b): return ends[a] > ends[b])
	for k in ks.slice(0, 25):
		print("  %3d  %s" % [ends[k], k])
	quit()
