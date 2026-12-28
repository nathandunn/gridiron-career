class_name Slots
extends RefCounted
## Save slots. Each slot is a whole set: the career (both teams, the season, the purses, the
## exhibition and the market) together with the AI you have written or edited (brains, plays,
## coaches, defences). One slot is in play; every save writes the set whole into its slot file.
##
## The slot in play still lives at the usual paths (career.json and the editor's edits file), so
## nothing else in the game needs to know about slots. Switching writes the current set away,
## puts the other slot's set in those paths and starts the game over on it. The cloud keeps every
## slot (see cloud.gd): load a save code and all the slots come with it.

const N := 5
const INDEX := "user://slots.json"
const TRIES := 3

static var active := 0
static var _ready := false


static func path(i: int) -> String:
	return "user://slot_%d.json" % i


static func ensure() -> void:
	if _ready:
		return
	_ready = true
	var ix: Variant = _json(INDEX)
	if ix is Dictionary:
		active = clampi(int(ix.get("active", 0)), 0, N - 1)
	else:
		# the first run with slots: whatever is saved now becomes slot 1
		active = 0
		_write_index()
		if FileAccess.file_exists(Career.PATH):
			store_active()


static func _json(p: String) -> Variant:
	if not FileAccess.file_exists(p):
		return null
	return JSON.parse_string(FileAccess.get_file_as_string(p))


static func _write(p: String, d: Variant) -> bool:
	var f := FileAccess.open(p, FileAccess.WRITE)
	if f == null:
		return false
	f.store_string(JSON.stringify(d))
	f.close()
	return true


static func _write_index() -> void:
	_write(INDEX, {"active": active, "n": N})


static func _edits() -> Dictionary:
	var e: Variant = _json(RuleLibrary.EDITS)
	return e if e is Dictionary else {}


## The set in play, written whole into its slot (Career.save and the editor's save call this).
static func store_active() -> void:
	ensure()
	var career: Variant = Career.data if Career.loaded and not Career.data.is_empty() else _json(Career.PATH)
	if not (career is Dictionary and (career as Dictionary).has("teams")):
		return
	var c: Dictionary = (career as Dictionary).duplicate()
	c.erase("_slots")
	_write(path(active), {"career": c, "edits": _edits(), "saved": int(Time.get_unix_time_from_system())})


static func bundle(i: int) -> Dictionary:
	var b: Variant = _json(path(i))
	return b if b is Dictionary and (b as Dictionary).has("career") else {}


## One line for a slot: club, season, record, purse, when it was saved.
static func summary(i: int) -> String:
	var b := bundle(i)
	if b.is_empty():
		return "Empty"
	var c: Dictionary = b["career"]
	var bits: Array = []
	var teams: Array = c.get("teams", [])
	if not teams.is_empty():
		bits.append(String((teams[0] as Dictionary).get("name", "?")))
	var sn: Dictionary = c.get("season", {})
	if not sn.is_empty():
		var wk := int(sn.get("week", 1))
		bits.append("season over" if wk > Career.WEEKS + 1 else ("final" if wk > Career.WEEKS else "week %d" % wk))
		var y: Dictionary = sn.get("you", {})
		if y.has("w"):
			bits.append(Career._rec_text(y))
	var m: Array = c.get("money", [])
	if not m.is_empty():
		bits.append("$" + Hud._commas(int(m[0])))
	var ed: Dictionary = b.get("edits", {})
	var n_ed := 0
	for k in ed:
		if ed[k] is Dictionary:
			n_ed += (ed[k] as Dictionary).size()
	if n_ed > 0:
		bits.append("%d AI edit%s" % [n_ed, "" if n_ed == 1 else "s"])
	var ago := int(Time.get_unix_time_from_system()) - int(b.get("saved", 0))
	bits.append("saved " + ("just now" if ago < 60 else ("%d min ago" % (ago / 60) if ago < 3600 else ("%d h ago" % (ago / 3600) if ago < 86400 else "%d days ago" % (ago / 86400)))))
	return " · ".join(bits)


## Play slot i: the set in play goes into its slot, slot i's set comes out (an empty slot starts
## a new career with the shipped AI). Then the game starts over on it.
static func switch_to(i: int, host: Node) -> void:
	ensure()
	if i == active or i < 0 or i >= N:
		return
	store_active()
	var b := bundle(i)
	active = i
	_write_index()
	_put_in_play(b)
	if b.is_empty():
		# an empty slot: a new career now, so there is something in play to come back to
		Career.loaded = false
		Career.data = {}
		RuleLibrary.forget_all()
		Career.ensure()
	restart(host)


static func _put_in_play(b: Dictionary) -> void:
	for p in [Career.PATH, Career.PREV_PATH, RuleLibrary.EDITS]:
		if FileAccess.file_exists(p):
			DirAccess.remove_absolute(ProjectSettings.globalize_path(p))
	if b.is_empty():
		return
	_write(Career.PATH, b["career"])
	var ed: Dictionary = b.get("edits", {})
	if not ed.is_empty():
		_write(RuleLibrary.EDITS, ed)


## Empty a slot that isn't in play.
static func clear(i: int) -> void:
	ensure()
	if i == active:
		return
	if FileAccess.file_exists(path(i)):
		DirAccess.remove_absolute(ProjectSettings.globalize_path(path(i)))
	CloudSave.queue()


## Start the game over on whatever is now in play.
static func restart(host: Node) -> void:
	Career.loaded = false
	Career.data = {}
	RuleLibrary.forget_all()
	CloudSave.queue()
	if host != null and host.get_tree() != null and host.get_tree().current_scene != null:
		host.get_tree().reload_current_scene()


## For the cloud: every slot, the one in play included.
static func all_bundles() -> Dictionary:
	ensure()
	store_active()
	var out := {}
	for i in N:
		var b := bundle(i)
		if not b.is_empty():
			out[str(i)] = b
	return out


## A set of slots from the cloud: write them all, and put the one that was in play in play.
static func take_bundles(sl: Dictionary) -> void:
	ensure()
	var bs: Dictionary = sl.get("bundles", {})
	for i in N:
		var p := path(i)
		if bs.has(str(i)) and bs[str(i)] is Dictionary:
			_write(p, bs[str(i)])
		elif FileAccess.file_exists(p):
			DirAccess.remove_absolute(ProjectSettings.globalize_path(p))
	active = clampi(int(sl.get("active", 0)), 0, N - 1)
	_write_index()
	_put_in_play(bundle(active))
