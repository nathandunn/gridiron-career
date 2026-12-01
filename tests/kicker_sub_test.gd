extends SceneTree
## A broken kicker can be replaced: by anyone off the bench (he kicks like an amateur), or by
## the punter doing both jobs; the man replaced goes to the bench.
func _init() -> void:
	Library.ensure()
	Career.loaded = false
	Career.data = {}
	Career.ensure()
	Career.new_season()
	var sp: Dictionary = Career.special(0)
	var bench: Array = Career.team(0)["bench"]
	var k0: Dictionary = sp["K"]
	var b0: Dictionary = bench[0]
	var n := bench.size()
	var ok := Career.swap_special(sp, bench, "K", String(b0["id"]))
	ok = ok and sp["K"] == b0 and bench.has(k0) and bench.size() == n
	ok = ok and Robot.kick_skill(b0, "leg") < Robot.kick_skill(k0, "leg")
	ok = ok and Career.swap_special(sp, bench, "K", "both") and sp["K"] == sp["P"] and bench.has(b0) and bench.size() == n + 1
	print("kicker_sub_test ", "OK" if ok else "FAIL")
	quit()
