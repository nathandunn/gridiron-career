extends SceneTree
## Gridiron Career's side of Arena (nathandunn/arena, README "Game contract"). Arena's runner calls:
##   godot --headless --path . -s tools/arena.gd -- check|computer|play --in=job.json --out=result.json
##   check:    is this entry playable, and what did it spend on the league's draft?
##   computer: a computer side - the league's draft, BUDGET spent with a leaning, its own coach and defense
##   play:     one game, seat 0 at home; a final can't end level
func _init() -> void:
	var kind := ""
	var args := {}
	for a in OS.get_cmdline_user_args():
		if a.begins_with("--") and a.contains("="):
			var kv := a.substr(2).split("=", true, 1)
			args[kv[0]] = kv[1]
		elif kind == "":
			kind = a
	var job: Variant = JSON.parse_string(FileAccess.get_file_as_string(String(args.get("in", ""))))
	if not (job is Dictionary):
		printerr("arena: can't read the job '%s'" % args.get("in", ""))
		quit(2)
		return
	var res := {}
	match kind:
		"check":
			res = _check(job)
		"computer":
			res = _computer(job)
		"play":
			res = _play(job)
		_:
			printerr("arena: no such command '%s'" % kind)
			quit(2)
			return
	if res.has("crash"):
		printerr("arena: ", res["crash"])
		quit(1)
		return
	var f := FileAccess.open(String(args.get("out", "")), FileAccess.WRITE)
	if f == null:
		printerr("arena: can't write '%s'" % args.get("out", ""))
		quit(3)
		return
	f.store_string(JSON.stringify(res))
	f.close()
	quit(0)


func _check(job: Dictionary) -> Dictionary:
	var e: Variant = job.get("entry", {})
	var club := Comp.club_from_entry(e, "entry")
	if club.is_empty():
		return {"ok": false, "spent": 0, "problems": ["the team couldn't be read"]}
	var budget := int(job.get("budget", Comp.BUDGET))
	var spent := Comp.spent(club, Comp.draft(int(job["seed"])))
	var problems: Array = []
	if spent > budget:
		problems.append("spent $%d on a $%d budget" % [spent, budget])
	return {"ok": true, "spent": spent, "problems": problems, "about": Career.schemes_text(club)}


func _computer(job: Dictionary) -> Dictionary:
	var seed_v := int(job["seed"])
	var i := int(job.get("args", {}).get("index", 0))
	var names := Comp.computer_names(seed_v)
	var name := String(names[i % names.size()]) + ("" if i < names.size() else " II")
	var rng := RandomNumberGenerator.new()
	rng.seed = seed_v * 31 + i
	var club := Comp.computer_club(seed_v, name, rng)
	return {"name": name, "entry": Comp.entry_of(club), "spent": int(club.get("spent", 0)),
		"about": "%s, buys for %s" % [Career.schemes_text(club), String(club.get("leaning", "")) if String(club.get("leaning", "")) != "" else "value"]}


func _play(job: Dictionary) -> Dictionary:
	var seats: Array = job.get("seats", [])
	var names: Array = job.get("names", ["Home", "Away"])
	if seats.size() != 2:
		return {"crash": "Gridiron plays two sides, not %d" % seats.size()}
	var home := Comp.club_from_entry(seats[0], String(names[0]))
	var away := Comp.club_from_entry(seats[1], String(names[1]))
	if home.is_empty() or away.is_empty():
		return {"crash": "a side couldn't be read"}
	var r := Comp.play_match(home, away, int(job.get("match_seed", 1)), bool(job.get("args", {}).get("final", false)))
	var sc: Array = r["scores"]
	var places := [1, 1] if sc[0] == sc[1] else ([1, 2] if sc[0] > sc[1] else [2, 1])
	var summary := "%s %d - %d %s" % [names[0], sc[0], sc[1], names[1]]
	if String(r["decided"]) != "":
		summary += " (%s)" % r["decided"]
	return {"scores": sc, "places": places, "summary": summary}
