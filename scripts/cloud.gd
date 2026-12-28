class_name CloudSave
extends Node
## Cloud saves by code. Every time the career is saved it is also sent (a few seconds later, the
## newest only) to the hub, filed under a private save code - three groups of four letters and
## digits, made up on this device the first time. Nothing about the person goes with it.
##
## The code is what moves a career: type it into another phone or computer ("Load a save code"),
## or open the game with ?save=CODE on the end of the address. If a phone forgets its storage,
## the code brings the career back - so the menu shows it, and the link to keep.
##
## The hub side is saves/server.py behind nginx at /api/save/<code>.

const SITE := "https://gridiron-career.apps.precogsoftwareservices.com"
const CFG := "user://cloud.cfg"
const DELAY := 3.0                    # seconds after a save before it goes up
const ALPHA := "ABCDEFGHJKLMNPQRSTUVWXYZ23456789"   # no 0/O or 1/I to misread

static var me: CloudSave = null
var code := ""
var last_sync := 0            # unix time the cloud last took (or gave) a save
var status := ""              # "saved", "saving", "offline", "loaded", ...
var email := ""               # the Google account this career is kept with ("" if none)
var _signing := false
var _sign_done := Callable()
var _due := -1.0
var _busy := false
var _http: HTTPRequest


static func start(host: Node) -> void:
	if me != null:
		return
	me = CloudSave.new()
	me.name = "CloudSave"
	host.add_child(me)


func _ready() -> void:
	_http = HTTPRequest.new()
	_http.timeout = 20.0
	add_child(_http)
	var cf := ConfigFile.new()
	if cf.load(CFG) == OK:
		code = String(cf.get_value("cloud", "code", ""))
		last_sync = int(cf.get_value("cloud", "last_sync", 0))
		email = String(cf.get_value("cloud", "email", ""))
	# a save code in the address (?save=CODE): that career is the one to play
	var from_url := _url_code()
	if from_url != "" and from_url != code:
		load_code(from_url)
	elif code != "" and not FileAccess.file_exists(Career.PATH):
		# this device lost its save (or never had it) but knows its code: fetch it back
		load_code(code)


func _process(delta: float) -> void:
	if _signing:
		_poll_sign_in()
	if _due >= 0.0:
		_due -= delta
		if _due < 0.0:
			_push()


## Career.save() calls this: send the save up shortly (several saves close together go as one).
static func queue() -> void:
	if me != null:
		me._due = DELAY


## The save code, made up the first time it is needed.
func ensure_code() -> String:
	if code == "":
		var rng := RandomNumberGenerator.new()
		rng.randomize()
		var parts: Array = []
		for g in 3:
			var s := ""
			for i in 4:
				s += ALPHA[rng.randi() % ALPHA.length()]
			parts.append(s)
		code = "-".join(parts)
		_store()
	return code


## The link that opens this career anywhere.
func link() -> String:
	return "%s/?save=%s" % [SITE, ensure_code()]


static func clean(c: String) -> String:
	var s := c.strip_edges().to_upper().replace(" ", "")
	var out := ""
	for ch in s:
		if ALPHA.contains(ch) or ch == "-":
			out += ch
	return out


func _url() -> String:
	return _site() + "/api/save/" + code


func _site() -> String:
	var env := OS.get_environment("GRIDIRON_SAVE_SITE")     # tests point it at a local server
	if env != "":
		return env
	if OS.has_feature("web"):
		var o: Variant = JavaScriptBridge.eval("window.location.origin", true)
		if o is String and String(o).begins_with("http"):
			return String(o)
	return SITE


func _url_code() -> String:
	if not OS.has_feature("web"):
		return ""
	var q: Variant = JavaScriptBridge.eval("new URLSearchParams(window.location.search).get('save') || ''", true)
	return clean(String(q)) if q is String else ""


func _store() -> void:
	var cf := ConfigFile.new()
	cf.set_value("cloud", "code", code)
	cf.set_value("cloud", "last_sync", last_sync)
	cf.set_value("cloud", "email", email)
	cf.save(CFG)


func _push() -> void:
	if _busy:
		_due = 1.0
		return
	if not FileAccess.file_exists(Career.PATH):
		return
	ensure_code()
	# the career in play at the top (the server and Arena read it as before), every slot with it
	var top: Variant = Career.data if Career.loaded and not Career.data.is_empty() else JSON.parse_string(FileAccess.get_file_as_string(Career.PATH))
	if not (top is Dictionary):
		return
	var send: Dictionary = (top as Dictionary).duplicate()
	send["_slots"] = {"active": Slots.active, "bundles": Slots.all_bundles()}
	var body := JSON.stringify(send)
	_busy = true
	status = "saving"
	_http.request_completed.connect(_pushed, CONNECT_ONE_SHOT)
	var err := _http.request(_url(), ["Content-Type: application/json"], HTTPClient.METHOD_PUT, body)
	if err != OK:
		_http.request_completed.disconnect(_pushed)
		_busy = false
		status = "offline"


func _pushed(result: int, rc: int, _h: PackedStringArray, _b: PackedByteArray) -> void:
	_busy = false
	if result == HTTPRequest.RESULT_SUCCESS and rc >= 200 and rc < 300:
		last_sync = int(Time.get_unix_time_from_system())
		status = "saved"
		_store()
	else:
		status = "offline"
		_due = 30.0           # try again later


## Fetch the career filed under `c` and play it (the page reloads into it). `done` gets
## (ok, message).
func load_code(c: String, done := Callable()) -> void:
	var cc := clean(c)
	if cc.length() < 8:
		if done.is_valid():
			done.call(false, "That doesn't look like a save code.")
		return
	if _busy:
		await _http.request_completed
	_busy = true
	status = "loading"
	var url := _site() + "/api/save/" + cc
	_http.request_completed.connect(_loaded.bind(cc, done), CONNECT_ONE_SHOT)
	var err := _http.request(url)
	if err != OK:
		_http.request_completed.disconnect(_loaded)
		_busy = false
		if done.is_valid():
			done.call(false, "Couldn't reach the save server.")


func _loaded(result: int, rc: int, _h: PackedStringArray, b: PackedByteArray, cc: String, done: Callable) -> void:
	_busy = false
	if result != HTTPRequest.RESULT_SUCCESS:
		status = "offline"
		if done.is_valid():
			done.call(false, "Couldn't reach the save server - try again when online.")
		return
	if rc == 404:
		status = ""
		if done.is_valid():
			done.call(false, "No career is saved under that code.")
		return
	var txt := b.get_string_from_utf8()
	var parsed: Variant = JSON.parse_string(txt)
	if rc != 200 or not (parsed is Dictionary and (parsed as Dictionary).has("teams")):
		status = ""
		if done.is_valid():
			done.call(false, "That save couldn't be read.")
		return
	if (parsed as Dictionary).has("_slots") and parsed["_slots"] is Dictionary:
		# every slot came with it: write them all, the one in play goes in play
		Slots.take_bundles(parsed["_slots"])
	else:
		var f := FileAccess.open(Career.PATH, FileAccess.WRITE)
		if f == null:
			if done.is_valid():
				done.call(false, "Couldn't write the save on this device.")
			return
		f.store_string(txt)
		f.close()
	code = cc
	last_sync = int(Time.get_unix_time_from_system())
	status = "loaded"
	_store()
	if done.is_valid():
		done.call(true, "Loaded.")
	# start over on the loaded career
	Slots.restart(self)


## "Saved to the cloud 3 min ago" and the like, for the menu.
func status_text() -> String:
	if code == "":
		return "Not saved to the cloud yet - it will be after the next save."
	match status:
		"saving": return "Saving to the cloud..."
		"loading": return "Loading from the cloud..."
		"offline": return "Couldn't reach the cloud - it will try again."
	if last_sync <= 0:
		return "Waiting for the next save."
	var ago := int(Time.get_unix_time_from_system()) - last_sync
	var t := "just now" if ago < 60 else ("%d min ago" % (ago / 60) if ago < 3600 else ("%d h ago" % (ago / 3600) if ago < 86400 else "%d days ago" % (ago / 86400)))
	return "Saved to the cloud %s." % t



## ---- Google sign-in ---------------------------------------------------------------------------
## Sign in on any device and the career follows: the first device to sign in links its save
## code to the Google account; on any other device, signing in loads that career.

static func can_sign_in() -> bool:
	return OS.has_feature("web")


## Put up Google's sign-in button. `done` gets (ok, message).
func sign_in(done := Callable()) -> void:
	if not can_sign_in():
		if done.is_valid():
			done.call(false, "Google sign-in works in the browser version.")
		return
	_sign_done = done
	_signing = true
	JavaScriptBridge.eval("window.gcAuth && gcAuth.show()", true)


func _poll_sign_in() -> void:
	var st: Variant = JavaScriptBridge.eval("window.gcAuth ? gcAuth.state : ''", true)
	if not (st is String):
		return
	if st == "cancelled" or st == "failed":
		_signing = false
		JavaScriptBridge.eval("gcAuth.state = ''", true)
		if _sign_done.is_valid():
			_sign_done.call(false, "Not signed in.")
		return
	if st != "done":
		return
	_signing = false
	JavaScriptBridge.eval("gcAuth.state = ''", true)
	var cred := String(JavaScriptBridge.eval("gcAuth.take()", true))
	# Arena first (nathandunn/arena): the Google account becomes the player's Arena account, with this
	# save code linked to it. The admin approves new players once; until then, online play (cloud
	# saves across machines, AI Competition leagues) waits. Solo play never does.
	api(HTTPClient.METHOD_POST, "/api/arena/auth/google", {"credential": cred}, func(arc: int, ab: Variant):
		var ast := String(ab.get("status", "")) if ab is Dictionary else ""
		if arc != 200 or ast == "":
			if _sign_done.is_valid():
				_sign_done.call(false, "Google sign-in wasn't accepted." if arc == 401 else "Couldn't reach Arena to sign in.")
			return
		email = String(ab.get("email", ""))
		if ast != "approved":
			_store()
			if _sign_done.is_valid():
				_sign_done.call(false, "Signed in as %s - waiting for the admin's approval to play online. Solo play is all yours meanwhile." % email
					if ast == "pending" else "Signed in as %s - this account isn't allowed to play online." % email)
			return
		_save_sign_in(cred), PackedStringArray(["X-Arena-Id: " + ensure_code()]))


## The save server links the (approved) Google account to a career that goes with it.
func _save_sign_in(cred: String) -> void:
	var http := HTTPRequest.new()
	http.timeout = 20.0
	add_child(http)
	http.request_completed.connect(_signed_in.bind(http), CONNECT_ONE_SHOT)
	var body := JSON.stringify({"credential": cred, "code": ensure_code()})
	if http.request(_site() + "/api/save/auth/google", ["Content-Type: application/json"], HTTPClient.METHOD_POST, body) != OK:
		http.queue_free()
		if _sign_done.is_valid():
			_sign_done.call(false, "Couldn't reach the save server.")


func _signed_in(result: int, rc: int, _h: PackedStringArray, b: PackedByteArray, http: HTTPRequest) -> void:
	http.queue_free()
	var d: Variant = JSON.parse_string(b.get_string_from_utf8()) if result == HTTPRequest.RESULT_SUCCESS else null
	if rc != 200 or not (d is Dictionary):
		if _sign_done.is_valid():
			_sign_done.call(false, "Google sign-in wasn't accepted." if rc == 401 else (
				"Waiting for the admin's approval to play online." if rc == 403 else "Couldn't reach the save server."))
		return
	email = String(d.get("email", ""))
	var acct := String(d.get("code", ""))
	_store()
	if acct != "" and acct != code:
		# this account's career lives under another code: play that one here
		if _sign_done.is_valid():
			_sign_done.call(true, "Signed in as %s - loading your career..." % email)
		load_code(acct)
		return
	queue()          # this device's career is the account's: make sure the cloud has the newest
	if _sign_done.is_valid():
		_sign_done.call(true, "Signed in as %s. Your career goes with you now." % email)


func sign_out() -> void:
	email = ""
	_store()


## ---- other calls to the save server ----------------------------------------------------------------
## A JSON request to the save server (path from "/api/save/..."); `done` gets (code, body) - code 0
## when the server couldn't be reached, body the parsed JSON (or null).
func api(method: int, path: String, body: Variant, done: Callable, headers: PackedStringArray = PackedStringArray()) -> void:
	var http := HTTPRequest.new()
	http.timeout = 20.0
	add_child(http)
	http.request_completed.connect(func(result: int, rc: int, _h: PackedStringArray, b: PackedByteArray):
		http.queue_free()
		var parsed: Variant = JSON.parse_string(b.get_string_from_utf8()) if b.size() > 0 else null
		done.call(rc if result == HTTPRequest.RESULT_SUCCESS else 0, parsed), CONNECT_ONE_SHOT)
	var data := "" if body == null else JSON.stringify(body)
	var hs := PackedStringArray(["Content-Type: application/json"])
	hs.append_array(headers)
	if http.request(_site() + path, hs, method, data) != OK:
		http.queue_free()
		done.call(0, null)
