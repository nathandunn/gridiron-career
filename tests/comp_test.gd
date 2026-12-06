extends SceneTree
## AI Competition: a league's draft is the same robots wherever it is drafted; the spend check
## counts buys; a league with two entries (one sent in broken) is made up to 8 by computer clubs,
## everyone plays everyone once, the top two play the final, and there is a champion.
##   godot --headless --path . -s tests/comp_test.gd
func _init() -> void:
	var seed_v := 424242
	var a := Comp.draft(seed_v)
	var b := Comp.draft(seed_v)
	var ra := Comp.robots(a)
	var rb := Comp.robots(b)
	assert(ra.size() == rb.size() and ra.size() > 20, "a full team")
	for i in ra.size():
		assert(String(ra[i]["id"]) == String(rb[i]["id"]), "same ids")
		assert(JSON.stringify(ra[i]["parts"]) == JSON.stringify(rb[i]["parts"]), "same parts")
		assert(JSON.stringify(ra[i]["ratings"]) == JSON.stringify(rb[i]["ratings"]), "same ratings")
	assert(Comp.spent(a, b) == 0, "nothing bought yet")
	# an entry that spends: the coach's buys on the draft
	var bought := Career.value_upgrades(a["starters"], a["special"], Comp.BUDGET)
	var counted := Comp.spent(a, b)
	print("bought $", bought, " counted $", counted)
	assert(counted == bought, "the spend check counts the buys")
	a["name"] = "Test Entry"
	var lg := {"code": "TEST01", "seed": seed_v, "entries": {
		"AAAA-AAAA-AAAA": {"team": "Test Entry", "at": 1, "entry": {"seed": seed_v, "coach": "Air Raid", "defense": "", "picks": {}, "team": a}},
		"BBBB-BBBB-BBBB": {"team": "Broken", "at": 2, "entry": {"seed": seed_v, "team": {"starters": {"QB": 5}}}}}}
	var t0 := Time.get_ticks_msec()
	var res := Comp.play_league(lg)
	print("league played in %.1f s" % ((Time.get_ticks_msec() - t0) / 1000.0))
	var table: Array = res["table"]
	assert(table.size() == Comp.SIZE, "made up to 8")
	assert((res["games"] as Array).size() == Comp.SIZE * (Comp.SIZE - 1) / 2, "everyone plays everyone once")
	var humans := 0
	var names := {}
	for row in table:
		humans += 1 if row["human"] else 0
		names[row["name"]] = true
		print("  %-22s %s  %d-%d-%d  %d-%d  spent $%d" % [row["name"], "you " if row["human"] else "cpu ", row["rec"]["w"], row["rec"]["l"], row["rec"]["t"], row["rec"]["pf"], row["rec"]["pa"], row["spent"]])
	assert(humans == 1, "the broken entry sits out")
	assert(names.size() == Comp.SIZE, "names are unique")
	assert((res["notes"] as Array).size() == 1, "and it is said so")
	assert(names.has(res["champion"]), "a champion from the league")
	var f: Dictionary = res["final"]
	assert(String(f["home"]) == String(table[0]["name"]) and String(f["away"]) == String(table[1]["name"]), "first plays second")
	print("final: %s %d - %d %s %s; champion %s" % [f["home"], f["sh"], f["sa"], f["away"], f["decided"], res["champion"]])
	print("OK")
	quit()
