extends Node
## Dialogue (autoload): who says what, with their voice. A speaker id maps to a name, a portrait and a
## voice (the fallen god's echo speaks in ethereal chimes; villagers in a gibberish Bloom tongue), and
## the text appears through GameUI. See the plan of milestone 5 ("Narrative and voices").
##
##   await Dialogue.say(&"keeper", "{worried}The wells are low.", keeper_pos)   one line, voiced
##   await Dialogue.say_line("shrine.meet.1")                                    a line from the script
##   await Dialogue.play(Dialogue.sequence("arrival"))                           arrival.1, arrival.2, ...
##   Dialogue.bark(&"child", "", child_pos)                                      a random bark.child.* bubble
##   await Dialogue.hint("rain")                                                 the next hint.rain.* (echo)
##   Dialogue.place(&"keeper", keeper_node)                                      her lines come from there
##   Dialogue.stop()                                                             silence, drop queued lines
##
## The script is assets/narrative/lines.json (see src/narrative/lines.gd). A text may start with an
## {emotion} tag (greet, happy, worried, question, thanks, awe, calm; the echo also stir, warm, sorrow,
## urgent) that picks the voice clip and is never shown. Lines wait their turn: a say() while another
## line is showing starts when it ends. Voices play on the Voices bus and are silent under the Shot
## autoload or `--mute`; the text still shows. Settings: GameSettings.voices (0..1, the bus volume) and
## GameSettings.subtitles (false hides barks' bubbles; story lines always show, they carry the
## instructions) are read when present.

const Speakers := preload("res://src/narrative/speakers.gd")
const Lines := preload("res://src/narrative/lines.gd")
const VoiceBank := preload("res://src/narrative/voice_bank.gd")

signal line_started(speaker: StringName, text: String)
signal line_finished(speaker: StringName, text: String)
signal finished
signal bark_started(speaker: StringName, text: String, at: Vector3)

const BUS := &"Voices"
const SETTINGS_SCRIPT := "res://src/ui/game_settings.gd"
## Reading time of a line: LINE_BASE + characters / READ_CPS seconds, within LINE_MIN..LINE_MAX, and
## never shorter than its voice plus VOICE_PAD.
const READ_CPS := 16.0
const LINE_BASE := 1.0
const LINE_MIN := 2.4
const LINE_MAX := 12.0
const VOICE_PAD := 0.5
## When GameUI never answers say() with say_done, a line ends this long after its time anyway.
const UI_GRACE := 20.0
const BARK_COOLDOWN := 4.0  ## seconds before the same speaker barks again
const MAX_BARKS := 3        ## barks heard at once

var busy := false
## The UI that shows lines (GameUI by default). Tests put a stand-in here: say(name, text, portrait,
## style, duration) and a say_done signal, bubble(text, pos, duration), hide_say().
var ui: Node = null
var subtitles := true
## The line being shown: {speaker, text, emotion, clip, duration}; {} between lines.
var current := {}

var speakers := {}
var _lines: Lines
var _bank: VoiceBank
var _places := {}     # speaker -> Vector3 or Node3D
var _portraits := {}  # speaker -> Texture2D or null
var _queue: Array[int] = []
var _next_ticket := 0
var _epoch := 0
var _bark_cool := {}  # speaker -> msec
var _settings: Script
var _voices_volume := -1.0
var _owner := -1  # the ticket whose line holds the voice and `current`


func _ready() -> void:
	process_mode = Node.PROCESS_MODE_ALWAYS  # lines keep their place in the queue while paused
	speakers = Speakers.ALL.duplicate(true)
	_lines = Lines.new()
	_ensure_bus()
	_bank = VoiceBank.new()
	_bank.name = "Voices"
	add_child(_bank)
	if ResourceLoader.exists(SETTINGS_SCRIPT):
		_settings = load(SETTINGS_SCRIPT)
	_apply_settings()


# --- The script ---

## A line's text from the script (with its {emotion} tag, which say() and bark() read and strip). A group
## key (`bark.child`) picks one of its numbered lines at random. Unknown keys return the key itself.
func line(key: String) -> String:
	var e := _lines.entry(key)
	return e.text if not e.is_empty() else key


## The text of a script line without its tag, for UI that shows it directly (objectives, toasts).
func text_of(key: String) -> String:
	return Lines.split_tag(line(key))[0]


## {key, speaker, text} for a key or a random member of a group; {} if unknown.
func entry(key: String) -> Dictionary:
	return _lines.entry(key)


## The numbered lines of a group in order (`arrival` -> arrival.1, arrival.2, ...), for play().
func sequence(group: String) -> Array:
	return _lines.sequence(group)


func has_line(key: String) -> bool:
	return _lines.has(key)


# --- Speaking ---

## Says one line and waits until it is done (await Dialogue.say(...)). `at` = world position for
## positional voices (villagers); Vector3.INF = the speaker's place() if any, else not positional.
## The echo is never positional.
func say(speaker: StringName, text: String, at := Vector3.INF) -> void:
	var ticket := _next_ticket
	_next_ticket += 1
	_queue.append(ticket)
	while _queue.has(ticket) and _queue[0] != ticket:
		await get_tree().process_frame
	if not _queue.has(ticket):
		return  # stop() dropped it
	busy = true
	await _speak(speaker, text, at, ticket)
	_queue.erase(ticket)
	busy = not _queue.is_empty()


## Says a line from the script by key (or a random one of a group), by its own speaker.
func say_line(key: String, at := Vector3.INF) -> void:
	var e := _lines.entry(key)
	if e.is_empty():
		push_warning("Dialogue: no line '%s'" % key)
		return
	await say(e.speaker, e.text, at)


## Plays lines in order: [{speaker, text, at (optional: Vector3 or Node3D)}] or script keys
## ("arrival.1"). Emits `finished` at the end, also when stop() cut it short.
func play(lines: Array) -> void:
	var epoch := _epoch
	for l: Variant in lines:
		if epoch != _epoch:
			break
		if l is String or l is StringName:
			await say_line(String(l))
		elif l is Dictionary:
			await say(StringName(l.get("speaker", &"system")), String(l.get("text", "")), _to_pos(l.get("at", Vector3.INF)))
	finished.emit()


## Plays a group of the script in order (await Dialogue.play_sequence("shrine.meet")).
func play_sequence(group: String) -> void:
	await play(sequence(group))


## Says the next hint of a step (hint.<step>.1, .2, ... in turn) through the echo. Returns its text.
func hint(step: String) -> String:
	var group := step if step.begins_with("hint.") else "hint." + step
	var e := _lines.next_hint(group)
	if e.is_empty():
		return ""
	await say(e.speaker, e.text)
	return Lines.split_tag(e.text)[0]


## Silences the current line, hides it and drops every queued line (a running play() ends).
func stop() -> void:
	_epoch += 1
	_queue.clear()
	busy = false
	current = {}
	_owner = -1
	if _bank:
		_bank.stop_line()
	var u := _ui()
	if u and u.has_method(&"hide_say"):
		u.call(&"hide_say")


## A short line from someone in the world, shown as a bubble with a quick voice (does not block).
## An empty `text` picks a random bark.<speaker>.* line. Returns false when skipped (the same speaker
## barked moments ago, or MAX_BARKS are already talking).
func bark(speaker: StringName, text: String, at: Vector3) -> bool:
	_apply_settings()
	if text == "":
		text = _lines.entry("bark.%s" % speaker).get("text", "")
		if text == "":
			return false
	var now := Time.get_ticks_msec()
	if now < int(_bark_cool.get(speaker, 0)) or _bank.barks_playing() >= MAX_BARKS:
		return false
	var parts := Lines.split_tag(text)
	var shown: String = parts[0]
	var emotion: StringName = parts[1] if parts[1] != &"" else Lines.guess_emotion(shown)
	var info := speaker_info(speaker)
	var voice: StringName = info.get("voice", &"")
	var length := 0.0
	if voice != &"" and _bank.has_voice(voice):
		length = _bank.play_bark(_bank.pick(voice, emotion, shown, true, bubble_time(shown)), at)
	_bark_cool[speaker] = now + int(BARK_COOLDOWN * 1000.0)
	var u := _ui()
	if subtitles and u and u.has_method(&"bubble"):
		u.call(&"bubble", shown, at, maxf(bubble_time(shown), length + 0.4))
	bark_started.emit(speaker, shown, at)
	return true


## How long a bark's bubble stays up.
func bubble_time(text: String) -> float:
	return clampf(1.6 + text.length() / READ_CPS, 2.5, 7.0)


## How long a line stays up: reading time, at least its voice plus a breath.
func line_time(text: String, voice_length := 0.0) -> float:
	var t := clampf(LINE_BASE + text.length() / READ_CPS, LINE_MIN, LINE_MAX)
	return maxf(t, voice_length + VOICE_PAD)


# --- Speakers ---

## {name, style, voice, portrait} of a speaker (unknown ids speak as a silent system line).
func speaker_info(id: StringName) -> Dictionary:
	return speakers.get(id, {"name": String(id).capitalize(), "style": &"system", "voice": &"", "portrait": ""})


func register_speaker(id: StringName, info: Dictionary) -> void:
	var base: Dictionary = speakers.get(id, {"name": String(id).capitalize(), "style": &"villager", "voice": &"", "portrait": ""})
	base.merge(info, true)
	speakers[id] = base
	_portraits.erase(id)


func set_speaker_name(id: StringName, display_name: String) -> void:
	register_speaker(id, {"name": display_name})


## The portrait at res://assets/ui/portraits/<portrait>.png, or null.
func portrait(id: StringName) -> Texture2D:
	if not _portraits.has(id):
		var file: String = speaker_info(id).get("portrait", "")
		var path := Speakers.PORTRAITS + file + ".png"
		_portraits[id] = load(path) as Texture2D if file != "" and ResourceLoader.exists(path) else null
	return _portraits[id]


## Where a speaker stands, for their voice: a Vector3, or a Node3D followed as it moves; null clears.
func place(id: StringName, where: Variant) -> void:
	if where == null:
		_places.erase(id)
	else:
		_places[id] = where


func position_of(id: StringName) -> Vector3:
	return _to_pos(_places.get(id, Vector3.INF))


# --- Internals ---

func _speak(speaker: StringName, text: String, at: Vector3, ticket: int) -> void:
	_apply_settings()
	if _lines.has(text) and not " " in text:
		text = _lines.entry(text).text  # a script key passed as text
	var info := speaker_info(speaker)
	var parts := Lines.split_tag(text)
	var shown: String = parts[0]
	var emotion: StringName = parts[1] if parts[1] != &"" else Lines.guess_emotion(shown)
	var style: StringName = info.get("style", &"villager")
	var echo := style == &"echo"
	if not at.is_finite() and not echo:
		at = position_of(speaker)
	var voice: StringName = info.get("voice", &"")
	# Milestone 7: the echo speaks each script line with its own clip (VoiceBank finds it by the line's key).
	var key := _lines.key_of(text) if echo else ""
	var clip := _bank.pick(voice, emotion, shown, false, line_time(shown) + 1.0, key) if voice != &"" else {}
	var length := _bank.play_line(clip, Vector3.INF if echo else at, echo)
	var duration := line_time(shown, length)
	_owner = ticket
	current = {"speaker": speaker, "text": shown, "emotion": emotion, "clip": clip.get("file", ""), "duration": duration, "key": key}
	line_started.emit(speaker, shown)
	var state := {"done": false}
	var on_done := func() -> void: state.done = true
	var u := _ui()
	var limit := duration
	if u and u.has_signal(&"say_done") and u.has_method(&"say"):
		u.connect(&"say_done", on_done, CONNECT_ONE_SHOT)
		u.call(&"say", String(info.get("name", "")), shown, portrait(speaker), style, duration)
		limit = duration + UI_GRACE
	var t := 0.0
	while _queue.has(ticket) and not state.done and t < limit:
		await get_tree().process_frame
		if not get_tree().paused:
			t += get_process_delta_time()
	if u and u.is_connected(&"say_done", on_done):
		u.disconnect(&"say_done", on_done)
	if _owner == ticket:  # (after a stop() the voice may already belong to the next line)
		_bank.stop_line()  # skipped early: fade the voice out (a no-op when it has ended)
		current = {}
		_owner = -1
	line_finished.emit(speaker, shown)


func _ui() -> Node:
	if ui and is_instance_valid(ui):
		return ui
	return get_node_or_null(^"/root/GameUI")


static func _to_pos(v: Variant) -> Vector3:
	if v is Vector3:
		return v
	if typeof(v) == TYPE_OBJECT and is_instance_valid(v) and v is Node3D and (v as Node3D).is_inside_tree():
		return (v as Node3D).global_position
	return Vector3.INF


func _ensure_bus() -> void:
	if AudioServer.get_bus_index(BUS) >= 0:
		return
	var i := AudioServer.bus_count
	AudioServer.add_bus(i)
	AudioServer.set_bus_name(i, BUS)
	AudioServer.set_bus_send(i, &"Master")


## Reads GameSettings.voices / .subtitles when the settings have them (static vars).
func _apply_settings() -> void:
	if _settings == null:
		return
	var v: Variant = _settings.get(&"voices")
	if v is float or v is int:
		set_voices_volume(float(v))
	var s: Variant = _settings.get(&"subtitles")
	if s is bool:
		subtitles = s


## The Voices bus level, 0..1 (as GameSettings.music and .ambience).
func set_voices_volume(v: float) -> void:
	if is_equal_approx(v, _voices_volume):
		return
	_voices_volume = v
	var i := AudioServer.get_bus_index(BUS)
	if i >= 0:
		AudioServer.set_bus_volume_db(i, linear_to_db(maxf(v, 0.0001)))
		AudioServer.set_bus_mute(i, v <= 0.001)
