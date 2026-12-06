extends SceneTree
## Play one AI Competition league, headless (tools/league_runner.py runs this on the hub):
##   godot --headless --path . -s tools/league_run.gd -- --in=<league.json> --out=<results.json>
## The league is the save server's record of it (saves/server.py); the results are Comp.play_league's.
func _init() -> void:
	var args := {}
	for a in OS.get_cmdline_user_args():
		if a.begins_with("--") and a.contains("="):
			var kv := a.substr(2).split("=", true, 1)
			args[kv[0]] = kv[1]
	var src := String(args.get("in", ""))
	var lg: Variant = JSON.parse_string(FileAccess.get_file_as_string(src)) if src != "" else null
	if not (lg is Dictionary) or not (lg as Dictionary).has("seed"):
		printerr("league_run: can't read a league from '%s'" % src)
		quit(2)
		return
	var t0 := Time.get_ticks_msec()
	var res := Comp.play_league(lg)
	res["seconds"] = (Time.get_ticks_msec() - t0) / 1000.0
	var f := FileAccess.open(String(args.get("out", "")), FileAccess.WRITE)
	if f == null:
		printerr("league_run: can't write '%s'" % args.get("out", ""))
		quit(3)
		return
	f.store_string(JSON.stringify(res))
	f.close()
	print("league %s: champion %s (%.0f s)" % [String(lg.get("code", "?")), res["champion"], res["seconds"]])
	quit(0)
