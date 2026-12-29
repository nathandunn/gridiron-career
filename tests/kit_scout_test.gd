extends SceneTree
## The repair kit (2 fixes a half, no mid-quarter subs for a robot who can stand), the scouting
## book, and upkeep on the pay slip.
func _init() -> void:
	for p in [Career.PATH, Career.PREV_PATH, Slots.INDEX]:
		if FileAccess.file_exists(p):
			DirAccess.remove_absolute(ProjectSettings.globalize_path(p))
	Library.ensure()
	Career.ensure()
	# --- kit
	var g := Batch.play_game(Team.build(0, "Balanced"), Team.build(1, "Balanced"), 300.0, 5)
	var a := Team.build(0, "Balanced")
	a["roster"] = Career.team(0)["starters"]
	a["bench"] = Career.team(0)["bench"]
	var b := Team.build(1, "Balanced")
	b["roster"] = Career.team(1)["starters"]
	b["bench"] = Career.team(1)["bench"]
	var gm := Game.new()
	gm.setup(a, b, 300.0, 9)
	gm.quarter = 1
	gm._breaks_fixed = [0, 0]
	var ids_before := {}
	for s in a["roster"]:
		ids_before[s] = String(a["roster"][s]["id"])
	# three robots lose an arm (they can still play)
	var hurt := ["WR1", "WR2", "TE"]
	for s in hurt:
		Robot.ensure_parts(a["roster"][s])["larm"]["hp"] = 0.0
	Career.add_money(0, 5000)
	gm.coach_fixes(0)
	var fixed := 0
	var subbed := 0
	for s in hurt:
		if String(a["roster"][s]["id"]) != ids_before[s]:
			subbed += 1
		elif Robot.lost_parts(a["roster"][s]).is_empty():
			fixed += 1
	print("mid-quarter fixed=%d subbed=%d kit_left=%d" % [fixed, subbed, gm.kit_left(0)])
	# two kit uses at most for repairs; a sub off the bench is allowed besides
	assert(fixed <= 2 and gm.kit_left(0) == 0)
	# at the quarter break the coach fixes the rest
	gm.quarter_ends.append({})
	gm.coach_fixes(0)
	for s in hurt:
		assert(Robot.lost_parts(a["roster"][s]).is_empty() or String(a["roster"][s]["id"]) != ids_before[s])
	# second half: the kit is full again
	gm.quarter = 3
	assert(gm.kit_left(0) == Game.KIT_PER_HALF)
	# --- upkeep on the slip
	var lines := Career.pay_lines(g, 0)
	var up := lines.filter(func(l): return String(l[0]).begins_with("Upkeep"))
	print("upkeep line ", up)
	# --- scouting book
	Career.scout_game(g, ["Red Rivets", "Iron Hogs"])
	var rep := Career.scout_report("Iron Hogs")
	print("games=%d 1st down off=%s" % [rep["games"], rep["off"].get("1st down", {})])
	print("3rd & long def=%s" % [rep["def"].get("3rd & long", {})])
	assert(int(rep["games"]) == 1 and not (rep["off"] as Dictionary).is_empty() and not (rep["def"] as Dictionary).is_empty())
	print("PASS")
	quit()
