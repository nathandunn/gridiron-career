extends SceneTree
## How a rival coach looks after a broken running back, rich and broke.
func _init() -> void:
	for purse in [1000, 0]:
		var hurt_plays := 0
		var total_plays := 0
		var lines := {}
		for s in 12:
			DirAccess.remove_absolute(ProjectSettings.globalize_path(Career.PATH))
			Career.loaded = false
			Career.ensure()
			Career.add_money(1, purse - Career.money(1))
			var red := Team.build(0, "Balanced")
			var blue := Team.build(1, "Ground and Pound")
			blue["roster"] = (blue["roster"] as Dictionary).duplicate(true)
			blue["bench"] = (blue.get("bench", []) as Array).duplicate(true)
			var g := Game.new()
			g.setup(red, blue, 300.0, 50 + s)
			var guard := 0
			while not g.over and guard < 400:
				guard += 1
				var snap := g.next_snap()
				if snap["kind"] != "play":
					continue
				var sim := g.make_sim()
				sim.run_to_end()
				g.finish(sim)
				for t in 2:
					for ln in g.coach_fixes(t):
						if t == 1 and (" RB" in ln or "at RB" in ln):
							pass
				if g.poss == 1:
					total_plays += 1
					var rb: Dictionary = g.teams[1]["roster"]["RB"]
					if not Robot.lost_parts(rb).is_empty():
						hurt_plays += 1
						var why := "%s kit%d $%d" % [",".join(Robot.lost_parts(rb)), g.kit_left(1), Career.money(1)]
						lines[why] = int(lines.get(why, 0)) + 1
		print("purse %d: rival RB missing parts on %d of %d of its snaps" % [purse, hurt_plays, total_plays])
		for k in lines.keys().slice(0, 14):
			print("   ", k, " x", lines[k])
	print("bench RBs: ", Career.team(1)["bench"].filter(func(b): return String(b["group"]) == "RB").size())
	quit()
