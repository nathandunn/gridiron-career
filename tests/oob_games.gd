extends SceneTree
## Full games: how do plays end (why), and how many end near the sideline.
func _init() -> void:
	Library.ensure()
	var c := {}
	var n := 0
	for sd in int(OS.get_environment("G") if OS.get_environment("G") != "" else "4"):
		var g := Batch.play_game(Team.build(0, "Balanced"), Team.build(1, "Balanced"), 300.0, 11 + sd)
		for e in g.log:
			if e.get("kind", "") != "play":
				continue
			n += 1
			var k := String(e.get("off", "")) if String(e.get("off", "")) in ["Punt", "Kickoff", "Field goal", "Extra point"] else "scrim"
			k += "/" + String(e.get("why", ""))
			c[k] = int(c.get(k, 0)) + 1
	var ks := c.keys()
	ks.sort()
	for k in ks:
		print("%-30s %d" % [k, c[k]])
	print("plays ", n)
	quit()
