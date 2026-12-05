extends SceneTree
## Starred plays keep their text, deal back as the same play, and come off again.
func _init() -> void:
	Library.ensure()
	Career.loaded = false
	Career.data = {}
	Career.ensure()
	var rng := RandomNumberGenerator.new()
	rng.seed = 3
	var hand := PlayGen.hand(rng, "offense", 4, 10.0)
	var ok := Career.toggle_star("offense", hand[0]) and Career.toggle_star("offense", hand[1])
	ok = ok and Career.is_starred("offense", hand[0]["play"].name) and Career.starred("offense").size() == 2
	var back := Play.parse(String(Career.starred("offense")[0]["text"]))
	ok = ok and back.errors.is_empty() and back.name == hand[0]["play"].name and back.kind == hand[0]["play"].kind
	ok = ok and not Career.toggle_star("offense", hand[1]) and Career.starred("offense").size() == 1
	Career.set_stars_only("offense", true)
	ok = ok and Career.stars_only("offense") and not Career.stars_only("defense")
	print("star_test ", "OK" if ok else "FAIL")
	quit()
