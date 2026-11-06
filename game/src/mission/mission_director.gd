class_name MissionDirector
extends Node
## Runs a mission (the plan of milestone 5, "Mission"): a sequence of MissionSteps, each with story lines,
## an objective on screen (GameUI), a completion condition polled from the world, hints for a player
## who is idle or stuck, and a small celebration when it is done. Main creates it after the descent
## and calls start(main); `--no-mission` skips it.
##
## M8 (docs/story.md): the campaign's missions run one after another (MISSIONS: the First Rain, then Roots Against
## the Wind). When one completes, its screen's Continue leads to a breather of free play (BREATHER game seconds),
## then the next begins; after the last, every gift is free. The journey's place in the campaign is saved
## (SaveGame "mission": save_state/load_state): the mission, the step it was on (a continued journey starts that
## step again; the steps before it replay their unlocks silently, `resuming`), the missions done and the mission's
## own state (the places it picked). Dev: --mission=N|id starts at a mission, --mission-from=STEP at a step.
##
## The director owns the pacing: it waits for dialogue to finish before it moves on, never plays two
## lines at once, keeps time in game seconds (it pauses with the game), and leaves the camera free
## except for gentle nudges (and a framed shot at the awakening, the mission's own cinematic).
##
signal step_started(id: StringName)
signal step_completed(id: StringName)
## One mission is done (`mission_id` says which; the next may follow after the breather).
signal mission_completed
## M8: a mission begins (after the descent, or after the breather that follows the one before).
signal mission_started(id: StringName)
## M8: the last mission of the campaign is done.
signal campaign_completed

## M8: the campaign, in order (ids for saves and --mission=N).
const MISSIONS: Array[StringName] = [&"first_rain", &"roots_wind"]
## Game seconds of free play between two missions.
const BREATHER := 25.0

## How often conditions are polled (game seconds).
const POLL := 0.25
## A hint waits at least this long after the previous one.
const HINT_GAP := 14.0
## Completed objectives kept in the tracker above the current one.
const SHOWN_DONE := 2
const COMPLETE_SCREEN_PATHS := ["res://src/ui/menus/mission_complete_screen.gd", "res://src/ui/menus/mission_complete.gd"]

var main: Node
var data: PlanetData
var caster: Caster
var mission: RefCounted
## M8: which mission runs (MISSIONS), and the ones done.
var mission_id: StringName = &""
var done_missions: Array[StringName] = []
## M8: true while steps before the one a journey resumes at replay their enter and done guidance (no toasts,
## highlights, camera moves or lines).
var resuming := false
## M8: chain into the next mission after the breather (tests can turn it off).
var chain := true
## M8: the mission that follows the breather (saved while it runs).
var next_mission: StringName = &""
var title := ""
var steps: Array[MissionStep] = []
var current: MissionStep
var index := -1
## Game seconds since start(), since the current step's objective appeared, since the player last
## did something (cast, walked) and since the step began.
var clock := 0.0
var step_clock := 0.0
var idle_clock := 0.0
## Every cast during the mission: {id, pos, t}.
var casts: Array[Dictionary] = []
## Spells not introduced yet (id -> true): selecting one is refused with a gentle note.
var locked := {}
## While true, Main's idle wandering leaves the heroine where the player put her.
var hold_heroine := false
## The mission wakes the sacred site itself (with the camera framed first); Main can skip its own
## life check while this is true (see the hooks in the working notes).
var owns_site := true
var finished := false
const ECHO_MANA_PER_S := 1.2
## "[t] step event" lines, for tests and reports.
var history: PackedStringArray = []
## True while the current step's objective is up and its condition is being polled.
var active := false
## The mission complete screen while it is shown.
var complete_screen: Object

var _shown: Array[Dictionary] = []  # objectives on screen: {id, text, progress, done}
var _hint_fired := {}  # hint index -> step_clock when it fired
var _event_fired := {}  # event key -> clock when it fired
var _last_hint := -INF
var _talking := false
var _order_stamp := -1
var _locked_note := -INF
var _order_told := false
var _cam_restore := {}
var _tooltip_for: StringName = &""
var _day_speed := {}
var _resume := {}  # the saved state (load_state), used when the mission starts
var _from: StringName = &""  # the step to start at


func _ready() -> void:
	name = "Mission"


## Starts the campaign in Main's world (data, world, caster, heroine, village, site, camera, sky): the saved
## mission and step when continuing (load_state), else the first mission not done (or --mission=N|id).
func start(m: Node) -> void:
	main = m
	data = main.data
	caster = main.get("caster")
	if caster and not caster.cast.is_connected(_on_cast):
		_connect_caster()
	var first := _first_mission()
	if first == &"":
		note("mission", "every mission is done: free play")
		_end_campaign()
		return
	var from := &""
	if StringName(_resume.get("mission", "")) == first:
		from = StringName(_resume.get("step", ""))
	_begin(first, from)


## The mission to start with: --mission=N (1-based) or =id, else the saved one, else the first not done.
func _first_mission() -> StringName:
	var arg := String(Shot.arg("mission", ""))
	if arg != "":
		if arg.is_valid_int():
			return MISSIONS[clampi(int(arg) - 1, 0, MISSIONS.size() - 1)]
		if StringName(arg) in MISSIONS:
			return StringName(arg)
	var saved := StringName(_resume.get("mission", ""))
	if saved in MISSIONS and not saved in done_missions:
		return saved
	for id in MISSIONS:
		if not id in done_missions:
			return id
	return &""


static func make_mission(id: StringName, director: MissionDirector) -> RefCounted:
	match id:
		&"roots_wind":
			return RootsWind.new(director)
	return FirstRain.new(director)


## Begins mission `id` (at step `from`, when continuing a journey).
func _begin(id: StringName, from: StringName) -> void:
	mission_id = id
	next_mission = &""
	finished = false
	owns_site = id == &"first_rain"
	hold_heroine = false
	steps = []
	current = null
	index = -1
	casts.clear()
	_shown.clear()
	_hint_fired.clear()
	_event_fired.clear()
	mission = make_mission(id, self)
	if StringName(_resume.get("mission", "")) == id:
		for c: Dictionary in _resume.get("casts", []):
			casts.append({id = StringName(c.get("id", "")), pos = c.get("pos", Vector3.ZERO), t = 0.0})
		if mission.has_method("load_state"):
			mission.call("load_state", _resume.get("data", {}))
	_resume = {}
	title = mission.get("title")
	steps = mission.call("build")
	_from = from if steps.any(func(st: MissionStep) -> bool: return st.id == from) else &""
	note("mission", "start: %s, %d steps%s" % [title, steps.size(), (", from %s" % _from) if _from != &"" else ""])
	mission_started.emit(id)
	_run()


## Where the heroine should stand when the mission begins (Main can place her there before the
## descent). Returns a direction from the planet centre, or Vector3.ZERO when there is no village.
static func arrival_spot(village: Node, planet: PlanetData) -> Vector3:
	return FirstRain.arrival_spot(village, planet)


func _process(delta: float) -> void:
	if main == null:
		return
	clock += delta  # (also between missions: the breather waits on it)
	if finished:
		return
	step_clock += delta
	idle_clock += delta
	if caster == null:
		caster = main.get("caster")
		if caster:
			_connect_caster()
		return
	# The echo lends Liora strength while she learns (M6 made worship the main source of mana, and the
	# mission runs in the morning with a small tribe): a steady wellspring until the mission ends.
	if caster.has_method("add_mana") and caster.get("enabled") and caster.mana < SpellDefs.MANA_MAX:
		caster.add_mana(ECHO_MANA_PER_S * delta, &"wellspring")
	# A walk order from the player (the caster stamps it). M7: Liora on her way to cast counts as busy too.
	if caster.last_order_msec != _order_stamp or (caster.has_method("has_order") and caster.has_order()):
		_order_stamp = caster.last_order_msec
		idle_clock = 0.0
	if hold_heroine:
		# Main lets the heroine wander a minute (wall clock) after the last order; keep that from
		# happening, every frame since frames can be slow. And she stays where the player sent her
		# instead of drifting back to her old idle spot.
		caster.last_order_msec = Time.get_ticks_msec()
		_order_stamp = caster.last_order_msec
		var h: Node = main.get("heroine")
		if h and h.get("_state") == &"idle":
			h.call("set_idle_spot", h.get("dir"))
	if caster.selected != &"" and locked.has(caster.selected):
		var id := caster.selected
		caster.select(&"")
		if clock - _locked_note > 4.0:
			_locked_note = clock
			GameUI.notify("%s still sleeps beneath the ash. It wakes later." % SpellDefs.def_of(id).get("name", String(id)), &"info")


# --- Running steps -------------------------------------------------------------------------------

func _run() -> void:
	# A continued journey starts at its saved step; dev: --mission-from=STEP jumps ahead. Skipped steps still run
	# their enter and done guidance (quietly), so spells unlock and the heroine is let go as usual.
	var from := _from
	_from = &""
	if from == &"":
		from = StringName(Shot.arg("mission-from", ""))
		if not steps.any(func(st: MissionStep) -> bool: return st.id == from):
			from = &""
	var run_mission := mission
	for i in steps.size():
		index = i
		if from != &"":
			if steps[i].id != from:
				note(steps[i].id, "skipped")
				current = steps[i]
				resuming = true
				if steps[i].on_enter.is_valid():
					steps[i].on_enter.call()
				if steps[i].on_done.is_valid():
					steps[i].on_done.call()
				resuming = false
				continue
			from = &""
		if steps[i].skip_if.is_valid() and steps[i].skip_if.call():
			note(steps[i].id, "skipped (already done)")
			continue
		await _run_step(steps[i])
		if not is_inside_tree() or mission != run_mission:
			return
	await _finish()


func _run_step(s: MissionStep) -> void:
	current = s
	active = false
	step_clock = 0.0
	_hint_fired.clear()
	note(s.id, "start")
	step_started.emit(s.id)
	if s.on_enter.is_valid():
		s.on_enter.call()
	await say(s.intro)
	step_clock = 0.0
	idle_clock = 0.0
	if s.objective != "":
		_shown.append({id = s.id, text = s.objective, progress = 0.0 if s.progress.is_valid() else -1.0, done = false})
		_show_objectives()
		Sfx.play(&"ui_hover")
	var marker_at := Vector3.INF
	if s.marker.is_valid():
		marker_at = s.marker.call()
		if marker_at != Vector3.INF:
			GameUI.world_marker(s.id, marker_at, s.marker_label)
	active = true
	if s.on_active.is_valid():
		s.on_active.call()
	if not s.brief.is_empty():
		say(s.brief)  # not awaited: the objective is live while it is spoken
	var shown_progress := -1.0
	while s.done.is_valid() and not s.done.call():
		await get_tree().create_timer(POLL, false).timeout
		if not is_inside_tree():
			return
		if s.progress.is_valid():
			var p := clampf(float(s.progress.call()), 0.0, 1.0)
			if absf(p - shown_progress) >= 0.01:
				shown_progress = p
				_shown[_shown.size() - 1].progress = p
				GameUI.update_objective(s.id, p)
		if s.on_update.is_valid():
			s.on_update.call(POLL)
		_hints(s)
		if s.marker.is_valid() and marker_at != Vector3.INF:
			var m: Vector3 = s.marker.call()
			if m != Vector3.INF and m.distance_to(marker_at) > 1.0:
				marker_at = m
				GameUI.world_marker(s.id, m, s.marker_label)
	active = false
	if marker_at != Vector3.INF:
		GameUI.clear_marker(s.id)
	if s.objective != "":
		var last := _shown[_shown.size() - 1]
		last.done = true
		last.progress = 1.0 if s.progress.is_valid() else -1.0
		GameUI.update_objective(s.id, last.progress, true)
	note(s.id, "done")
	if _tooltip_for != &"":
		clear_highlight(_tooltip_for)  # a step's spell highlight ends with it
	step_completed.emit(s.id)
	if s.toast != "":
		celebrate(s.toast)
	if s.on_done.is_valid():
		s.on_done.call()
	# The outro waits for a hint that is still being spoken (say() never overlaps lines).
	await say(s.outro)


func _finish() -> void:
	note("mission", "complete")
	finished = true
	# The campaign is a line: a mission done means the ones before it are too (a dev start at Mission 2).
	for id in MISSIONS.slice(0, MISSIONS.find(mission_id) + 1):
		if not id in done_missions:
			done_missions.append(id)
	var info: Dictionary = mission.call("summary") if mission.has_method("summary") else {}
	var next := _after(mission_id) if chain else &""
	next_mission = next
	await show_complete(info.get("title", title), info.get("lines", []), info.get("subtitle", ""))
	GameUI.clear_objectives()
	_shown.clear()
	hold_heroine = false
	owns_site = false
	_restore_day()
	if mission.has_method("cleanup"):
		mission.call("cleanup")
	if next == &"":
		unlock_all(info.get("unlock_note", ""))
	mission_completed.emit()
	if next == &"":
		note("mission", "the campaign so far is done")
		campaign_completed.emit()
		return
	# A breather of free play, then the next mission (its gifts stay asleep until it wakes them).
	note("mission", "breather before %s" % next)
	await _wait(BREATHER)
	if not is_inside_tree() or next_mission != next:
		return
	_begin(next, &"")


## The mission after `id` in the campaign (&"" after the last).
func _after(id: StringName) -> StringName:
	var i := MISSIONS.find(id)
	return MISSIONS[i + 1] if i >= 0 and i + 1 < MISSIONS.size() else &""


## Every mission is done (a continued journey): free play with every gift.
func _end_campaign() -> void:
	finished = true
	owns_site = false
	mission_id = &""
	unlock_all()


# --- Saving (SaveGame "mission", M8) -------------------------------------------------------------------

## The campaign's place: the missions done, the mission running (or the one after the breather) and its step,
## and the mission's own state (the places it picked, what has been built).
func save_state() -> Dictionary:
	var d := {version = 1, done = done_missions.map(func(id: StringName) -> String: return String(id))}
	if finished:
		d.mission = String(next_mission)
		d.step = ""
	else:
		d.mission = String(mission_id)
		d.step = String(current.id) if current else ""
		if mission and mission.has_method("save_state"):
			d.data = mission.call("save_state")
		# Her casts so far (the First Rain counts life she caused near them).
		d.casts = casts.map(func(c: Dictionary) -> Dictionary: return {id = String(c.id), pos = c.pos})
	return d


## Called before start() when a journey continues (SaveGame.restore_system).
func load_state(d: Dictionary) -> void:
	if d.is_empty() or int(d.get("version", 0)) != 1:
		return
	done_missions.clear()
	for id in d.get("done", []):
		done_missions.append(StringName(id))
	_resume = d.duplicate(true)
	note("mission", "continuing: %s at %s (done: %s)" % [d.get("mission", ""), d.get("step", ""), ", ".join(d.get("done", []))])


## The objective tracker: the current objective under the last few that are done (older ones drop off
## so the list stays short).
func _show_objectives() -> void:
	var items: Array = []
	for o in _shown.slice(maxi(_shown.size() - (SHOWN_DONE + 1), 0)):
		items.append(o.duplicate())
	GameUI.set_objectives(title, items)


# --- Hints ---------------------------------------------------------------------------------------

func _hints(s: MissionStep) -> void:
	if _talking or clock - _last_hint < HINT_GAP:
		return
	for i in s.hints.size():
		var h: Dictionary = s.hints[i]
		if _hint_fired.has(i) and (not h.has("repeat") or step_clock - float(_hint_fired[i]) < float(h.repeat)):
			continue
		if step_clock < float(h.get("after", 20.0)) or idle_clock < float(h.get("idle", 8.0)):
			continue
		if h.has("when") and not (h.when as Callable).call():
			continue
		_hint_fired[i] = step_clock
		_last_hint = clock
		note(s.id, "hint %d" % i)
		if h.has("toast"):
			GameUI.notify(h.toast, &"info")
		if h.has("action"):
			(h.action as Callable).call()
		if h.has("lines"):
			say(h.lines)  # not awaited: the step keeps polling while the hint is spoken
		return


## Fires a hint now (an event: a seed on dry ash, a missed rain), unless one was just given.
func hint_now(key: String, h: Dictionary, gap := 10.0) -> void:
	if _talking or not active or clock - float(_event_fired.get(key, -INF)) < gap:
		return
	_event_fired[key] = clock
	_last_hint = clock
	note(current.id if current else &"", "event %s" % key)
	if h.has("toast"):
		GameUI.notify(h.toast, h.get("kind", &"info"))
	if h.has("action"):
		(h.action as Callable).call()
	if h.has("lines"):
		say(h.lines)


# --- Dialogue ------------------------------------------------------------------------------------

## Plays lines in order and waits until they are done; never two at once. Entries:
##   {speaker, key, text, at}   a line: the shared script's text and speaker for `key` when it has it,
##                              else `speaker` and `text`; `at` = world position, or a Callable taking
##                              the speaker and returning one (villagers' voices are positional)
##   {wait = seconds}           a pause
##   {until = Callable, max = seconds}   waits for a condition (at most `max`)
##   {toast = text, kind}       a toast (with a chime for &"success")
##   {bark = key}               a villager's bubble from the script (does not wait)
func say(lines: Array) -> void:
	if lines.is_empty() or resuming:
		return
	while _talking:
		await get_tree().process_frame
	_talking = true
	var batch: Array = []
	for l: Dictionary in lines:
		if l.has("speaker"):
			var e := script_entry(l)
			batch.append({speaker = e.speaker, text = e.text, at = _at(l, e.speaker)})
			continue
		if l.has("bark"):
			_bark(String(l.bark))
			continue
		await _play(batch)
		batch.clear()
		if l.has("wait"):
			await _wait(float(l.wait))
		elif l.has("until"):
			var t0 := clock
			while not (l.until as Callable).call() and clock - t0 < float(l.get("max", 10.0)):
				await get_tree().create_timer(POLL, false).timeout
		elif l.has("toast"):
			if l.get("kind", &"success") == &"success":
				celebrate(l.toast)
			else:
				GameUI.notify(l.toast, l.kind)
	await _play(batch)
	_talking = false


## {speaker, text} of a line: the shared script's (text may carry an {emotion} tag for the voice) when
## it has the key, else the line's own.
func script_entry(l: Dictionary) -> Dictionary:
	var key: String = l.get("key", "")
	var out := {speaker = StringName(l.get("speaker", &"echo")), text = String(l.get("text", key))}
	if key == "":
		return out
	if Dialogue.has_method("entry"):
		var e: Dictionary = Dialogue.call("entry", key)
		if not e.is_empty() and String(e.get("text", "")) != "":
			out.text = String(e.text)
			if String(e.get("speaker", "")) != "":
				out.speaker = StringName(e.speaker)
			return out
	var s := String(Dialogue.line(key))
	if s != "" and s != key and s != "[%s]" % key and s != "<%s>" % key:
		out.text = s
	return out


## The text of a line to show outside dialogue (toasts, the complete screen): no {emotion} tag.
func text_of(l: Dictionary) -> String:
	return plain(script_entry(l).text)


static func plain(text: String) -> String:
	if text.begins_with("{"):
		var i := text.find("}")
		if i > 0:
			return text.substr(i + 1).strip_edges()
	return text


func _at(l: Dictionary, speaker: StringName) -> Vector3:
	var at: Variant = l.get("at", Vector3.INF)
	if at is Callable:
		return (at as Callable).call(speaker)
	return at


func _bark(key: String) -> void:
	var e := script_entry(mission.call("lines", [key])[0] if mission and mission.has_method("lines") else {key = key})
	var where := Vector3.INF
	if mission and mission.has_method("place_of"):
		where = mission.call("place_of", e.speaker)
	note(current.id if current else &"", "bark %s: %s" % [e.speaker, plain(e.text)])
	if where != Vector3.INF:
		Dialogue.bark(e.speaker, e.text, where)


func _play(batch: Array) -> void:
	if batch.is_empty():
		return
	for b in batch:
		note(current.id if current else &"", "line %s: %s" % [b.speaker, plain(b.text)])
	# Works whether Dialogue.play() is a coroutine or returns at once and emits `finished` later.
	var done := [false]
	var cb := func() -> void: done[0] = true
	Dialogue.finished.connect(cb, CONNECT_ONE_SHOT)
	Dialogue.play(batch.duplicate(true))
	var budget := 20.0
	for b in batch:
		budget += 6.0 + String(b.text).length() * 0.15
	var t0 := clock
	while not done[0] and clock - t0 < budget:
		await get_tree().process_frame
	if Dialogue.finished.is_connected(cb):
		Dialogue.finished.disconnect(cb)


func _wait(seconds: float) -> void:
	var until := clock + seconds
	while clock < until:
		await get_tree().process_frame


# --- Spells --------------------------------------------------------------------------------------

func lock_spells(ids: Array) -> void:
	for id in ids:
		locked[id] = true
	_apply_locks()


## Makes a spell available; with `announce`, a toast and a chime, and the spell bar shows it.
func unlock_spell(id: StringName, announce := true) -> void:
	if not locked.has(id):
		return
	locked.erase(id)
	_apply_locks()
	if resuming:
		return
	if announce:
		celebrate(("New spell: %s" if SpellDefs.SPELLS.has(id) else "New gift: %s") % SpellDefs.def_of(id).get("name", String(id)))
	highlight_spell(id)


func unlock_all(note := "") -> void:
	var was := locked.size()
	locked.clear()
	_apply_locks()
	if was > 0 and note != "":
		celebrate(note)


## Points the player at a spell on the bar: the HUD's golden pulse, or (on the plain bar) its tooltip
## for a few seconds.
func highlight_spell(id: StringName) -> void:
	if resuming:
		return
	if GameUI.has_method("highlight_spell"):
		GameUI.call("highlight_spell", id)
		_tooltip_for = id
		return
	var bar: Object = caster.get("_bar") if caster else null
	if bar == null:
		return
	if bar.has_method("highlight"):
		bar.call("highlight", id, true)
	elif bar.has_method("show_tooltip"):
		bar.call("show_tooltip", id)
		_tooltip_for = id
		await get_tree().create_timer(6.0, false).timeout
		if _tooltip_for == id and is_instance_valid(bar):
			bar.call("show_tooltip", &"")
			_tooltip_for = &""


func clear_highlight(id: StringName) -> void:
	if GameUI.has_method("highlight_spell"):
		if _tooltip_for == id:
			GameUI.call("highlight_spell", &"")
			_tooltip_for = &""
		return
	var bar: Object = caster.get("_bar") if caster else null
	if bar == null:
		return
	if bar.has_method("highlight"):
		bar.call("highlight", id, false)
	elif _tooltip_for == id and bar.has_method("show_tooltip"):
		bar.call("show_tooltip", &"")
		_tooltip_for = &""


## Locks show on the spell bar when it supports it, and the caster refuses them when it has the hook.
func _apply_locks() -> void:
	if caster == null:
		return
	if "locked_spells" in caster:
		caster.set("locked_spells", locked.duplicate())
	var bar: Object = caster.get("_bar")
	if bar and bar.has_method("set_locked"):
		for id in SpellDefs.ORDER:
			bar.call("set_locked", id, locked.has(id))


## Casts of `id` (or any spell when &"") since game second `since`, within `reach_m` of `dir`.
func casts_near(id: StringName, dir: Vector3, reach_m: float, since := 0.0) -> Array[Dictionary]:
	var out: Array[Dictionary] = []
	for c in casts:
		if c.t >= since and (id == &"" or c.id == id) and (c.pos as Vector3).normalized().angle_to(dir) * data.radius <= reach_m:
			out.append(c)
	return out


func _connect_caster() -> void:
	caster.cast.connect(_on_cast)
	_order_stamp = caster.last_order_msec
	if caster.has_signal("order_given"):
		caster.connect("order_given", _on_order)


## M7: the first time a click lies beyond Liora's reach, a word on why she runs off first (a toast, not a
## voiced line).
func _on_order(_id: StringName, _pos: Vector3, _stand: Vector3) -> void:
	idle_clock = 0.0
	if not _order_told:
		_order_told = true
		GameUI.notify("Liora goes closer first: her gifts only reach so far", &"info")


func _on_cast(id: StringName, pos: Vector3) -> void:
	casts.append({id = id, pos = pos, t = clock})
	idle_clock = 0.0
	note(current.id if current else &"", "cast %s at %s" % [id, _where(pos)])
	if mission and mission.has_method("on_cast"):
		mission.call("on_cast", id, pos)


func _where(pos: Vector3) -> String:
	var site: Vector3 = main.get("site_dir")
	var v: Node = main.get("village")
	var parts: PackedStringArray = []
	if v:
		parts.append("%.0f m from the village heart" % ((v.get("center") as Vector3).angle_to(pos.normalized()) * data.radius))
	if site != Vector3.ZERO:
		parts.append("%.0f m from the site" % (site.angle_to(pos.normalized()) * data.radius))
	return ", ".join(parts)


# --- Time of day ---------------------------------------------------------------------------------

## Slows the day while the mission runs; restored when it ends (unless the player changed the speed).
func slow_day(speed: float) -> void:
	var sky: Object = main.get("sky")
	if sky == null:
		return
	_day_speed = {before = sky.get("speed"), mine = speed}
	sky.set("speed", speed)


func _restore_day() -> void:
	var sky: Object = main.get("sky") if main else null
	if sky == null or _day_speed.is_empty():
		return
	if is_equal_approx(float(sky.get("speed")), float(_day_speed.mine)):
		sky.set("speed", _day_speed.before)
	_day_speed = {}


# --- Feedback and camera -------------------------------------------------------------------------

## A small win: a toast and a chime.
func celebrate(text: String) -> void:
	if resuming:
		return
	GameUI.notify(text, &"success")
	Sfx.play(&"objective_complete" if ResourceLoader.exists("res://assets/audio/sfx/objective_complete.ogg") else &"ui_select")


## Eases the camera toward a spot (the player keeps control and can drag away at once).
func nudge_camera(dir: Vector3, altitude := -1.0, heading := INF, rate := 1.6) -> void:
	var cam: PlanetCamera = main.get("camera")
	if cam == null or cam.locked or resuming:
		return
	cam.look_from(dir, altitude if altitude > 0.0 else cam.altitude, heading if heading != INF else cam.heading, cam.tilt)
	var keep := cam.ease_rate
	cam.ease_rate = rate
	await get_tree().create_timer(3.5, false).timeout
	if not cam.locked:
		cam.ease_rate = keep


## Holds the camera on a shot (the awakening): eased slowly, input locked until release_camera().
func frame_camera(dir: Vector3, altitude: float, heading: float, tilt := 0.0, rate := 0.8) -> void:
	var cam: PlanetCamera = main.get("camera")
	if cam == null:
		return
	if _cam_restore.is_empty():
		_cam_restore = {ease_rate = cam.ease_rate, locked = cam.locked}
	cam.locked = true
	cam.auto_orbit = false
	cam.ease_rate = rate
	cam.look_from(dir, altitude, heading, tilt)


func release_camera() -> void:
	var cam: PlanetCamera = main.get("camera")
	if cam == null or _cam_restore.is_empty():
		return
	cam.locked = _cam_restore.locked
	cam.ease_rate = _cam_restore.ease_rate
	_cam_restore = {}


## The camera heading that looks from `from_dir` toward `to_dir` (both directions from the centre).
static func heading_toward(from_dir: Vector3, to_dir: Vector3) -> float:
	var up := to_dir.normalized()
	var ref := Vector3.UP if absf(up.y) < 0.98 else Vector3.FORWARD
	var north := (ref - up * ref.dot(up)).normalized()
	var along := up - from_dir.normalized()
	along = (along - up * along.dot(up)).normalized()
	return north.signed_angle_to(along, up)


# --- Mission complete ----------------------------------------------------------------------------

## The menus' mission complete screen when it exists (waits for Continue), else a toast. `lines` are
## short "Label: value" rows; `subtitle` is a line of story.
func show_complete(heading: String, lines: Array, subtitle := "") -> void:
	var scr := _complete_screen(heading, lines, subtitle)
	if scr and scr.has_method("show_complete"):
		complete_screen = scr
		note("mission", "complete screen")
		if scr.has_signal("continue_pressed"):
			await scr.continue_pressed
		complete_screen = null
		return
	celebrate("%s: complete" % heading)
	note("mission", "summary: %s" % subtitle)
	for l in lines:
		note("mission", "summary: %s" % l)


## Opens the screen: an autoload node, or the class's static open(), or a new instance.
func _complete_screen(heading: String, lines: Array, subtitle: String) -> Object:
	var root := get_tree().root
	var node := root.get_node_or_null("MissionCompleteScreen")
	if node and node.has_method("show_complete"):
		node.call("show_complete", heading, lines, subtitle)
		return node
	var path := ""
	for g in ProjectSettings.get_global_class_list():
		if g["class"] == &"MissionCompleteScreen":
			path = g.path
	if path == "":
		for p: String in COMPLETE_SCREEN_PATHS:
			if ResourceLoader.exists(p):
				path = p
	if path == "":
		return null
	var script := load(path) as Script
	for m in script.get_script_method_list():
		if m.name == "open":
			return script.call("open", heading, lines, subtitle)
	var scr: Object = script.new()
	if scr is Node:
		var parent := Shot.ui_parent()
		if not (scr is CanvasLayer):
			var layer := CanvasLayer.new()
			layer.layer = 20
			parent.add_child(layer)
			parent = layer
		parent.add_child(scr)
	if scr.has_method("show_complete"):
		scr.call("show_complete", heading, lines, subtitle)
	return scr


func note(step: Variant, event: String) -> void:
	var line := "[%7.1f] %s %s" % [clock, step, event]
	history.append(line)
	print("[mission] ", line)


func _exit_tree() -> void:
	# Leaving mid-mission (quit to title): nothing stays locked or held.
	if mission and mission.has_method("cleanup"):
		mission.call("cleanup")
	locked.clear()
	_apply_locks()
	release_camera()
	_restore_day()
