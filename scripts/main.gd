extends Node3D
## Entry point. In a browser: the stadium, the HUD and a game to watch. Headless:
##   godot --headless --path . -- --sim=20 --red=Balanced --blue="Air Raid" [--q=360] [--seed=1]
##   godot --headless --path . -- --lint=ai/01-qb-pocket-passer.ai
##   godot --headless --path . -- --plays=200 --red=... (per-call yards, no game clock)

var view: FieldView
var hud: Hud
var cam: BroadcastCam
var game: Game
var sim: PlaySim
var sfx: Sfx
var announcer: Announcer
var sound_mode := 0
var _slowmo := 0.0           # real seconds of slow motion left (a part just came off)          # 0 sound and voice, 1 sound only, 2 muted
var red_coach := "Balanced"
var blue_coach := "Air Raid"
var coaches := ["Balanced", "Air Raid"]
var defenses := ["", ""]                 # each side's defensive scheme ("" = its coach's own defense)
var picks := [{}, {}]
var calling := ["pick", "coach"]   # Red: you pick from a hand of new plays; Blue: its coach
var _choice := {}                  # the person's picks for the coming snap
const HAND := 8   # how each side picks plays: coach / random / generated
var qlen := 300.0
var speed := 2.0           # the default pace: twice real time (Nathan: real time dragged)
const SPEED_BASE := 1.0       # "1x" is real time: a play takes on screen what it takes off the game clock
var paused := false
var _acc := 0.0
var _between := 0.0
var _phase := "idle"          # idle / presnap / live / after / kick / over
var _snap_info := {}
var _batch_left := 0
var _batch_games: Array = []
var _batch_seed := 0


func _ready() -> void:
	var args := _parse_args(OS.get_cmdline_user_args())
	Library.ensure()
	if args.has("k"):
		for kv in String(args["k"]).split(",", false):
			var pr := kv.split(":")
			PlaySim.K[pr[0]] = float(pr[1])
	if args.has("lint"):
		_lint(String(args["lint"]))
		return
	red_coach = String(args.get("red", red_coach))
	blue_coach = String(args.get("blue", blue_coach))
	coaches = [red_coach, blue_coach]
	qlen = float(args.get("q", qlen))
	for t in 2:
		var key: String = ["red", "blue"][t]
		if args.has(key + "call"):
			# --redcall=random | generated | coach
			calling[t] = String(args[key + "call"])
		if args.has(key + "picks"):
			# --redpicks=QB:Scrambler,WR:Burner
			for kv in String(args[key + "picks"]).split(",", false):
				var pr := kv.split(":")
				if pr.size() == 2:
					picks[t][pr[0].to_upper()] = pr[1].replace("_", " ")
	if args.has("sim") or args.has("plays") or DisplayServer.get_name() == "headless":
		_headless(args)
		return
	_build_ui()
	if args.has("speed"):
		set_speed(float(args["speed"]))
	for t in 2:
		var key: String = ["red", "blue"][t]
		if args.has(key + "call"):
			calling[t] = String(args[key + "call"])
	if args.has("redcall") or args.has("bluecall"):
		new_game()
	if args.has("perf"):
		# --perf=SECONDS: print the node and object counts and the frame rate every 10 s, then quit
		var secs := float(args["perf"])
		await get_tree().create_timer(1.0).timeout
		# --perfpick: you call the plays (the picker opens every snap; --autopick picks)
		calling = ["pick", "coach"] if args.has("perfpick") else ["coach", "coach"]
		if args.has("speed"):
			set_speed(float(args["speed"]))
		hud.close_overlay(false)
		new_game(args.has("perfpick"))
		var t0 := Time.get_ticks_msec()
		while (Time.get_ticks_msec() - t0) / 1000.0 < secs:
			await get_tree().create_timer(10.0).timeout
			if args.has("perfshot"):
				get_viewport().get_texture().get_image().save_png(String(args["perfshot"]))
			print("PERF t=%d nodes=%d objects=%d orphans=%d fps=%d draws=%d drives=%d mem=%.1fMB worst_frame=%dms snaps=%d" % [(Time.get_ticks_msec() - t0) / 1000,
				Performance.get_monitor(Performance.OBJECT_NODE_COUNT), Performance.get_monitor(Performance.OBJECT_COUNT),
				Performance.get_monitor(Performance.OBJECT_ORPHAN_NODE_COUNT), Engine.get_frames_per_second(),
				Performance.get_monitor(Performance.RENDER_TOTAL_DRAW_CALLS_IN_FRAME), game.drives.size() if game != null else -1,
				Performance.get_monitor(Performance.MEMORY_STATIC) / 1048576.0, int(_worst_frame * 1000.0), game.log.size() if game != null else -1])
			_worst_frame = 0.0
			var pt: Array = []
			for k in _phase_time:
				pt.append("%s %.0fs/%d" % [k, _phase_time[k], int(_phase_enter.get(k, 0))])
			print("  time in: " + ", ".join(pt))
			print("  saves=%d (%.0f KB each, %d ms total)" % [Career.save_count, Career.save_bytes / 1024.0 / maxf(Career.save_count, 1), Career.save_usec / 1000])
			print("  phase=%s overlay=%s paused=%s wait=%.2f title=%s" % [_phase, hud.any_overlay(), paused, _wait, hud._trail if "_trail" in hud else ""])
		get_tree().quit()
		return
	if args.has("swipetest"):
		await get_tree().create_timer(3.0).timeout
		_swipe_test()
		return
	if args.has("shot"):
		# --shot=out.png --at=6 [--panel=teams|editor|log] : a screenshot for checking the look
		# --on=tackle,big_hit : instead, the first of those moments after --at (shot --after later)
		var at := float(args.get("at", "6"))
		if args.has("view"):
			cam.set_view(String(args["view"]))
		if args.has("speed"):
			set_speed(float(args["speed"]))
		if args.has("hurt"):
			# test hook: wear down some robots on both sides to see the warnings
			var i := 0
			if String(args["hurt"]) == "k":       # just the kicker and punter
				for sl in Career.special(0):
					for k in Robot.PARTS:
						Career.special(0)[sl]["parts"][k]["hp"] = 10
			for t in (0 if String(args["hurt"]) == "k" else 2):
				for sl in Career.team(t)["starters"]:
					var rb: Dictionary = Career.team(t)["starters"][sl]
					var f := 0.3 if i % 3 == 0 else (0.05 if i % 3 == 1 else 1.0)
					for k in Robot.PARTS:
						rb["parts"][k]["hp"] = int(float(Robot.TIER_HP[String(rb["parts"][k]["tier"])]) * f)
					i += 1
		if args.has("stars"):
			# test hook: some robots upgraded to see the stars
			var j := 0
			for t in 2:
				for sl in Career.team(t)["starters"]:
					var rb2: Dictionary = Career.team(t)["starters"][sl]
					var tier := "Mk II" if j % 3 == 0 else ("Mk III" if j % 3 == 1 else "Stock")
					for k in Robot.PARTS:
						rb2["parts"][k] = {"tier": tier, "hp": Robot.TIER_HP[tier]}
					j += 1
		if args.has("wear"):
			PlaySim.K["wear"] = float(args["wear"])   # more breakage, to see it sooner
		await get_tree().create_timer(at).timeout
		if args.has("on"):
			var kinds := String(args["on"]).split(",")
			var hit := [false]
			view.moment.connect(func(a: Dictionary): if String(a["kind"]) in kinds: hit[0] = true)
			var waited := 0.0
			while not hit[0] and waited < 240.0:
				await get_tree().process_frame
				waited += get_process_delta_time()
			if args.has("speed"):
				set_speed(1.0)
		match String(args.get("panel", "")):
			"teams": hud.open_teams()
			"editor": hud.open_editor("ai", String(args.get("name", "")))
			"coach": hud.open_editor("coach")
			"play": hud.open_editor("play")
			"log": hud.open_log()
			"batch": run_batch(int(args.get("n", "3")))
			"toast": hud.toast(String(args.get("text", "TURNOVER ON DOWNS\nBlue ball")).replace("|", "\n"), 5.0)
			"stats": hud._stats_tab = String(args.get("tab", "team")); hud.show_stats(game, "live")
			"qbreak": hud.show_stats(game, "quarter", {"q": 2})
			"roster": hud.open_roster(0)
			"plan": hud._open_plan(0, true, String(args.get("focus", "db")), func(): hud.open_roster(0))
			"closepick": hud.close_overlay()
			"lineup":
				# every position side by side, for checking how they look
				hud.close_overlay(false)
				hud.visible = false
				var groups := ["QB", "RB", "WR", "TE", "OL", "DL", "LB", "CB", "S"]
				for i in groups.size():
					for t in [int(args.get("team", "0"))]:
						var parts := {}
						if i == 2:
							parts = {"larm": {"tier": "Mk III", "hp": 180}, "rleg": {"tier": "Junk", "hp": 50}, "head": {"tier": "Prototype", "hp": 240}}
						var rb: Dictionary = view.build_robot(groups[i], t, 10 + i, parts)
						view.add_child(rb["root"])
						(rb["root"] as Node3D).position = Vector3((i - 4) * 2.0, 0, 30.0)
						(rb["root"] as Node3D).rotation.y = PI * 0.82
				var c3 := Camera3D.new()
				view.add_child(c3)
				c3.position = Vector3(0, 3.0, 20.5)
				c3.fov = 55
				c3.look_at(Vector3(0, 1.2, 31.0))
				c3.current = true
			"kickoff": new_game(true)
			"menu": show_menu()
			"audible":
				# the audible screen, with a made-up computer check shown on it
				hud.close_overlay(false)
				game.kick_due = {}
				game.return_due = {}
				calling = ["pick", "coach"]
				game.teams[0]["calling"] = "pick"
				game.teams[1]["calling"] = "coach"
				game.poss = 0
				var snap0 := game.next_snap({"off": PlayGen.hand(game.rng, "offense", 1, 10.0)[0]})
				snap0["audibles"] = [{"team": 1, "side": "defense", "from": "Cover 2", "to": "Cover 0 Blitz", "why": "a pass look"}]
				_aud_ready = _offer_audible(snap0) or true
				_aud_snap = snap0
				_start_snap(snap0)
				if String(args.get("show", "panel")) in ["panel", "all"]:
					audible_pressed()
				if String(args.get("show", "panel")) == "all":
					audible_all()
			"nav3":
				# Teams -> Roster -> a robot: the trail and the Back labels
				hud.open_teams()
				for step in ["Roster, swaps and upgrades", "#"]:
					await get_tree().create_timer(0.4).timeout
					var hit: Button = null
					var st2: Array = [hud]
					while not st2.is_empty() and hit == null:
						var nd2: Node = st2.pop_back()
						if nd2 is Button and (nd2 as Button).text.begins_with(step) and (step != "#" or (nd2 as Button).text.find("OVR") >= 0):
							hit = nd2
						st2.append_array(nd2.get_children())
					if hit != null:
						hit.pressed.emit()
			"navtest":
				hud.open_roster(0)
				await get_tree().create_timer(0.5).timeout
				var row: Button = null
				var stack: Array = [hud]
				while not stack.is_empty() and row == null:
					var nd: Node = stack.pop_back()
					if nd is Button and (nd as Button).text.begins_with("#") and (nd as Button).text.find("OVR") >= 0:
						row = nd
					stack.append_array(nd.get_children())
				row.pressed.emit()
				await get_tree().create_timer(0.5).timeout
				hud.close_overlay()
				await get_tree().create_timer(0.5).timeout
			"defpick":
				hud.close_overlay(false)
				game.kick_due = {}
				game.return_due = {}
				game.poss = 1
				_open_picker("defense")
			"offpick":
				hud.close_overlay(false)
				game.kick_due = {}
				game.return_due = {}
				game.poss = 0
				_open_picker("offense")
				if args.has("pause"):       # pausing over the picker: it hides and says PAUSED
					set_paused(true)
			"next": next_game()
			"punt":
				hud.close_overlay(false)
				game.kick_due = {}
				game.return_due = {}
				for tt in 2:
					game.teams[tt]["calling"] = "coach"
				game.teams[game.poss]["calling"] = "pick"
				game.down = 4
				game.yl = 30.0
				game.to_go = 8.0
				_choice = {"kick": "punt"}
				_phase = "after"
				_next()
			"punt":
				# a punt under way: --kind=punt/coffin/pooch, --yl sets the line
				hud.close_overlay(false)
				game.kick_due = {}
				game.return_due = {}
				for tt in 2:
					game.teams[tt]["calling"] = "coach"
				game.down = 4
				game.yl = float(args.get("yl", 50.0))
				game.to_go = 8.0
				_choice = {"kick": String(args.get("kind", "coffin"))}
				game.teams[game.poss]["calling"] = "pick"
				_phase = "after"
				_next()
			"fg":
				hud.close_overlay(false)
				game.kick_due = {}
				game.return_due = {}
				for tt in 2:
					game.teams[tt]["calling"] = "coach"
				game.teams[game.poss]["calling"] = "pick"
				game.down = 4
				game.yl = float(args.get("yl", 70.0))
				game.to_go = 6.0
				_choice = {"kick": "field_goal"}
				_phase = "after"
				_next()
			"squib", "onside":
				# a ground kick under way: --at lands mid-bounce
				hud.close_overlay(false)
				for tt in 2:
					game.teams[tt]["calling"] = "coach"
				game.return_due = {}
				game._kickoff(0)
				_choice = {"kickoff": String(args["panel"])}
				_phase = "after"
				_next()
			"kickpick":
				game.kick_due = {"receiver": 1}
				_open_special("kickoff", 0)
			"retpick":
				game.return_due = {"kind": "kickoff", "catch": -2.0} if not args.has("punt") else {"kind": "punt", "catch": 22.0, "mode": "return"}
				game.poss = 0
				_open_special("return", 0)
			"lab":
				choose_mode("sim")
			"simrun":
				choose_mode("sim")
				run_sim()
			"fourth":
				game.down = 4
				game.to_go = 7.0
				game.yl = float(args.get("yl", game.yl))
				_open_picker("offense")
			"sim2end":
				sim_to_end()
				while _phase == "simend":
					await get_tree().create_timer(0.5).timeout
				await get_tree().create_timer(1.0).timeout
				if String(args.get("tab", "")) != "celebrate":
					hud._final_for = game
					hud._stats_tab = String(args.get("tab", "summary"))
					hud.show_stats(game, "final", {}, Callable())
			"skiptest":
				# Skip drive from an open play screen: one press, the drive plays out
				for i in 120:
					await get_tree().create_timer(0.25).timeout
					if _phase == "pregame":
						hud.close_overlay(false)
						new_game(true)
					if _phase == "special" and hud.any_overlay():
						pick_made(_special_kind, game.coach_kick() if _special_kind == "kickoff" else game.coach_return())
					if _phase == "picking" and hud.any_overlay():
						break
				var n0 := game.log.size()
				var p0 := game.poss
				var ph0 := _phase
				skip_drive()
				for i in 60:
					await get_tree().create_timer(0.5).timeout
					if game.poss != p0 or game.over:
						break
				await get_tree().create_timer(1.0).timeout
				print("SKIPTEST from=%s plays=%d poss_changed=%s phase=%s overlay=%s" % [ph0, game.log.size() - n0, game.poss != p0, _phase, hud.any_overlay()])
			"slots": hud.open_slots()
			"replay":
				for i in 160:
					await get_tree().create_timer(0.25).timeout
					if _phase == "pregame":
						hud.close_overlay(false)
						new_game(true)
					if not game.last_play.is_empty() and _phase in ["after", "picking", "special"] and game.plays_run >= 2:
						break
				print("REPLAYTEST can=%s phase=%s" % [can_replay(), _phase])
				replay_last()
				await get_tree().create_timer(float(args.get("mid", "1.0"))).timeout
				print("REPLAYTEST during phase=%s rsim_t=%.2f" % [_phase, _rsim.t if _rsim != null else -1.0])
				var pr0 := game.plays_run
				await get_tree().create_timer(10.0).timeout
				print("REPLAYTEST after phase=%s plays %d -> %d" % [_phase, pr0, game.plays_run])
			"uitime":
				# how long each screen takes to build (ms, mean of 5, each time a fresh build)
				for i in 120:
					await get_tree().create_timer(0.25).timeout
					if _phase == "pregame":
						hud.close_overlay(false)
						new_game(true)
					if _phase == "picking" and hud.any_overlay():
						break
				var side := "offense" if game.poss == 0 else "defense"
				var screens := {
					"play picker (all 24)": func(): Career.set_deal_mode(side, "all"); hud.open_picker(game, 0, side, _deal(side), game.coach_suggest(side == "offense", _hand)),
					"play picker (recommended 8)": func(): Career.set_deal_mode(side, "rec"); hud.open_picker(game, 0, side, _deal(side), game.coach_suggest(side == "offense", _hand)),
					"roster": func(): hud.open_roster(0),
					"robot page": func(): hud.open_robot(String(Career.team(0)["starters"]["QB"]["id"])),
					"week screen": func(): hud.open_next(),
					"teams/brains": func(): hud.open_teams(false),
					"box score": func(): hud.show_stats(game, "quarter", {"q": 1}),
					"menu": func(): hud.open_menu(),
					"settings": func(): hud.open_settings(),
					"save slots": func(): hud.open_slots(),
				}
				for nm in screens:
					var tot := 0
					var worst := 0
					for i in 5:
						var t0 := Time.get_ticks_usec()
						screens[nm].call()
						var dt := Time.get_ticks_usec() - t0
						await get_tree().process_frame
						tot += dt
						worst = maxi(worst, dt)
						await get_tree().process_frame
					print("UITIME %-28s mean %4d ms  worst %4d ms  nodes now %d" % [nm, tot / 5000, worst / 1000, Performance.get_monitor(Performance.OBJECT_NODE_COUNT)])
				for mode in ["all", "rec", "star"]:
					Career.set_deal_mode(side, mode)
					var t1 := Time.get_ticks_usec()
					for i in 5:
						_deal(side)
					print("UITIME deal a hand (%s)%s mean %4d ms" % [mode, " ".repeat(12 - mode.length()), (Time.get_ticks_usec() - t1) / 5000])
				var t2 := Time.get_ticks_usec()
				for i in 5:
					game.coach_suggest(side == "offense", _hand)
				print("UITIME coach's pick                 mean %4d ms" % [(Time.get_ticks_usec() - t2) / 5000])
				Career.set_deal_mode(side, "rec")
			"lockshot":
				for i in 120:
					await get_tree().create_timer(0.25).timeout
					if _phase == "pregame":
						hud.close_overlay(false)
						new_game(true)
					if _phase == "picking" and hud.any_overlay():
						break
				hud.open_roster(0)
			"locktest":
				# the roster mid-game is read-only; at the quarter break it opens up
				for i in 120:
					await get_tree().create_timer(0.25).timeout
					if _phase == "pregame":
						hud.close_overlay(false)
						new_game(true)
					if _phase == "picking" and hud.any_overlay():
						break
				var count := func() -> Array:
					await get_tree().process_frame
					await get_tree().process_frame
					var on := 0
					var off := 0
					var stack: Array = [hud]
					while not stack.is_empty():
						var nd: Node = stack.pop_back()
						if nd is BaseButton and (nd as Control).is_visible_in_tree():
							if (nd as BaseButton).disabled: off += 1
							else:
								on += 1
								if OS.get_environment("LOCKDBG") != "" and nd is Button and (nd as Button).text != "":
									print("  on: ", (nd as Button).text.replace("\n", " "))
						stack.append_array(nd.get_children())
					return [on, off]
				hud.open_roster(0)
				var mid: Array = await count.call()
				var rid := String(Career.team(0)["starters"]["QB"]["id"])
				hud.open_robot(rid)
				var rmid: Array = await count.call()
				_phase = "qbreak"
				hud.open_roster(0)
				var brk: Array = await count.call()
				print("LOCKTEST locked=%s roster mid on/off=%s robot mid=%s qbreak=%s" % [hud.roster_locked(), mid, rmid, brk])
			"simpause":
				# Sim to end, paused part way: it holds, and says so
				sim_to_end()
				await get_tree().create_timer(1.5).timeout
				set_paused(true)
				var q0 := game.log.size()
				await get_tree().create_timer(1.5).timeout
				print("SIMPAUSE held=%s" % (game.log.size() == q0))
			"fixtest":
				sim_to_end()
				while _phase == "simend":
					await get_tree().create_timer(0.5).timeout
				await get_tree().create_timer(1.0).timeout
				next_game()
				await get_tree().create_timer(1.0).timeout
				var found: Array = []
				var stack: Array = [hud]
				while not stack.is_empty():
					var nd: Node = stack.pop_back()
					if nd is Button and (nd as Button).text.begins_with("Fix $"):
						found.append(nd)
					stack.append_array(nd.get_children())
				print("FIXTEST buttons ", found.size(), " purse ", Career.money(0))
				if not found.is_empty():
					var b0: Button = found[found.size() - 1]
					print("FIXTEST pressing ", b0.text, " disabled ", b0.disabled)
					b0.pressed.emit()
					await get_tree().create_timer(0.5).timeout
					var n2 := 0
					stack = [hud]
					while not stack.is_empty():
						var nd2: Node = stack.pop_back()
						if nd2 is Button and (nd2 as Button).text.begins_with("Fix $") and not nd2.is_queued_for_deletion():
							n2 += 1
						stack.append_array(nd2.get_children())
					print("FIXTEST after: buttons ", n2, " purse ", Career.money(0))
			"injuries":
				Robot.ensure_parts(Career.roster(0)["QB"])["larm"]["hp"] = 0
				Robot.ensure_parts(Career.roster(0)["RB"])["lleg"]["hp"] = 0
				Robot.ensure_parts(Career.roster(0)["RB"])["head"]["hp"] = 0
				if args.has("kick"):
					Robot.ensure_parts(Career.special(0)["K"])["rleg"]["hp"] = 0
				hud.open_injuries(_broken_mine())
			"robotclick":
				# open a robot page from the roster, scroll down, tap a button: the page must stay put
				Career.add_money(0, 5000)
				var rr2: Dictionary = Career.roster(0)[String(args.get("slot", "WR1"))]
				hud.open_roster(0)
				await get_tree().create_timer(0.3).timeout
				hud.open_robot(String(rr2["id"]))
				hud._back = func(): hud.open_roster(0)
				await get_tree().create_timer(0.4).timeout
				hud._sc.scroll_vertical = int(args.get("scroll", 500))
				hud._sc._pos = float(hud._sc.scroll_vertical)
				await get_tree().create_timer(0.3).timeout
				var want := String(args.get("click", "Mk II")).replace("_", " ")
				var st3: Array = [hud._sc]
				var hit3: Button = null
				while not st3.is_empty() and hit3 == null:
					var nd3: Node = st3.pop_back()
					if nd3 is Button and (nd3 as Button).text.begins_with(want) and not (nd3 as Button).disabled:
						hit3 = nd3
					st3.append_array(nd3.get_children())
				print("scroll before ", hud._sc.scroll_vertical, " clicking ", hit3.text if hit3 else "none")
				if hit3 != null:
					hit3.pressed.emit()
				await get_tree().create_timer(0.4).timeout
				print("scroll after ", hud._sc.scroll_vertical)
				if args.has("dbgw"):
					var bx: Control = hud._sc.get_child(0)
					print("box min ", bx.get_combined_minimum_size().x, " scroll w ", hud._sc.size.x)
					for ch in bx.get_children():
						if (ch as Control).get_combined_minimum_size().x > 250:
							print("WIDE ", ch.get_class(), " ", (ch as Control).get_combined_minimum_size().x, " ", ch.get("text") if ch.get("text") != null else "")
							for c2 in ch.get_children():
								print("    ", c2.get_class(), " ", (c2 as Control).get_combined_minimum_size().x, " ", c2.get("text") if c2.get("text") != null else "")
			"robot":
				if args.has("plates"):
					var pr: Dictionary = Career.roster(0)["RB"]
					pr["armor"] = int(pr.get("armor", 0)) - 2
					pr["armor_off"] = 2
					Robot.reset_ratings(pr)
				var rr: Dictionary = Career.roster(0)[String(args.get("slot", "QB"))]
				if args.has("upall"):        # check: upgrades show in his overall and ratings
					Career.add_money(0, 50000)
					for _i in 4:
						for k in Robot.PARTS:
							Career.buy_upgrade(0, rr, k)
				hud.open_robot(String(rr["id"]))
			"brokenrobot":
				var qb: Dictionary = Career.roster(0)["QB"]
				Robot.ensure_parts(qb)["larm"]["hp"] = 0
				Robot.bolt_on_junk(qb, "rleg")
				Robot.ensure_parts(qb)["head"]["hp"] = 41
				library_changed()
				view.set_play(sim, game.poss, game.yl, game.to_go)
				hud.open_robot(String(qb["id"]))
			"bench": hud.open_robot(String(Career.team(0)["bench"][0]["id"]))
		await get_tree().create_timer(float(args.get("after", "0.6"))).timeout
		await RenderingServer.frame_post_draw
		get_viewport().get_texture().get_image().save_png(String(args["shot"]))
		get_tree().quit()


func _parse_args(list: PackedStringArray) -> Dictionary:
	var out := {}
	for a in list:
		if a.begins_with("--"):
			var kv := a.substr(2).split("=", true, 1)
			out[kv[0]] = kv[1] if kv.size() > 1 else "1"
	# the same keys on a web page's query string
	if OS.has_feature("web"):
		var q := str(JavaScriptBridge.eval("window.location.search", true))
		for part in q.trim_prefix("?").split("&", false):
			var kv := part.split("=", true, 1)
			out[kv[0].uri_decode()] = kv[1].uri_decode().replace("+", " ") if kv.size() > 1 else "1"
	return out


func _lint(path: String) -> void:
	var kind := "ai"
	if path.ends_with(".coach"):
		kind = "coach"
	elif path.ends_with(".play"):
		kind = "play"
	var errs := Library.lint(kind, FileAccess.get_file_as_string(path))
	if errs.is_empty():
		print("OK ", path)
	for e in errs:
		print("ERROR ", e)
	get_tree().quit(0 if errs.is_empty() else 1)


func _headless(args: Dictionary) -> void:
	var seed_v := int(args.get("seed", "1"))
	var red := Team.build(0, red_coach, picks[0], calling[0])
	var blue := Team.build(1, blue_coach, picks[1], calling[1])
	if args.has("plays"):
		_play_lab(red, blue, int(args["plays"]), seed_v, args)
		get_tree().quit()
		return
	var n := int(args.get("sim", "1"))
	var games: Array = []
	var t0 := Time.get_ticks_msec()
	for i in n:
		# swap who is Red every other game so neither coach always gets the opening kick
		var g := Batch.play_game(red, blue, qlen, seed_v * 1000 + i)
		games.append(g)
		if args.has("verbose"):
			for e in g.log:
				print("Q%d %s  %d-%d  %s" % [e["q"], _clock(e["clock"]), e["score"][0], e["score"][1], e["text"]])
		print("game %d: %s %d - %d %s (%d plays)" % [i + 1, red_coach, g.score[0], g.score[1], blue_coach, g.plays_run])
	if args.has("box"):
		var lg: Game = games[games.size() - 1]
		for q in lg.quarter_ends:
			print("end of Q%d: %d-%d  line %s" % [q["q"], q["score"][0], q["score"][1], q["line"]])
		for t in 2:
			print("== ", Team.NAMES[t])
			for slot in lg.pstats[t]:
				var d: Dictionary = lg.pstats[t][slot]
				var parts := []
				for k in Game.PSTAT_KEYS:
					if float(d[k]) != 0.0:
						parts.append("%s %s" % [k, str(snappedf(float(d[k]), 0.1))])
				print("  %-5s %s" % [slot, " ".join(parts)])
		var gen := 0
		for e in lg.log:
			if e.has("off_text") and gen < 1:
				print(e["off_text"])
				gen += 1
	var agg := Batch.aggregate(games)
	print("--- %d games, %.1fs" % [n, (Time.get_ticks_msec() - t0) / 1000.0])
	print("%s wins %d, %s wins %d, ties %d" % [red_coach, agg["wins"][0], blue_coach, agg["wins"][1], agg["ties"]])
	for t in 2:
		print("%-16s %s" % [[red_coach, blue_coach][t], Batch.line(agg, t)])
	if args.has("calls"):
		for t in 2:
			print("== %s calls" % [red_coach, blue_coach][t])
			var c: Dictionary = agg["calls"][t]
			for nm in c:
				print("  %-16s %4d  %.1f" % [nm, c[nm][0], float(c[nm][1]) / maxf(float(c[nm][0]), 1.0)])
	if args.has("rules"):
		for t in 2:
			var bt: Dictionary = agg["brain_tally"][t]
			for bn in bt:
				var b: Brain = Library.brain(bn)
				for ln in bt[bn]:
					print("  %s | %s | %d" % [bn, b.rule_text(int(ln)) if b != null else str(ln), bt[bn][ln]])
	get_tree().quit()


## Every offensive play against every defensive play, from the 25 on 1st and 10: what it gains.
func _play_lab(red: Dictionary, blue: Dictionary, n: int, seed_v: int, args: Dictionary) -> void:
	var offs: Array = Library.plays_for("offense")
	var defs: Array = Library.plays_for("defense")
	if args.has("off"):
		offs = [String(args["off"])]
	if args.has("def"):
		defs = [String(args["def"])]
	var rng := RandomNumberGenerator.new()
	rng.seed = seed_v
	var yl := float(args.get("yl", "25"))
	for on in offs:
		var row := "%-15s" % on
		var tot := 0.0
		var cnt := 0
		var outs := {}
		var all_g: Array = []
		for dn in defs:
			var sum := 0.0
			for i in n:
				var s := PlaySim.new()
				var r := RandomNumberGenerator.new()
				r.seed = rng.randi()
				s.setup(red, blue, Library.play(on), Library.play(dn), {"yl": yl, "down": 1, "to_go": 10.0, "ball_x": 0.0, "quarter": 1, "clock": 600, "score_diff": 0}, r)
				var res := {}
				if args.has("trace") and i == int(args.get("ti", "0")):
					var k := 0
					while not s.over and k < 600:
						s.step()
						k += 1
						if k % int(args.get("every", "9")) == 0:
							var parts := []
							for p in s.players:
								var near: bool = args["trace"] == "near" and s.carrier != null and p.pos.distance_to(s.carrier.pos) < 7.0
								if near or String(args["trace"]).split(",").has(p.slot) or args["trace"] == "all":
									parts.append("%s(%.1f,%.1f)%s%s%s" % [p.slot, p.pos.x, p.pos.y, "E" if p.engaged != null else "", "D" if p.down else "", ("[" + p.intent + "]") if p.intent != "assignment" else ""] + ("->" + p.block_target.slot if p.block_target != null else ""))
							print("t=%.1f ball=%s %s(%.1f,%.1f) | %s" % [s.t, s.ball_state, s.carrier.slot if s.carrier != null else "-", s.ball_pos.x, s.ball_pos.y, " ".join(parts)])
					res = s.result
				else:
					res = s.run_to_end()
				var gain := 0.0 if res["incomplete"] else float(res["y"])
				if res["turnover"] != "":
					gain = -25.0
				sum += gain
				all_g.append(gain)
				var w := String(res["why"]) + ("/" + String(res["turnover"]) if res["turnover"] != "" else "")
				if args.has("misses") and gain >= 20.0:
					var mi := 0
					for k in res["stat"]:
						if String(k).begins_with("missed:"):
							mi += int(res["stat"][k])
					w = "big, missed %d" % mi
				if args.has("tacklers") and gain < 0.0:
					w = "neg by " + String(res["stat"].get("tackler", "?")) + " t<%d" % int(ceil(res["t"]))
				outs[w] = int(outs.get(w, 0)) + 1
				if args.has("verbose") and i < int(args.get("vn", "2")):
					print(on, " v ", dn, ": ", res["why"], " ", snappedf(gain, 0.1), " ", " | ".join(res["events"].map(func(e): return "%.1f %s" % [e["t"], e["text"]])))
			row += " %6.1f" % (sum / n)
			tot += sum
			cnt += n
		all_g.sort()
		var big := all_g.filter(func(x): return x >= 20.0).size()
		var neg := all_g.filter(func(x): return x < 0.0).size()
		print(row, "   avg %.1f med %.1f  20+ %d%%  neg %d%%  " % [tot / cnt, all_g[all_g.size() / 2], 100 * big / cnt, 100 * neg / cnt], outs if args.has("outs") else "")
	print("columns: ", ", ".join(defs))


func _clock(c: float) -> String:
	var s := maxi(int(c), 0)
	return "%d:%02d" % [s / 60, s % 60]


## ---- watching a game -------------------------------------------------------------------------

const PRESNAP := 0.9
const AFTER := 1.4
const CELEBRATE := 4.0      # seconds of end-zone dancing after a score
var _wait := 0.0
var _skip_drive := false
var _batch_team := -1
var stop_at_quarters := true
var _seen_q := 0


var _env: Environment
var _sun: DirectionalLight3D
var _rim: DirectionalLight3D
const GFX_CFG := "user://settings.cfg"


## Phones (and tablets) start in battery saver: no shadows, no second light, no glow, no
## multisampling, the 3D drawn at a lower resolution, 30 frames a second. Each is a pass over
## every robot, every frame - what made phones run hot and then slow down as they throttled.
static func is_handheld() -> bool:
	return OS.has_feature("web_ios") or OS.has_feature("web_android") or OS.has_feature("mobile")


## Pay during the game (each touchdown, takeaway, big play... paid as it happens, with a coin
## alert) or all at the final whistle. A setting; during is the default.
## ---- game flow switches (kept on this device) ------------------------------------------------
## Audibles on demand: no 2-second window before every snap - the A button (and the A key) lights
##   up in the pre-snap moment, which lasts at least AUD_DEMAND real seconds so there's time to tap.
## Quick flow: at 2x or faster, the pauses after a play and before the snap go twice as fast.
const AUD_DEMAND := 1.0
var _flow := {}


func flow_on(key: String) -> bool:
	if OS.get_cmdline_user_args().has("--noflow"):
		return false          # test hook: the old flow, for timing against the new
	if _flow.is_empty():
		var cf := ConfigFile.new()
		cf.load(GFX_CFG)
		_flow = {"aud_demand": bool(cf.get_value("flow", "aud_demand", true)), "quick": bool(cf.get_value("flow", "quick", true))}
	return bool(_flow.get(key, true))


func set_flow(key: String, on: bool) -> void:
	flow_on(key)
	_flow[key] = on
	var cf := ConfigFile.new()
	cf.load(GFX_CFG)
	cf.set_value("flow", key, on)
	cf.save(GFX_CFG)


var _presnap_real := 0.0


func pay_live_on() -> bool:
	var cf := ConfigFile.new()
	if cf.load(GFX_CFG) == OK and cf.has_section_key("pay", "live"):
		return bool(cf.get_value("pay", "live"))
	return false      # default: the purse is paid after the game


func set_pay_live(on: bool) -> void:
	var cf := ConfigFile.new()
	cf.load(GFX_CFG)
	cf.set_value("pay", "live", on)
	cf.save(GFX_CFG)


func saver_on() -> bool:
	var cf := ConfigFile.new()
	if cf.load(GFX_CFG) == OK and cf.has_section_key("gfx", "saver"):
		return bool(cf.get_value("gfx", "saver"))
	return is_handheld()


func set_saver(on: bool) -> void:
	var cf := ConfigFile.new()
	cf.load(GFX_CFG)
	cf.set_value("gfx", "saver", on)
	cf.save(GFX_CFG)
	apply_graphics()


func apply_graphics() -> void:
	var on := saver_on()
	if _sun != null:
		_sun.shadow_enabled = not on
	if _rim != null:
		_rim.visible = not on
	if _env != null:
		_env.glow_enabled = not on
		_env.ambient_light_energy = 1.0 if on else 0.55      # make up for the missing rim light and glow
	if _sun != null:
		_sun.light_energy = 1.25 if on else 0.9
	var vp := get_viewport()
	vp.msaa_3d = Viewport.MSAA_DISABLED if on else Viewport.MSAA_2X
	# keep the 3D to about a million pixels however sharp the screen
	var px := vp.get_visible_rect().size.x * vp.get_visible_rect().size.y
	vp.scaling_3d_scale = clampf(sqrt(1.0e6 / maxf(px, 1.0)), 0.5, 1.0) if on else 1.0
	Engine.max_fps = 30 if on else 0
	FieldView.lite = on


func _build_ui() -> void:
	_scale_for_phone()
	var env := WorldEnvironment.new()
	var e := Environment.new()
	# night in a neon arena
	e.background_mode = Environment.BG_COLOR
	e.background_color = Color(0.02, 0.025, 0.05)
	e.ambient_light_source = Environment.AMBIENT_SOURCE_COLOR
	e.ambient_light_color = Color(0.6, 0.6, 0.65)
	e.ambient_light_energy = 0.55
	e.glow_enabled = true
	e.glow_intensity = 0.9
	e.glow_strength = 1.1
	e.glow_bloom = 0.08
	e.glow_hdr_threshold = 0.9
	e.glow_blend_mode = Environment.GLOW_BLEND_MODE_ADDITIVE
	e.fog_enabled = true
	e.fog_light_color = Color(0.05, 0.07, 0.14)
	e.fog_density = 0.004
	env.environment = e
	add_child(env)
	# the light towers: a cool key light and a magenta rim
	var sun := DirectionalLight3D.new()
	sun.rotation = Vector3(-1.05, 0.45, 0)
	sun.light_energy = 0.9
	sun.light_color = Color(0.85, 0.9, 1.0)
	# one shadow map, not four: the camera is high and the field is flat
	sun.directional_shadow_mode = DirectionalLight3D.SHADOW_ORTHOGONAL
	sun.directional_shadow_max_distance = 90.0
	sun.shadow_enabled = true
	add_child(sun)
	var rim := DirectionalLight3D.new()
	rim.rotation = Vector3(-0.6, PI + 0.6, 0)
	rim.light_energy = 0.35
	rim.light_color = Color(1.0, 0.35, 0.8)
	add_child(rim)
	_env = e
	_sun = sun
	_rim = rim
	apply_graphics()
	view = FieldView.new()
	add_child(view)
	cam = BroadcastCam.new()
	cam.field = view
	add_child(cam)
	var vp := get_viewport().get_visible_rect().size
	cam.set_view("Arcade")
	sfx = Sfx.new()
	add_child(sfx)
	announcer = Announcer.new()
	add_child(announcer)
	view.moment.connect(_on_moment)
	view.trash_talk.connect(func(t: int, slot: String, line: String, who: String): announcer.trash(t, slot, line, who))
	hud = Hud.new()
	add_child(hud)
	hud.setup(self)
	hud.mark_view(cam.view)
	announcer.hud = hud
	Career.ensure()      # the career's robots play in this game
	# a game starts with setting up your side (test runs that play themselves skip it)
	new_game(OS.get_cmdline_user_args().has("--autopick"))
	if not OS.get_cmdline_user_args().has("--autopick") and not OS.get_cmdline_user_args().has("--nomenu"):
		show_menu()
		if Career.wiped != "":
			hud.toast("NEW CAREER\n" + Career.wiped, 5.0)
			Career.wiped = ""
		if not Career.resume.is_empty():
			_resume_game()
		elif Career.interrupted:
			Career.interrupted = false
			_coaches_finish()


## Ironman: a game cut short (the page closed, the slot changed) isn't played again. The coaches
## play it out from kickoff and it counts - the result, the pay, the wear, the table.
func _coaches_finish() -> void:
	hud.close_overlay(false)
	new_game(true)
	var guard := 0
	while not game.over and guard < 2000:
		guard += 1
		var snap := game.next_snap({"coach_off": true, "coach_def": true})
		if snap["kind"] != "play":
			continue
		var s2 := game.make_sim()
		s2.run_to_end()
		Batch._fold_tally(game, s2)
		game.finish(s2)
		for t in 2:
			game.coach_fixes(t)
	_seen_q = game.quarter_ends.size()
	print("COACHES_FINISHED %s snaps=%d" % [game.score, guard])
	hud.toast("COACHES FINISHED IT\nYour last game was cut short, so the coaches played it out from kickoff. It counts.", 6.0)
	_phase = "after"
	_wait = 0.0
	_next()


## A phone's canvas is in device pixels: scale the 2D up so the text is readable.
func _scale_for_phone() -> void:
	if not OS.has_feature("web"):
		return
	var dpr := DisplayServer.screen_get_scale()
	var w := get_viewport().get_visible_rect().size.x
	if dpr > 1.2 and w / dpr >= 300.0:
		get_tree().root.content_scale_factor = dpr


## ---- replay of the last play --------------------------------------------------------------------
## The play is built again from its recipe (copies of the robots as they lined up, both calls,
## the situation and the dice) and run on the field once more. Nothing in the real game changes.
var _rsim: PlaySim
var _replay_prev := {}
var _replay_hold := 0.0


func can_replay() -> bool:
	return game != null and not game.last_play.is_empty() and _phase in ["after", "picking", "special", "over", "qbreak", "injury"]


func replay_last() -> void:
	if not can_replay():
		return
	_rsim = game.replay_sim()
	if _rsim == null:
		return
	_replay_prev = {"phase": _phase, "wait": _wait, "panel": reopen_panel(), "overlay": hud.any_overlay()}
	hud.close_overlay(false)
	var lp: Dictionary = game.last_play
	view.set_play(_rsim, int(lp["poss"]), float(lp["yl"]), float(lp["to_go"]))
	hud.show_board(false)
	var pend: Dictionary = lp["pending"]
	var nm := "%s vs %s" % [pend["off"].name, pend["def"].name] if pend.get("off") is Play and pend.get("def") is Play else ""
	hud.show_call("REPLAY  ·  " + nm)
	hud.toast("REPLAY", 1.2)
	_acc = 0.0
	_replay_hold = 1.0
	_phase = "replay"


func _end_replay() -> void:
	_rsim = null
	hud.show_call("")
	view.set_play(sim, game.poss, game.yl, game.to_go)
	view.alpha = 1.0
	hud.show_board(true)
	hud.show_state(game)
	_phase = String(_replay_prev.get("phase", "after"))
	_wait = float(_replay_prev.get("wait", 0.0))
	match _phase:
		"picking":
			# the same hand as before the replay (no fresh deal)
			hud.open_picker(game, _pick_team, _picking_side, _hand, _coach_hint)
		_:
			var back: Callable = _replay_prev.get("panel", Callable())
			if back.is_valid():
				back.call()
	_replay_prev = {}


## Where a box score opened from the control bar goes back to: the panel that was up, if any.
func reopen_panel() -> Callable:
	match _phase:
		"picking":
			return func(): _open_picker(_picking_side)
		"special":
			return func(): _open_special(_special_kind, _special_team)
		"injury":
			return func(): hud.open_injuries(_broken_mine())
	return Callable()


## A new game. With start false it waits on the set-up panel (coach, brains, play calling,
## your robots, the rival) until Kick off.
## The game in progress, saved so a reload picks it up here: at kickoff, at every score, change of
## possession and quarter, and when the page is hidden or closed.
var _last_cp_ms := -100000


func _checkpoint(force := true) -> void:
	if not Career.loaded or game == null or game.over or Career.sim_mode() or not Career.data.has("in_game"):
		return
	# at most one every 20 real seconds between quarter ends (each is a save, heavy on a phone)
	if not force and Time.get_ticks_msec() - _last_cp_ms < 20000:
		return
	_last_cp_ms = Time.get_ticks_msec()
	Career.checkpoint({"game": game.checkpoint(), "purse_start": game.get_meta("purse_start", [-1, -1]),
		"played_on": played_on.duplicate(), "calling": calling.duplicate(), "qlen": qlen})


func _notification(what: int) -> void:
	if what in [NOTIFICATION_APPLICATION_FOCUS_OUT, NOTIFICATION_APPLICATION_PAUSED, NOTIFICATION_WM_CLOSE_REQUEST, NOTIFICATION_WM_GO_BACK_REQUEST]:
		if game != null and _phase != "live":
			_checkpoint()


## Pick up a game cut short (the page closed, froze or was reloaded) from its last checkpoint.
func _resume_game() -> void:
	var st: Dictionary = Career.resume
	Career.resume = {}
	hud.close_overlay(false)
	calling = st.get("calling", calling)
	qlen = float(st.get("qlen", qlen))
	coaches[1] = Career.opponent_coach()
	defenses[1] = Career.opponent_defense()
	var mine := Career.my_schemes()
	coaches[0] = mine[0]
	defenses[0] = mine[1]
	picks[0] = Career.my_brains()
	game = Game.new()
	game.setup(Team.build(0, coaches[0], picks[0], calling[0], defenses[0]), Team.build(1, coaches[1], picks[1], calling[1], defenses[1]), qlen, randi())
	if not game.restore(String(st.get("game", ""))):
		# the checkpoint can't be read: the coaches play it out from kickoff instead
		var snap: Dictionary = Career.data["in_game"]
		snap.erase("resume")
		for k in snap:
			Career.data[k] = snap[k]
		Career.data.erase("in_game")
		_coaches_finish()
		return
	game.set_meta("purse_start", st.get("purse_start", [Career.money(0), Career.money(1)]))
	played_on = st.get("played_on", {})
	sim = null
	_skip_drive = false
	_choice = {}
	_seen_q = game.quarter_ends.size()
	_broke_seen = game.broken.size()
	_broke_bench = {}
	view.set_play(null, game.poss, game.yl, game.to_go)
	hud.show_state(game)
	hud.show_call("")
	hud.show_result("")
	print("RESUMED q=%d clock=%s score=%s poss=%d yl=%.0f down=%d log=%d" % [game.quarter, game.clock_text(), game.score, game.poss, game.yl, game.down, game.log.size()])
	hud.toast("PICKED UP WHERE YOU LEFT OFF\nQ%d %s · %d-%d" % [game.quarter, game.clock_text(), game.score[0], game.score[1]], 4.0)
	_phase = "after"
	_wait = 0.6


func new_game(start := true) -> void:
	_broke_seen = 0
	_broke_bench = {}
	hud.slips = []
	hud.season_lines = []
	hud.game_stars = {}
	if view != null:
		view.clear_debris()
	if Career.loaded and not start and not Career.exhibition() and Career.season_over():
		Career.next_season()     # the season is done: the next one starts now, purses as they were (only the championship game pays)
	if Career.loaded:
		coaches[1] = Career.opponent_coach()     # this week's rival club (or the exhibition side)
		defenses[1] = Career.opponent_defense()
		var mine := Career.my_schemes()
		coaches[0] = mine[0]
		defenses[0] = mine[1]
		picks[0] = Career.my_brains()
		if start:
			Career.note_kickoff()
	game = Game.new()
	var seed_v := randi()
	game.setup(Team.build(0, coaches[0], picks[0], calling[0], defenses[0]), Team.build(1, coaches[1], picks[1], calling[1], defenses[1]), qlen, seed_v)
	if Career.loaded:
		game.set_meta("purse_start", [Career.money(0), Career.money(1)])    # for the pay card: started, earned, spent
		if start and not Career.sim_mode():
			Career.begin_game()      # a reload before the final whistle picks up from the last checkpoint
			_checkpoint.call_deferred()
	sim = null
	_skip_drive = false
	_seen_q = 0
	_choice = {}
	hud.show_call("")
	hud.show_result("Kick-off: %s receive" % Team.NAMES[game.poss])
	if not start:
		view.set_play(null, game.poss, game.yl, game.to_go)
		hud.show_state(game)
		_phase = "pregame"
		hud.open_teams(true)
		return
	hud.show_resume(false, "")
	_next()


func library_changed() -> void:
	# your brain picks are kept with the career (and so in its save slot and the cloud)
	if Career.loaded and picks[0] != Career.my_brains():
		Career.set_my_brains(picks[0])
	# new edits take effect from the next snap: rebuild the teams' brains
	if game == null:
		return
	for t in 2:
		var nt := Team.build(t, coaches[t], picks[t], calling[t], defenses[t])
		game.teams[t]["coach"] = nt["coach"]
		game.teams[t]["dcoach"] = nt["dcoach"]
		game.teams[t]["brains"] = nt["brains"]
		game.teams[t]["calling"] = nt["calling"]
		if nt.has("roster"):
			game.teams[t]["roster"] = nt["roster"]
			game.teams[t]["fair"] = nt["fair"]


func overlay_changed(open: bool) -> void:
	cam.input_blocked = open


var _picking_side := "offense"
var _hand: Array = []
var _coach_hint := {}
var _pick_team := 0


func _open_picker(side: String) -> void:
	_picking_side = side
	if _skip_drive and game.poss == _skip_poss:
		# still the same drive: the coach keeps calling it
		_phase = "picking"
		_skip_pick.call_deferred(side)
		return
	_skip_drive = false
	_phase = "picking"
	var hand := _deal(side)
	var team: int = game.poss if side == "offense" else 1 - game.poss
	var coach := game.coach_suggest(side == "offense", hand)
	_hand = hand
	_coach_hint = coach
	_pick_team = team
	hud.open_picker(game, team, side, hand, coach)
	if OS.get_cmdline_user_args().has("--autopick"):
		# test hook: pick for the person (a random card)
		var kind := "off" if side == "offense" else "def"
		(func(): pick_made(kind, hand[randi() % hand.size()])).call_deferred()


var _special_kind := ""
var _special_team := 0


func _open_special(kind: String, team: int) -> void:
	_special_kind = kind
	_special_team = team
	_skip_drive = false
	_phase = "special"
	var coach := game.coach_kick() if kind == "kickoff" else (game.coach_try() if kind == "try" else game.coach_return())
	hud.open_special(game, team, kind, coach)
	if OS.get_cmdline_user_args().has("--autopick"):
		(func(): pick_made(kind, coach)).call_deferred()


## From the picker: kind is "off" / "def" (value: a generated {text, play}), "kick" ("punt" /
## "field_goal"), or "coach_off" / "coach_def" (let the coach call this one).
## Before the snap, with time on the clock: the side the person calls may check out of its play
## once. The panel shows both calls and any check the other side made.
var _aud_snap := {}
var _aud_hand: Array = []
var _aud_side := ""
var _aud_team := -1
var _aud_ready := false
## How long (real seconds) the audible window stays up before the snap: 2 s (it was 1 s), the
## same at any game speed. Tap anywhere on the field to audible, or GO to snap it now.
const AUDIBLE_WINDOW := 2.0
var _aud_look := 0.0


## Is the person's side allowed an audible this snap (time on the clock, and they call plays)?
func _offer_audible(snap: Dictionary, force := false) -> bool:
	if (not audibles_on() and not force) or not game.has_time() or _skip_drive:
		return false
	var u := -1
	for t in 2:
		if String(game.teams[t].get("calling", "coach")) == "pick":
			u = t
	if u < 0:
		return false
	_aud_team = u
	_aud_side = "offense" if game.poss == u else "defense"
	_aud_snap = snap
	_aud_hand = []      # dealt only if the audible screen is opened (most snaps it isn't)
	return not OS.get_cmdline_user_args().has("--autopick")


var _last_snap := {}


## The A key: before the snap it stops the play and opens the audible screen (whether or not
## audibles are on); any other time it turns audibles on or off. True if it opened the screen.
func audible_key() -> bool:
	if _phase == "presnap" and not _last_snap.is_empty() and String(_last_snap.get("kind", "")) == "play" \
			and not _last_snap.has("return") and not _last_snap.has("fg"):
		if not _aud_ready:
			_aud_ready = _offer_audible(_last_snap, true)
		if _aud_ready:
			audible_pressed()
			return true
	return false


## The "Audible?" button during the pre-snap pause: stop and show the audible screen.
func audible_pressed() -> void:
	if _phase != "presnap" or not _aud_ready:
		return
	hud.show_audible_button(false)
	hud.audible_hint(false)
	_phase = "audible"
	_show_audible()


## GO in the audible window: no check, snap it now.
func audible_go() -> void:
	if _phase != "presnap":
		return
	_aud_look = 0.0
	_aud_ready = false
	hud.show_audible_button(false)


## The audible screen: the play-calling screen (same cards, grades, stars and filter), with
## your call and their look at the top and a big "keep it".
func _show_audible() -> void:
	if _aud_hand.is_empty():
		_aud_hand = _deal(_aud_side)
	hud.open_picker(game, _aud_team, _aud_side, _aud_hand, game.coach_suggest(_aud_side == "offense", _aud_hand), _aud_snap)


## Deal the audible hand again (the filter changed, or "deal new plays").
func audible_all() -> void:
	if _phase != "audible":
		return
	_aud_hand = _deal(_aud_side)
	hud.close_overlay(false)
	_show_audible()


## The person's answer: `card` to check into it, or {} to keep the call.
func audible_made(card: Dictionary) -> void:
	hud.show_resume(false, "")
	hud.close_overlay(false)
	_aud_ready = false
	if not card.is_empty():
		game.user_audible(_aud_team, _aud_side, card)
		_start_snap(game.pending)       # line up again in the new play
	else:
		_phase = "presnap"
		_wait = 0.4


func pick_made(kind: String, value: Variant) -> void:
	if _phase == "audible":
		# a card from the full hand on the audible screen: that's the check (a kick isn't one)
		audible_made(value if value is Dictionary else {})
		return
	hud.show_resume(false, "")
	_choice[kind] = value
	hud.close_overlay()
	_next()


## The hand to choose from, by the filter at the top of the play screen: new cards ("all"), the
## best-graded eight of a deal three times the size ("rec"), or your starred plays ("star",
## shuffled, up to a hand of them).
func _deal(side: String) -> Array:
	var mode := Career.deal_mode(side) if Career.loaded else "all"
	if mode == "star" and not Career.starred(side).is_empty():
		var pool: Array = Career.starred(side).duplicate()
		for i in range(pool.size() - 1, 0, -1):
			var j := game.rng.randi() % (i + 1)
			var tmp = pool[i]
			pool[i] = pool[j]
			pool[j] = tmp
		var out: Array = []
		for c in pool:
			var p := Play.parse(String(c.get("text", "")))
			if p.errors.is_empty():
				out.append({"text": String(c["text"]), "play": p})
			if out.size() >= HAND:
				break
		if not out.is_empty():
			return out
	if mode == "rec":
		var big := PlayGen.hand(game.rng, side, HAND * 3, game.to_go)
		var scored: Array = []
		for c in big:
			var gd := game.hand_grade(c["play"], side == "offense")
			scored.append([float(gd.get("p", 0.0)), c])
		scored.sort_custom(func(a, b): return a[0] > b[0])
		return scored.slice(0, HAND).map(func(x): return x[1])
	return PlayGen.hand(game.rng, side, HAND, game.to_go)


func redeal(side: String) -> void:
	if _phase == "audible":
		audible_all()
		return
	hud.close_overlay()
	_open_picker(side)


## Call out what just happened, big, in the middle of the screen.
## "#14 Ratchet Socketeer" for whoever plays `slot` for team t (the slot itself if nobody).
func _name(t: int, slot: String) -> String:
	if slot == "" or game == null:
		return slot
	var r: Dictionary = (game.teams[t].get("roster", {}) as Dictionary).get(slot, {})
	if r.is_empty():
		r = (game.teams[t].get("special", {}) as Dictionary).get(slot, {})
	return ("%s #%d %s" % [slot, int(r["number"]), r["name"]]) if not r.is_empty() else slot


func _announce(e: Dictionary, poss_before: int, score_before: Array) -> void:
	var r: Dictionary = sim.result
	var who: String = Team.NAMES[poss_before]
	var other: String = Team.NAMES[1 - poss_before]
	var st: Dictionary = r.get("stat", {})
	var scored: int = game.score[0] + game.score[1] - score_before[0] - score_before[1]
	var off := poss_before
	var dfn := 1 - poss_before
	# the man with the ball at the end, on whichever side he plays
	var ball_t := off if int(r.get("carrier_side", 0)) == 0 else dfn
	var ball := _name(ball_t, String(r.get("carrier", "")))
	var gain := int(round(float(e.get("gain", 0.0))))
	var yds := ("%d yards" % absi(gain)) if absi(gain) > 1 else ("%d yard" % absi(gain))
	var thrown := bool(r.get("pass", false)) and not bool(r.get("incomplete", false)) and String(r.get("carrier", "")) != "QB"
	# who brought him down (on the other side from the man with the ball), and who broke it up
	var tk := String(st.get("tackler_who", _name(1 - ball_t, String(st.get("tackler", ""))))) if st.has("tackler") and not r.get("sack", false) else ""
	var by := ("\ntackled by " + tk) if tk != "" else ""
	if r.has("fg"):
		var kick := _name(off, "K")
		if e.get("xp", false):
			hud.toast({"good": "EXTRA POINT GOOD\n" + kick, "blocked": "BLOCKED!\n" + kick}.get(String(r["fg"]), "EXTRA POINT NO GOOD\n" + kick), 1.8)
		else:
			var how := String(r.get("fg_how", ""))
			hud.toast({"good": "FIELD GOAL IS GOOD!\n" + kick, "blocked": "BLOCKED!\n%s%s" % [kick, (" · blocked by " + _name(dfn, String(st.get("fg_blocked_by", "")))) if st.has("fg_blocked_by") else ""]}.get(String(r["fg"]), "NO GOOD!\n%s · %s" % [kick, how]), 2.4)
		return
	if e.has("two"):
		hud.toast(("TWO-POINT TRY GOOD!\n" + ball) if bool(e["two"]) else "TWO-POINT TRY FAILS", 2.2)
		return
	if r.get("def_td", false):
		hud.toast("PICK SIX!\n%s · %s score" % [ball, other] if r.get("turnover", "") == "int" else "SCOOP AND SCORE!\n%s · %s score" % [ball, other], 2.4)
	elif r.get("safety", false):
		hud.toast("SAFETY!\n%s · 2 points %s" % [_name(dfn, String(st.get("tackler", ""))) if st.has("tackler") else "", other], 2.4)
	elif r.get("td", false) or scored >= 6:
		hud.toast("TOUCHDOWN!\n%s · %s%s" % [ball, yds, (" from " + _name(off, "QB")) if thrown else ""], 2.4)
	elif String(e.get("text", "")).begins_with("Touchback"):
		hud.toast("TOUCHBACK", 1.6)
	elif r.get("turnover", "") == "int":
		hud.toast("INTERCEPTED!\n%s · %s ball" % [ball, other], 2.2)
	elif r.get("turnover", "") == "fumble":
		var fum := (_name(off, String(st["fumbler"])) + " fumbles · ") if st.has("fumbler") else ""
		hud.toast("FUMBLE!\n%srecovered by %s · %s ball" % [fum, _name(dfn, String(st.get("fr_by", ""))) if st.has("fr_by") else "the defense", other], 2.2)
	elif String(e.get("down_event", "")) == "downs":
		hud.toast("TURNOVER ON DOWNS\n%s ball" % other, 2.2)
	elif r.get("sack", false):
		hud.toast("SACK!\n%s%s" % [_name(dfn, String(st.get("tackler", ""))) if st.has("tackler") else "", (" · " + yds + " lost") if gain < 0 else ""], 1.6)
	elif gain >= 20:
		# a big one gets the big banner (and the crowd), first down or not
		hud.toast("BIG PLAY! +%d\n%s%s%s%s" % [gain, ball, (" from " + _name(off, "QB")) if thrown else "",
			" · first down" if String(e.get("down_event", "")) == "first_down" else "", by], 2.2)
	elif String(e.get("down_event", "")) == "first_down":
		hud.toast(("FIRST DOWN!\n%s · %s%s" % [ball, yds, by]) if ball != "" else "FIRST DOWN!\n%s" % who, 1.6)
	elif bool(r.get("incomplete", false)) and not r.has("two"):
		# every play says who: the pass that fell, for whom, and who got a hand on it
		var tgt := String(st.get("target_who", _name(off, String(st.get("target", "")))))
		var pbu := String(st.get("pbu_who", _name(dfn, String(st.get("pbu_by", ""))))) if st.has("pbu_by") else ""
		var how := String(r.get("why", "incomplete"))
		hud.toast("%s\n%s%s" % ["BROKEN UP" if how == "broken up" else ("BATTED DOWN" if how == "batted down" else "INCOMPLETE"),
			("for " + tgt) if tgt != "" else "", (("\nby " if tgt != "" else "by ") + pbu) if pbu != "" else ""], 1.4)
	elif ball != "" and r.get("turnover", "") == "" and String(e.get("kind", "play")) == "play":
		# an ordinary gain or loss: the man with it and the man who stopped him
		var g_txt := ("GAIN OF %d" % gain) if gain > 0 else (("LOSS OF %d" % -gain) if gain < 0 else "NO GAIN")
		if e.get("return", false):
			g_txt = "FAIR CATCH" if String(e.get("why", "")) == "fair" else (("RETURN OF %d" % gain) if gain > 0 else "NO RETURN")
		hud.toast("%s\n%s%s" % [g_txt, ball, by], 1.3)
	var scorer_team := -1
	for t in 2:
		if game.score[t] > int(score_before[t]):
			scorer_team = t
	_call_result(e, r, who, other, scored, scorer_team, tk)


## The announcer's last word on the play, and the crowd.
func _call_result(e: Dictionary, r: Dictionary, who: String, other: String, scored: int, poss_scored := -1, tackler := "") -> void:
	if _skip_drive:
		return
	var gain := int(round(float(e.get("gain", 0.0))))
	var line := ""
	var big := true
	if r.get("def_td", false):
		line = "He's gone! %s take it back for six!" % other
	elif r.get("td", false) or scored >= 6:
		line = "TOUCHDOWN, %s!" % who
	elif r.get("safety", false):
		line = "Safety! Seven points for %s." % other
	elif r.get("turnover", "") != "":
		line = "Turnover! %s ball." % other
	elif String(e.get("down_event", "")) == "downs":
		line = "Stopped short! %s take over on downs." % other
	elif r.get("incomplete", false):
		line = "Incomplete."
		big = false
	else:
		line = ("Gain of %d." % gain) if gain > 0 else (("Loss of %d." % -gain) if gain < 0 else "No gain.")
		if tackler != "":
			line += " Brought down by %s." % tackler
		big = false
		if String(e.get("down_event", "")) == "first_down":
			line += " First down, %s!" % who
			big = true
	announcer.result(line, big)
	if scored >= 6:
		# the scorers dance in the end zone while the other side cries
		sfx.play("roar", -2.0)
		var spot: Vector2 = sim.carrier.pos if sim.carrier != null else sim.ball_pos
		var scorers: int = poss_scored if poss_scored >= 0 else game.poss
		view.celebrate(scorers, spot)
		_wait = CELEBRATE
	elif big or gain >= 12:
		sfx.play("roar", -9.0)


## Your robots missing a part that you haven't yet said to leave in: slot list.
var played_on := {}        # robot id -> parts signature you chose to play on with


var _broke_seen := 0
var _broke_bench := {}     # id -> true: bench robots who broke playing on special teams


## The robot at a slot of mine: a starter, the kicker / punter, or "B:<id>" for a bench robot.
func my_bot(slot: String) -> Dictionary:
	if slot.begins_with("B:"):
		for b in game.teams[0].get("bench", []):
			if String(b.get("id", "")) == slot.substr(2):
				return b
		return {}
	var ros: Dictionary = game.teams[0].get("roster", {})
	if ros.has(slot):
		return ros[slot]
	return (game.teams[0].get("special", {}) as Dictionary).get(slot, {})


## Everyone of mine with a part off - always my call what happens (nothing is put on for me).
func _broken_mine() -> Array:
	var out: Array = []
	if game == null or not game.teams[0].has("roster") or bool(game.teams[0].get("fair", false)):
		return out
	# a bench robot can break on special teams: note him, he gets the screen too
	while _broke_seen < game.broken.size():
		var b: Dictionary = game.broken[_broke_seen]
		_broke_seen += 1
		if int(b.get("team", -1)) == 0 and String(b.get("id", "")) != "":
			_broke_bench[String(b["id"])] = true
	var slots: Array = Play.OFFENSE_SLOTS + Play.DEFENSE_SLOTS + ["K", "P"]
	for id in _broke_bench.keys():
		if not my_bot("B:" + id).is_empty():
			slots.append("B:" + id)
		else:
			_broke_bench.erase(id)
	for s2 in slots:
		var r := my_bot(s2)
		if r.is_empty():
			continue
		var lost := Robot.lost_parts(r)
		if lost.is_empty():
			continue
		if String(played_on.get(String(r["id"]), "")) == ",".join(lost) and Robot.can_play(r):
			continue
		out.append(s2)
	return out


## From the injury panel.
func injury_choice(slot: String, what: String) -> void:
	var tm: Dictionary = game.teams[0]
	var r := my_bot(slot)
	# mid-quarter: a repair takes a use of the repair kit (a sub off the bench is always allowed)
	if what in ["junk", "stock", "restore", "buy"] and not game.kit_use(0):
		hud.open_injuries(_broken_mine())
		return
	if what.begins_with("sub:") and slot in ["K", "P"]:
		Career.swap_special(tm["special"], tm["bench"], slot, what.substr(4))
	elif what.begins_with("sub:"):
		Career.swap_any(tm["roster"], tm["bench"], slot, what.substr(4))
	hud.refresh_purse.call_deferred()
	match what:
		"junk":
			for k in Robot.lost_parts(r):
				Career.buy_junk(0, r, k)
		"emergency":
			for k in Robot.lost_parts(r):
				Career.buy_junk(0, r, k, true)
		"stock":
			for k in Robot.lost_parts(r):
				if not Career.buy_stock(0, r, k):
					Career.buy_junk(0, r, k)
		"restore":
			for k in Robot.lost_parts(r):
				if not Career.buy_restore(0, r, k):
					Career.buy_junk(0, r, k)
		"buy":
			for k in Robot.lost_parts(r):
				if not Career.buy_repair(0, r, k):
					Career.buy_junk(0, r, k)     # ran out of money part-way: junk for the rest, if he can pay
		"play_on":
			played_on[String(r["id"])] = ",".join(Robot.lost_parts(r))
	Career.save()
	if _broken_mine().is_empty():
		hud.close_overlay()
		_next()
	else:
		hud.open_injuries(_broken_mine())


## Keys: in the audible window A audibles, G (or Space / Enter) snaps it now; before any snap
## of yours A opens the audible screen; on a play screen 1-9 pick a card, Enter the coach's
## pick, K keeps the call (audible), D deals again.
func _key(k: Key) -> bool:
	if _phase == "replay":
		return false
	if k == KEY_R and can_replay():
		replay_last()
		return true
	if hud.pick_key(k):
		return true
	if _phase == "presnap" and not hud.any_overlay():
		if _aud_ready and _aud_look > 0.0:
			if k == KEY_A:
				audible_pressed()
				return true
			if k in [KEY_G, KEY_SPACE, KEY_ENTER, KEY_KP_ENTER]:
				audible_go()
				return true
		elif k == KEY_A:
			return audible_key()
	return false


## Tap a robot on the field (between plays, or paused) to open his page.
func _unhandled_input(event: InputEvent) -> void:
	if event is InputEventKey and (event as InputEventKey).pressed and not (event as InputEventKey).echo:
		if _key(event.keycode):
			get_viewport().set_input_as_handled()
		return
	if not (event is InputEventMouseButton) or not (event as InputEventMouseButton).pressed:
		return
	if (event as InputEventMouseButton).button_index != MOUSE_BUTTON_LEFT or hud.any_overlay() or sim == null:
		return
	if _phase == "live" and not paused:
		return
	var at := (event as InputEventMouseButton).position
	var cam3: Camera3D = get_viewport().get_camera_3d()
	var best: PlaySim.P = null
	var best_d := 36.0
	for p in sim.players:
		if p.robot.is_empty():
			continue
		var w := view.world(p.pos, 1.2)
		if cam3.is_position_behind(w):
			continue
		var d := cam3.unproject_position(w).distance_to(at)
		if d < best_d:
			best_d = d
			best = p
	if best != null:
		if not paused:
			toggle_pause()
		hud.open_robot(String(best.robot["id"]))
		get_viewport().set_input_as_handled()


## A moment of the play, heard and called.
func _on_moment(a: Dictionary) -> void:
	var sm: PlaySim = _rsim if _phase == "replay" and _rsim != null else sim
	if _skip_drive or sm == null:
		return
	if String(a["kind"]) == "part_off":
		# make it unmissable: a big callout and a moment of slow motion
		var v: PlaySim.P = sm.players[int(a["a"])]
		var part := String(a.get("part", ""))
		var who := _name(v.team, v.slot) if not v.robot.is_empty() else "%s %s" % [Team.NAMES[v.team], v.slot]
		var what := "powered down" if part == "core" else "loses his %s" % String(Robot.PART_LABEL.get(part, part)).to_lower()
		var ovr := ""
		if not v.robot.is_empty():
			ovr = " · OVR %d → %d" % [Robot.overall_if(v.robot, "healthy"), Robot.overall_if(v.robot, "now")]
		hud.toast("%s\n%s %s%s" % ["BROKEN! (replay)" if sm != sim else "BROKEN!", who, what, ovr], 2.4)
		_slowmo = 1.3
	sfx.on_action(String(a["kind"]))
	if sm == sim:
		announcer.on_action(a, sim)      # the replay runs quiet


## Whether you get the pre-snap Audible? button (kept with the career).
func audibles_on() -> bool:
	return bool(Career.data.get("opt_audibles", true)) if Career.loaded else _audibles_on


var _audibles_on := true


func audible_label() -> String:
	return "Audible: on" if audibles_on() else "Audible: off"


func toggle_audibles() -> String:
	var on := not audibles_on()
	_audibles_on = on
	if Career.loaded:
		Career.data["opt_audibles"] = on
		Career.save()
	if not on and _aud_ready:
		_aud_ready = false
		hud.show_audible_button(false)
	return audible_label()


## Sound and voice, voice off, or quiet. Returns the button's new label.
func next_sound() -> String:
	sound_mode = (sound_mode + 1) % 3
	sfx.on = sound_mode < 2
	announcer.voice = sound_mode == 0
	if sound_mode != 0:
		announcer.stop()
	return ["Sound: voice", "Sound: on", "Sound: off"][sound_mode]


func resume_after_break() -> void:
	hud.show_resume(false, "")
	if _phase == "qbreak":
		_next()


func toggle_pause() -> void:
	set_paused(not paused)


## Paused says so on the field. Pausing over a panel the game is waiting on hides it; playing
## on brings it back.
func set_paused(p: bool) -> void:
	paused = p
	hud.mark_paused(paused)
	if paused and _phase in WAITING and hud.any_overlay():
		hud.close_overlay(false)
	if not paused and _phase in WAITING and not hud.any_overlay():
		resume_panel()
	hud.show_paused(paused and not (_phase in WAITING))
	if _phase == "simend":
		hud.set_progress(_sim_line())


const WAITING := ["picking", "special", "qbreak", "injury", "pregame", "audible"]


func set_speed(s: float) -> void:
	speed = s
	hud.mark_speed(s)


func next_view() -> String:
	return cam.next_view()


## Skip drive: the coaches call the rest of this drive and it plays out at once; you're back
## for the next possession. From an open play screen it takes the coach's call there and then.
var _skip_poss := -1


func skip_drive() -> void:
	_skip_drive = true
	_skip_poss = game.poss if game != null else -1
	if paused:
		set_paused(false)
	match _phase:
		"picking":
			hud.close_overlay(false)
			_skip_pick(_picking_side)
		"audible":
			hud.close_overlay(false)
			audible_made({})
		"special":
			hud.close_overlay(false)
			var ck := game.coach_kick() if _special_kind == "kickoff" else (game.coach_try() if _special_kind == "try" else game.coach_return())
			pick_made(_special_kind, ck)


## While skipping: the coach's card from a fresh hand, without showing it.
func _skip_pick(side: String) -> void:
	var hand := _deal(side)
	var coach := game.coach_suggest(side == "offense", hand)
	var i := int(coach.get("index", 0))
	if String(coach.get("call", "")) in ["punt", "field_goal"]:
		pick_made("kick", String(coach["call"]))
		return
	pick_made("off" if side == "offense" else "def", hand[clampi(i, 0, hand.size() - 1)])


func _resume_label() -> String:
	match _phase:
		"picking":
			return "Call the %s play" % _picking_side
		"special":
			return "Call the kick" if _special_kind == "kickoff" else "Call the return"
		"qbreak":
			return "Continue to the next quarter"
		"injury":
			return "Fix broken robots"
		"pregame":
			return "Set up the game"
		"audible":
			return "Audible or keep the call"
	return ""


## The waiting panel, back again (from the Resume button).
func resume_panel() -> void:
	if paused:
		paused = false
		hud.mark_paused(false)
		hud.show_paused(false)
	match _phase:
		"picking":
			hud.open_picker(game, _pick_team, _picking_side, _hand, _coach_hint)
		"special":
			_open_special(_special_kind, _special_team)
		"qbreak":
			hud.show_stats(game, "quarter", game.quarter_ends[_seen_q - 1])
		"pregame":
			hud.open_teams(true)
		"audible":
			_show_audible()
		"injury":
			if _broken_mine().is_empty():
				_next()
			else:
				hud.open_injuries(_broken_mine())


## Play out the rest of the game at once: the coaches call every play and fix every broken
## robot; wear, money and stats count as in a played game. Ends on the final box score.
func sim_to_end() -> void:
	if game == null or game.over:
		return
	hud.close_overlay(false)
	hud.show_resume(false, "")
	hud.show_audible_button(false)
	_choice = {}
	# played out a few snaps a frame, so the score, the clock and the numbers tick along
	sim = null
	view.set_play(null, game.poss, game.yl, game.to_go)
	_sim_end = {"guard": 0, "t": 0.0, "log_n": game.log.size()}
	_phase = "simend"
	hud.show_board(true)        # the score and the running numbers stay up while it sims
	if paused:
		set_paused(false)


var _sim_end := {}


## One step of Sim to end: a couple of snaps, then the running numbers.
func _sim_end_step(delta: float) -> void:
	_sim_end["t"] = float(_sim_end["t"]) + delta
	if float(_sim_end["t"]) < 0.06:
		return
	_sim_end["t"] = 0.0
	for i in 2:
		if game.over or int(_sim_end["guard"]) >= 600:
			break
		_sim_end["guard"] = int(_sim_end["guard"]) + 1
		var snap := game.next_snap({"coach_off": true, "coach_def": true})
		if snap["kind"] != "play":
			continue
		var s2 := game.make_sim()
		s2.run_to_end()
		Batch._fold_tally(game, s2)
		game.finish(s2)
		for t in 2:
			game.coach_fixes(t)
	# what just happened that matters: scores and turnovers
	for j in range(int(_sim_end["log_n"]), game.log.size()):
		var e: Dictionary = game.log[j]
		var tx := String(e.get("text", ""))
		if tx.find("TOUCHDOWN") >= 0 or tx.find("FIELD GOAL") >= 0 or tx.find("INTERCEPT") >= 0 or tx.find("FUMBLE") >= 0 or tx.find("SAFETY") >= 0 or tx.find("RECOVER") >= 0:
			hud.caption("Q%d %s  %s" % [mini(int(e.get("q", game.quarter)), 4), _clock_txt(float(e.get("clock", 0.0))), tx], false, Color(1.0, 0.85, 0.3))
	_sim_end["log_n"] = game.log.size()
	view.set_play(null, game.poss, game.yl, game.to_go)
	hud.show_state(game)
	hud.set_progress(_sim_line())
	if game.over or int(_sim_end["guard"]) >= 600:
		_finish_sim_to_end()


static func _clock_txt(c: float) -> String:
	return "%d:%02d" % [int(c) / 60, int(c) % 60]


## The running numbers while it sims: score, clock and each side's running and passing.
func _sim_line() -> String:
	var parts: Array = ["%s - %s %s" % ["Sim to end PAUSED" if paused else "Simulating to the end","OT" if game.in_ot() else "Q%d" % mini(game.quarter, 4), _clock_txt(game.clock)]]
	for t in 2:
		var st: Dictionary = game.stats[t]
		var nm: String = game.teams[t].get("club", Team.NAMES[t])
		parts.append("%s %d: runs %d for %.1f a carry, passing %d/%d %d yds, %d sacked, %d turnovers" % [nm, game.score[t], int(st["rush_att"]),
			float(st["rush_yds"]) / maxf(float(st["rush_att"]), 1.0), int(st["comp"]), int(st["pass_att"]), int(st["pass_yds"]), int(st["sacks"]), int(st["turnovers"])])
	return "\n".join(parts)


func _finish_sim_to_end() -> void:
	_sim_end = {}
	hud.set_progress("")
	_seen_q = game.quarter_ends.size()
	if Career.loaded:
		Career.save()
	_phase = "after"
	_wait = 0.0
	_next()


## Ask the coaches for the next snap; kicks resolve at once and are shown as a note.
func _next() -> void:
	hud.show_state(game)
	# a quarter just ended: show the box score and wait for Continue
	if game.quarter_ends.size() > _seen_q:
		_seen_q = game.quarter_ends.size()
		var snap: Dictionary = game.quarter_ends[_seen_q - 1]
		if not game.over and stop_at_quarters:
			_skip_drive = false
			_phase = "qbreak"
			hud.show_stats(game, "quarter", snap)
			if OS.get_cmdline_user_args().has("--autopick"):
				# test hook: the person carries on from the break
				(func(): hud.close_overlay(false); resume_after_break()).call_deferred()
			return
	if game.over:
		sim = null
		view.set_play(null, game.poss, game.yl, game.to_go)
		if _phase == "over":
			hud.show_game_over(game)
			return
		_phase = "over"
		Ux.ev("final", {"score": game.score, "mode": Career.mode() if Career.loaded else "quick"})
		hud.show_result("Final")
		if not Career.loaded:
			hud.show_game_over(game)
			return
		# the stars first, on their own screen, while the pay and the league are worked out
		hud.game_stars = Career.game_stars(game)   # before the week moves on to the next opponent
		hud.open_celebration(game)
		for i in 3:
			await get_tree().process_frame
		var g := game
		if Career.exhibition():
			hud.slips = []                    # an exhibition pays nobody
			hud.season_lines = ["Exhibition: no pay, nothing carries over."]
		else:
			hud.slips = Career.pay_game(g)     # the final whistle pays both sides
			hud.season_lines = Career.finish_week(g)
		Career.end_game()         # paid and counted: nothing to undo on a reload
		hud.celebration_ready()
		return
	# a side the person calls: deal a hand of new plays and wait for the pick
	# after a touchdown, the try: the scoring side picks the kick or going for two
	if not game.try_due.is_empty():
		var tt := int(game.try_due["team"])
		if String(game.teams[tt].get("calling", "coach")) == "pick" and not _choice.has("try"):
			_open_special("try", tt)
			return
	# kickoffs and returns: the side that calls its own plays picks the kick, or the return
	if not game.kick_due.is_empty():
		var kt := 1 - int(game.kick_due["receiver"])
		if String(game.teams[kt].get("calling", "coach")) == "pick" and not _choice.has("kickoff"):
			_open_special("kickoff", kt)
			return
	# (a deep punt too - field it, fair-catch it or let it go; only a coffin corner angled out of
	# bounds has nothing to call)
	if not game.return_due.is_empty() and String(game.return_due.get("mode", "return")) in ["return", "down"] and String(game.teams[game.poss].get("calling", "coach")) == "pick" and not _choice.has("return"):
		_open_special("return", game.poss)
		return
	# a kickoff, a return or the try's choice comes next: no play to call from scrimmage yet (for
	# a two-point try the plays are called once the choice is made)
	var returning := not game.return_due.is_empty() or not game.kick_due.is_empty() or not game.try_due.is_empty()
	if not returning and game.calling_for(true) == "pick" and not (_choice.has("off") or _choice.has("coach_off") or _choice.has("kick")):
		_open_picker("offense")
		return
	if not returning and game.calling_for(false) == "pick" and not (_choice.has("def") or _choice.has("coach_def") or _choice.has("kick")):
		_open_picker("defense")
		return
	var poss_before := game.poss
	var snap := game.next_snap(_choice)
	_choice = {}
	_last_snap = snap
	_aud_ready = snap["kind"] == "play" and not snap.has("return") and not snap.has("fg") and _offer_audible(snap)
	if snap["kind"] != "play":
		hud.show_call("")
		hud.show_result(String(snap.get("text", "")))
		if snap["kind"] == "fg":
			hud.toast("FIELD GOAL IS GOOD!" if bool(snap.get("good", false)) else "NO GOOD!", 2.0)
		elif snap["kind"] == "punt":
			hud.toast("PUNT", 1.2)
		elif snap["kind"] == "kickoff":
			hud.toast(String(snap.get("call", "KICKOFF")).to_upper(), 1.2)
		_phase = "kick"
		_wait = AFTER * 1.2
		if poss_before != game.poss:
			_skip_drive = false
		view.set_play(null, game.poss, game.yl, game.to_go)
		if snap["kind"] == "fg":
			# watch it from the kick: the camera stays at the line it was kicked from
			view.set_play(null, int(snap.get("kicker", 0)), float(snap.get("kick_yl", 70.0)), 0.0)
			view.field_goal(int(snap.get("kicker", 0)), float(snap.get("kick_yl", 70.0)), bool(snap.get("good", false)), String(snap.get("how", "")))
			_wait = AFTER * 2.2
		hud.show_state(game)
		return
	_start_snap(snap)


## The calls are in (and any audibles): line up and go.
func _start_snap(snap: Dictionary) -> void:
	sim = game.make_sim()
	var team: String = Team.NAMES[game.poss]
	view.set_play(sim, game.poss, game.yl, game.to_go)
	if snap.has("return"):
		# no down and distance on a kick: just who is kicking and how it will be run back
		hud.show_call("%s · %s receive" % [String(snap["off_name"]), String(game.teams[game.poss].get("club", team))])
	else:
		hud.show_call("%s: %s   vs   %s" % [team, snap["off_name"], snap["def_name"]])
		if snap.has("audibles"):
			hud.show_audibles(game, snap["audibles"])
		announcer.presnap(game, String(snap["off_name"]), String(snap["def_name"]))
	_phase = "presnap"
	_wait = PRESNAP
	if snap.has("audibles"):
		_wait = maxf(_wait, 2.2)         # time to read the check
	_presnap_real = 0.0
	if _aud_ready:
		if flow_on("aud_demand"):
			# on demand: no window - the A button lights up for the pre-snap moment
			_aud_look = 0.0
			hud.audible_hint(true)
		else:
			# a short window before the snap; press "Audible?" in it to check out of the call
			_aud_look = AUDIBLE_WINDOW
			hud.show_audible_button(true)


var _worst_frame := 0.0


## Quick flow: the pauses around a play go twice as fast at 2x and up.
func _quick_k() -> float:
	return 2.0 if speed >= 2.0 and flow_on("quick") else 1.0


var _phase_time := {}
var _phase_enter := {}
var _last_phase := ""


func _process(delta: float) -> void:
	_worst_frame = maxf(_worst_frame, delta)
	_phase_time[_phase] = float(_phase_time.get(_phase, 0.0)) + delta
	if _phase != _last_phase:
		_phase_enter[_phase] = int(_phase_enter.get(_phase, 0)) + 1
		_last_phase = _phase
	if hud == null or game == null:
		return
	if _batch_left > 0:
		_batch_step()
		return
	if _phase == "simend":
		# Pause holds the sim where it is (a box score or any panel opened holds it too)
		if not paused and not hud.any_overlay():
			_sim_end_step(delta)
		return
	# a panel that is waiting on you was closed: nothing happens until you come back to it
	if _phase in WAITING:
		hud.show_resume(not hud.any_overlay(), ("PAUSED · " if paused else "") + _resume_label())
		return
	if paused or hud.any_overlay() and _phase != "over":
		return
	var d := delta * speed * SPEED_BASE
	if _slowmo > 0.0:
		_slowmo -= delta
		d *= 0.25
	if _skip_drive:
		d = 1e9
	match _phase:
		"presnap":
			if _aud_ready and _aud_look > 0.0:
				# the snap waits out the window (real time, whatever the speed), then the chance is gone
				_aud_look -= delta
				hud.audible_count(_aud_look)
				if _aud_look <= 0.0:
					_aud_ready = false
					hud.show_audible_button(false)
				return
			_wait -= d * _quick_k()
			_presnap_real += delta
			if _aud_ready and flow_on("aud_demand") and _presnap_real < AUD_DEMAND:
				return       # on demand: at least a moment to tap A
			if _wait <= 0.0:
				_phase = "live"
				_acc = 0.0
				_aud_ready = false
				hud.show_audible_button(false)
				hud.audible_hint(false)
				hud.show_board(false)   # the scoreboard steps aside while the ball is live
		"replay":
			_acc += minf(d, 10.0)
			var rg := 0
			while _acc >= PlaySim.DT and _rsim != null and not _rsim.over and rg < 2000:
				_rsim.step()
				view.stepped()
				_acc -= PlaySim.DT
				rg += 1
			view.alpha = _acc / PlaySim.DT
			if _rsim == null or _rsim.over:
				_replay_hold -= delta
				if _replay_hold <= 0.0:
					_end_replay()
		"live":
			_acc += minf(d, 10.0)
			var guard := 0
			while _acc >= PlaySim.DT and not sim.over and guard < 2000:
				sim.step()
				view.stepped()
				_acc -= PlaySim.DT
				guard += 1
			view.alpha = _acc / PlaySim.DT
			if sim.over:
				view.alpha = 1.0
				var poss_before := game.poss
				var score_before: Array = game.score.duplicate()
				var q_before := game.quarter
				Batch._fold_tally(game, sim)
				var e := game.finish(sim)
				if game.quarter != q_before:
					_checkpoint.call_deferred(true)
				elif game.poss != poss_before or game.score != score_before:
					_checkpoint.call_deferred(false)
				if not sim.parts_lost.is_empty() or game.teams[1].has("roster"):
					for ln in game.coach_fixes(1):          # the rival's coach sees to his broken robots
						hud.caption("%s coach: %s" % [Career.team(1)["name"] if Career.loaded else "Blue", ln], false, Color(0.6, 0.8, 1.0))
					if Career.loaded:
						Career.save()
				hud.show_result(String(e["text"]))
				hud.show_state(game)
				sfx.play("whistle", -10.0)
				_announce(e, poss_before, score_before)
				if Career.loaded and pay_live_on():
					for t2 in 2:
						var got := Career.pay_live(game, t2)
						if t2 == 0 and not got.is_empty():
							hud.coin_alert(got)
				hud.show_board(true)
				if randf() < 0.3:
					view.babble_now()
				if poss_before != game.poss:
					_skip_drive = false
				_phase = "after"
				_wait = maxf(_wait, AFTER) if _wait > AFTER else AFTER
		"after", "kick":
			_wait -= d * (_quick_k() if _phase == "after" else 1.0)
			if _wait <= 0.0:
				if not _broken_mine().is_empty():
					_phase = "injury"
					hud.open_injuries(_broken_mine())
					if OS.get_cmdline_user_args().has("--autopick"):
						# test hook: the coach decides for you
						for s3 in _broken_mine():
							if (game.teams[0]["roster"] as Dictionary).has(s3) and not Robot.lost_parts(my_bot(s3)).is_empty():
								Career.coach_fix(game.teams[0]["roster"], game.teams[0].get("bench", []), s3, not Robot.can_play(my_bot(s3)))
							elif not Robot.lost_parts(my_bot(s3)).is_empty():
								for k in Robot.lost_parts(my_bot(s3)):
									Career.buy_junk(0, my_bot(s3), k, true)
						hud.close_overlay(false)
						_next()
					return
				_next()


## ---- a batch in the browser: one game a frame ------------------------------------------------

func run_batch(n: int) -> void:
	hud.close_overlay()
	_batch_left = n
	_batch_games = []
	_batch_seed = randi()
	paused = false
	hud.set_progress("Simulating %d games..." % n)


## The sim lab: your lab team against each of the ten opponents in turn, simulated, on copies
## of the robots (nothing breaks, nobody is paid).
func run_sim() -> void:
	if not Career.sim_mode():
		return
	hud.close_overlay(false)
	_sim_run = true
	_batch_left = Career.SIM_OPPONENTS
	_batch_games = []
	_batch_seed = randi()
	paused = false
	_phase = "pregame"
	hud.set_progress("Simulating game 1 of %d..." % _batch_left)


var _sim_run := false


static func _copies(d: Dictionary) -> Dictionary:
	for k in ["roster", "bench", "special"]:
		if d.has(k):
			d[k] = (d[k] as Variant).duplicate(true)
	return d


func _sim_step() -> void:
	var i := _batch_games.size()
	Career.set_sim_opponent(i)
	var opp: Dictionary = Career.team(1)
	var g := Batch.play_game(_copies(Team.build(0, coaches[0], picks[0], "coach", defenses[0])), _copies(Team.build(1, String(opp["coach"]), {}, "coach", String(opp.get("defense", "")))), qlen, _batch_seed + i)
	g.set_meta("opp", {"name": String(opp["name"]), "coach": String(opp["coach"]), "defense": String(opp.get("defense", ""))})
	_batch_games.append(g)
	_batch_left -= 1
	hud.set_progress("Simulating game %d of %d..." % [_batch_games.size() + 1, Career.SIM_OPPONENTS] if _batch_left > 0 else "")
	if _batch_left <= 0:
		_sim_run = false
		Career.set_sim_opponent(0)
		hud.show_sim(_batch_games)


## The start menu: season, exhibition or the sim lab.
## After a season game: the next-game screen (last week, the table, repairs and shopping).
func next_game() -> void:
	new_game(false)
	hud.open_next()


func show_menu() -> void:
	hud.close_overlay(false)
	_phase = "pregame"
	hud.open_menu()


func choose_mode(m: String) -> void:
	Career.set_mode(m)
	if m == "season" and not Career.season_over():
		next_game()
		return
	new_game(false)


func _batch_step() -> void:
	if _sim_run:
		_sim_step()
		return
	var i := _batch_games.size()
	var g := Batch.play_game(Team.build(0, coaches[0], picks[0], calling[0], defenses[0]), Team.build(1, coaches[1], picks[1], calling[1], defenses[1]), qlen, _batch_seed + i)
	_batch_games.append(g)
	_batch_left -= 1
	hud.set_progress("Simulating... %d / %d" % [_batch_games.size(), _batch_games.size() + _batch_left])
	if _batch_left <= 0:
		hud.set_progress("")
		var agg := Batch.aggregate(_batch_games)
		hud.show_batch(agg, [coaches[0], coaches[1]])


## Test hook: a finger on a play card that slides must scroll and not pick; a tap must pick.
func _swipe_test() -> void:
	var sc: DragScroll = null
	var stack: Array = [hud]
	while not stack.is_empty():
		var n: Node = stack.pop_back()
		if n is DragScroll:
			sc = n
		stack.append_array(n.get_children())
	if sc == null:
		print("SWIPE: no panel open")
		get_tree().quit(1)
		return
	var card: Control = null
	stack = [sc]
	while not stack.is_empty():
		var n: Node = stack.pop_back()
		if n is Button and (n as Button).custom_minimum_size.y > 60 and sc.get_global_rect().has_point((n as Control).get_global_rect().get_center() + Vector2(0, 60)):
			card = n
		stack.append_array(n.get_children())
	var at := card.get_global_rect().get_center()
	var send := func(ev: InputEvent) -> void:
		Input.parse_input_event(ev)
		await get_tree().process_frame
	var down := func(p: Vector2, on: bool) -> InputEventMouseButton:
		var e := InputEventMouseButton.new()
		e.button_index = MOUSE_BUTTON_LEFT
		e.pressed = on
		e.position = p
		e.global_position = p
		if on:
			e.button_mask = MOUSE_BUTTON_MASK_LEFT
		return e
	print("SWIPE: start, card at ", at)
	var before := sc.scroll_vertical
	await send.call(down.call(at, true))
	for k in 12:
		var m := InputEventMouseMotion.new()
		m.position = at - Vector2(0, 25 * (k + 1))
		m.global_position = m.position
		m.relative = Vector2(0, -25)
		m.button_mask = MOUSE_BUTTON_MASK_LEFT
		await send.call(m)
	await send.call(down.call(at - Vector2(0, 300), false))
	for k in 10:
		await get_tree().process_frame
	if not is_instance_valid(sc):
		print("SWIPE: FAILED - the slide picked a play")
		get_tree().quit(1)
		return
	var bar := sc.get_v_scroll_bar()
	print("SWIPE: scrolled %d -> %d (furthest it can go: %d), still picking: %s" % [before, sc.scroll_vertical, int(bar.max_value - bar.page), _phase == "picking"])
	# now a tap on a card that is on screen
	var target: Control = null
	stack = [sc]
	while not stack.is_empty():
		var n: Node = stack.pop_back()
		if n is Button and (n as Button).custom_minimum_size.y > 60 and sc.get_global_rect().has_point((n as Control).get_global_rect().get_center()):
			target = n
			break
		stack.append_array(n.get_children())
	var c2 := target.get_global_rect().get_center()
	await send.call(down.call(c2, true))
	await send.call(down.call(c2, false))
	for k in 5:
		await get_tree().process_frame
	print("TAP: picked: %s (phase now %s)" % [_phase != "picking", _phase])
	get_tree().quit()
