extends Node3D
## Dialogue test: checks the script and the voice pools, then plays a scripted exchange (the echo, the
## Shrine Keeper, a child's bark, a hint, a queue, a skip, a stop) and prints what was said and heard.
##   godot --headless --path game res://scenes/dev/dialogue_test.tscn            (logic and audio checks)
##   godot --path game res://scenes/dev/dialogue_test.tscn -- --real-ui          (watch it in GameUI, listen)
## `-- --quick` skips each line after 0.6 s (as a player clicking through); `-- --validate` only checks
## the data. Exits with code 1 when a check fails.

const Lines := preload("res://src/narrative/lines.gd")
const VoiceBank := preload("res://src/narrative/voice_bank.gd")

var _fails := 0
var _quick := false
var _fake: FakeUI
var _said: Array[Dictionary] = []


## Stands in for GameUI: records what it is asked to show; a line ends after its duration (or
## `skip_after` seconds), like a player reading or clicking through.
class FakeUI extends Node:
	signal say_done
	var says: Array[Dictionary] = []
	var bubbles: Array[Dictionary] = []
	var hides := 0
	var skip_after := 0.0
	var _seq := 0

	func say(speaker_name: String, text: String, portrait: Texture2D = null, style := &"villager", duration := 0.0) -> void:
		_seq += 1
		var mine := _seq
		says.append({"name": speaker_name, "text": text, "portrait": portrait, "style": style, "duration": duration})
		print("  [say %s] %s: %s  (%.1f s%s)" % [style, speaker_name, text, duration, ", portrait" if portrait else ""])
		var wait := duration if skip_after <= 0.0 else minf(duration, skip_after)
		await get_tree().create_timer(wait).timeout
		if mine == _seq:
			say_done.emit()

	func hide_say() -> void:
		hides += 1
		_seq += 1

	func bubble(text: String, world_pos: Vector3, duration := 3.0) -> void:
		bubbles.append({"text": text, "pos": world_pos, "duration": duration})
		print("  [bubble] %s  at %s (%.1f s)" % [text, world_pos, duration])


func _ready() -> void:
	var args := OS.get_cmdline_user_args()
	_quick = "--quick" in args
	var cam := Camera3D.new()  # the listener for positional voices
	add_child(cam)
	cam.make_current()
	await get_tree().process_frame
	_validate()
	if not "--validate" in args:
		if not "--real-ui" in args:
			_fake = FakeUI.new()
			add_child(_fake)
			Dialogue.ui = _fake
			if _quick:
				_fake.skip_after = 0.6
		Dialogue.line_started.connect(func(sp: StringName, text: String) -> void:
			_said.append({"speaker": sp, "text": text, "clip": Dialogue.current.get("clip", ""),
				"playing": _voice_playing(), "emotion": Dialogue.current.get("emotion", &"")}))
		await _exchange()
	print("dialogue_test: %s (%d failed checks)" % ["PASS" if _fails == 0 else "FAIL", _fails])
	get_tree().quit(1 if _fails else 0)


func _check(ok: bool, what: String) -> void:
	if not ok:
		_fails += 1
		print("  FAIL: ", what)


func _voice_playing() -> bool:
	var bank := Dialogue.get_node_or_null(^"Voices")
	return bank != null and bank.call(&"line_playing")


func _muted() -> bool:
	return Sfx.is_muted()


# --- Data ---

func _validate() -> void:
	print("== data")
	_check(AudioServer.get_bus_index(&"Voices") >= 0, "a Voices bus")
	var keys: Array = Dialogue._lines.keys()
	print("  %d lines in the script" % keys.size())
	_check(keys.size() > 80, "the script has its lines")
	var known := [&"greet", &"happy", &"worried", &"question", &"thanks", &"awe", &"calm", &"stir", &"warm", &"sorrow", &"urgent"]
	var bank: Node = Dialogue.get_node(^"Voices")
	var by_speaker := {}
	for key: String in keys:
		var e: Dictionary = Dialogue.entry(key)
		var tag: StringName = Lines.split_tag(e.text)[1]
		_check(tag == &"" or tag in known, "%s: unknown emotion {%s}" % [key, tag])
		_check(Dialogue.speakers.has(e.speaker), "%s: unknown speaker %s" % [key, e.speaker])
		if key.begins_with("objective.") or key.begins_with("mission."):
			_check(tag == &"", "%s: UI text has no tag" % key)
			continue
		var voice: StringName = Dialogue.speaker_info(e.speaker).get("voice", &"")
		_check(voice != &"" and bank.call(&"has_voice", voice), "%s: speaker %s has a voice" % [key, e.speaker])
		by_speaker[e.speaker] = by_speaker.get(e.speaker, 0) + 1
	print("  lines per speaker: ", by_speaker)
	# Every clip in the manifest exists, and every pool covers every emotion.
	bank.call(&"load_manifest")
	var pools: Dictionary = bank.get(&"_pools")
	for voice: StringName in pools:
		if voice == &"villager":
			continue
		var emotions := {}
		var total := 0.0
		for c: Dictionary in pools[voice]:
			_check(ResourceLoader.exists(VoiceBank.DIR + c.file), "clip %s exists" % c.file)
			emotions[c.emotion] = emotions.get(c.emotion, 0) + 1
			total += c.duration
		var need: Array = [&"short", &"medium", &"stir", &"question", &"urgent", &"warm", &"sorrow"] if voice == &"echo" \
			else [&"greet", &"happy", &"worried", &"question", &"thanks", &"awe", &"calm"]
		if voice == &"echo_voice":
			# M7 liora: the echo's spoken voice has a clip for every echo line, plus generic phrases.
			need = [&"calm", &"warm", &"worried", &"question", &"sorrow", &"urgent"]
			var keyed := {}
			for c: Dictionary in pools[voice]:
				if c.key != "":
					keyed[c.key] = true
			for key: String in Dialogue._lines.keys():
				if Dialogue.entry(key).speaker == &"echo":
					_check(keyed.has(key), "echo line %s has its own voice clip" % key)
		for e: StringName in need:
			_check(emotions.has(e), "%s has %s clips" % [voice, e])
		print("  voice %-11s %3d clips, %5.1f s: %s" % [voice, pools[voice].size(), total, emotions])
	for id: StringName in [&"echo", &"keeper", &"elder", &"child", &"gatherer"]:
		if Dialogue.portrait(id) == null:
			print("  (no portrait yet for %s: the HUD part makes assets/ui/portraits/%s.png)" % [id, id])
	# Which clip each story line would get.
	for group: String in ["arrival", "shrine.meet", "awakening"]:
		for e: Dictionary in Dialogue.sequence(group):
			var parts: Array = Lines.split_tag(e.text)
			var voice: StringName = Dialogue.speaker_info(e.speaker).voice
			var clip: Dictionary = bank.call(&"pick", voice, parts[1] if parts[1] != &"" else &"calm", parts[0], false, Dialogue.line_time(parts[0]) + 1.0,
				e.key if e.speaker == &"echo" else "")
			print("  %-16s %-7s {%s} -> %s (%.1f s)" % [e.key, e.speaker, parts[1], clip.get("file", "-"), clip.get("duration", 0.0)])
	# GameSettings' static vars are readable the way Dialogue reads them.
	var gs: Script = load("res://src/ui/game_settings.gd")
	_check(gs != null and gs.get(&"music") != null, "GameSettings static vars are readable")
	print("  GameSettings: voices=%s subtitles=%s" % [gs.get(&"voices"), gs.get(&"subtitles")])


# --- The exchange ---

func _exchange() -> void:
	var muted := _muted()
	print("== exchange (voices %s)" % ("muted" if muted else "on"))
	# 1. The echo stirs: flat, a stir gesture.
	await Dialogue.say_line("arrival.1")
	var l: Dictionary = _said.back()
	# M7 liora: the echo speaks the line with its own clip (the Old Tongue), the chimes only as a fallback.
	_check(l.speaker == &"echo" and String(l.clip) == "echo_voice/arrival_1.ogg", "the echo speaks arrival.1 with its own voice (%s)" % l.clip)
	_check(Dialogue.speakers.has(&"echo") and Dialogue._bank.pick(&"echo", &"calm", "A line nobody wrote a voice for.", false, 6.0, "").get("file", "").begins_with("echo_voice/any_"),
		"an echo line without its own clip gets a generic spoken phrase")
	_check(muted or l.playing, "the echo is heard")
	if _fake:
		var s: Dictionary = _fake.says.back()
		_check(s.style == &"echo" and s.name == "The Echo" and not "{" in s.text, "GameUI.say gets the echo style, name and clean text")
	# 2. The Shrine Keeper, standing at the shrine: positional, three lines in order.
	var keeper_at := Vector3(6.0, 0.0, -8.0)
	Dialogue.place(&"keeper", keeper_at)
	var n := _said.size()
	var done := [false]
	Dialogue.finished.connect(func() -> void: done[0] = true, CONNECT_ONE_SHOT)
	await Dialogue.play_sequence("shrine.meet")
	_check(done[0], "play() emits finished")
	_check(_said.size() == n + 3, "the keeper says three lines")
	for i in range(n, _said.size()):
		_check(String(_said[i].clip).begins_with("keeper/"), "the keeper's own voice (%s)" % _said[i].clip)
		_check(muted or _said[i].playing, "the keeper is heard")
	var p3d: AudioStreamPlayer3D = Dialogue.get_node(^"Voices/LineVoice3D")
	_check(muted or p3d.global_position.is_equal_approx(keeper_at), "her voice comes from the shrine")
	_check(String(_said[n + 1].clip).begins_with("keeper/worried"), "a worried line gets a worried clip (%s)" % _said[n + 1].clip)
	# 3. A child's bark: a bubble and a short voice in the world.
	var child_at := Vector3(-3.0, 0.0, -5.0)
	var ok := Dialogue.bark(&"child", "", child_at)
	_check(ok, "the child barks")
	_check(not Dialogue.bark(&"child", "", child_at), "not twice within the cooldown")
	if _fake:
		_check(not _fake.bubbles.is_empty() and _fake.bubbles.back().pos == child_at, "the bark shows a bubble at the child")
	await get_tree().create_timer(0.1).timeout
	_check(muted or Dialogue.get_node(^"Voices").call(&"barks_playing") == 1, "the bark is heard")
	await get_tree().create_timer(1.6).timeout
	# 4. A hint, in turn: hint.rain.1 then hint.rain.2.
	var h1 := await Dialogue.hint("rain")
	var h2 := await Dialogue.hint("rain")
	_check(h1 == Dialogue.text_of("hint.rain.1") and h2 == Dialogue.text_of("hint.rain.2"), "hints come in order")
	# 5. Lines wait their turn: two says at once play one after the other.
	n = _said.size()
	Dialogue.say(&"gatherer", "{happy}Ha! Mud on my feet again.")
	await Dialogue.say(&"elder", "{calm}Hmph.")
	_check(_said.size() == n + 2 and _said[n].speaker == &"gatherer" and _said[n + 1].speaker == &"elder", "queued lines keep their order")
	# 6. Skipping: the UI ends a line early, the voice fades out.
	if _fake:
		_fake.skip_after = 0.3
		await Dialogue.say(&"keeper", "{greet}Ah, there you are! The tree said you would come. It said so very quietly, but it said so.")
		await get_tree().create_timer(0.4).timeout
		_check(not _voice_playing(), "a skipped line's voice fades out")
		_fake.skip_after = 0.6 if _quick else 0.0
	# 7. stop() in the middle of a sequence: it ends, the queue empties, the box hides.
	done[0] = false
	Dialogue.finished.connect(func() -> void: done[0] = true, CONNECT_ONE_SHOT)
	Dialogue.play_sequence("awakening")
	await get_tree().create_timer(1.0).timeout
	Dialogue.stop()
	await get_tree().process_frame
	await get_tree().process_frame
	_check(done[0] and not Dialogue.busy, "stop() ends a sequence")
	await get_tree().create_timer(0.3).timeout
	_check(not _voice_playing(), "stop() silences the voice")
	print("== said")
	for s: Dictionary in _said:
		print("  %-9s %-28s %s" % [s.speaker, s.clip, s.text])
