extends Node
## The voices behind Dialogue: picks a clip from a speaker's pool by emotion and line length, and plays
## it on the Voices bus. Clips are listed in assets/audio/voices/voices.json (written by
## art/audio/voices.py and voices_echo.py) and loaded the first time they are needed.
##
## The echo (Milestone 7): `echo_voice` (art/audio/voices_echo_tongue.py), a mystic woman speaking the Old
## Tongue over a faint shimmer of chimes, one clip per echo line of the script (`key`) plus a few generic
## phrases (by emotion and size s/m, for echo lines written later); the M5 chimes (`echo`) are the fallback.
##
## Villager clips: {emotion: greet|happy|worried|question|thanks|awe|calm, size: s (~1 s) | m (~2-3 s) |
## l (~4-6 s), named}. `named` clips say the heroine's name, Liora, the one real word in the Bloom tongue:
## they play only for lines whose text says it (and those lines prefer them). Echo clips: kinds short, medium and the gestures stir, question, urgent, warm, sorrow.
## A line's voice is heard once at its start, like the Sims: it carries the mood, the text the meaning.
##
## Players: one `line` voice at a time (a new line or stop() fades the old one out), flat for the echo and
## panned without distance fade for villagers in dialogue; plus a small pool for barks, which fade with
## distance like other world sounds. Silent while the Shot autoload is active or with `--mute` (Sfx rules).

const DIR := "res://assets/audio/voices/"
const MANIFEST := DIR + "voices.json"
const BUS := &"Voices"
## The echo's spoken pool (Milestone 7).
const ECHO_VOICE := &"echo_voice"

## Lines up to this many characters get a short clip, up to LONG_CHARS a medium one, longer ones a long one.
const SHORT_CHARS := 34
const LONG_CHARS := 84
## The echo's lines up to this many characters get a short phrase, longer ones a medium phrase.
const ECHO_SHORT_CHARS := 48
## When a speaker has no clip of an emotion, these are tried in order (then calm, then anything).
const FALLBACK := {
	&"stir": [&"awe"], &"warm": [&"thanks", &"happy"], &"sorrow": [&"worried"], &"urgent": [&"worried", &"question"],
	&"greet": [&"happy"], &"thanks": [&"happy", &"greet"], &"awe": [&"happy"], &"worried": [&"question"],
	&"happy": [&"greet"], &"question": [], &"calm": [],
}
## For the echo: which gesture an emotion asks for (others go by length: short or medium).
const ECHO_KIND := {
	&"stir": &"stir", &"question": &"question", &"urgent": &"urgent", &"warm": &"warm", &"thanks": &"warm",
	&"sorrow": &"sorrow",
}
## The word the `named` clips say.
const NAME := "Liora"
const PITCH_SPREAD := 0.03
const PITCH_SPREAD_ECHO := 0.015
const RECENT := 8             # clips of a voice remembered, to avoid repeating them
const BARK_PLAYERS := 4
const BARK_UNIT_SIZE := 18.0  # m at full level; -6 dB per doubling beyond
const FADE_OUT := 0.18

var volume_db := 0.0  ## added to every voice (the bus carries the player's setting)

var _pools := {}      # voice id -> Array[Dictionary] (manifest clips)
var _streams := {}    # file -> AudioStream
var _recent := {}     # voice id -> Array[String]
var _line_flat: AudioStreamPlayer
var _line_3d: AudioStreamPlayer3D
var _barks: Array[AudioStreamPlayer3D] = []
var _fade: Tween
var _loaded := false


func _ready() -> void:
	process_mode = Node.PROCESS_MODE_PAUSABLE  # voices pause with the game
	var bus := BUS if AudioServer.get_bus_index(BUS) >= 0 else &"Master"
	_line_flat = AudioStreamPlayer.new()
	_line_flat.name = "LineVoice"
	_line_flat.bus = bus
	add_child(_line_flat)
	_line_3d = AudioStreamPlayer3D.new()
	_line_3d.name = "LineVoice3D"
	_line_3d.bus = bus
	_line_3d.attenuation_model = AudioStreamPlayer3D.ATTENUATION_DISABLED  # panned, never too far to hear
	_line_3d.panning_strength = 0.6
	_line_3d.doppler_tracking = AudioStreamPlayer3D.DOPPLER_TRACKING_DISABLED
	add_child(_line_3d)
	for i in BARK_PLAYERS:
		var p := AudioStreamPlayer3D.new()
		p.name = "Bark%d" % i
		p.bus = bus
		p.unit_size = BARK_UNIT_SIZE
		p.attenuation_model = AudioStreamPlayer3D.ATTENUATION_INVERSE_DISTANCE
		p.max_distance = 0.0
		p.attenuation_filter_cutoff_hz = 5000.0
		p.doppler_tracking = AudioStreamPlayer3D.DOPPLER_TRACKING_DISABLED
		add_child(p)
		_barks.append(p)


static func is_muted() -> bool:
	return Sfx.is_muted()


## The pools from the manifest: {voice id: {voice, kind, clips: [{file, emotion, size, duration}]}}.
func load_manifest() -> void:
	if _loaded:
		return
	_loaded = true
	if not FileAccess.file_exists(MANIFEST):
		push_warning("VoiceBank: no %s" % MANIFEST)
		return
	var data: Variant = JSON.parse_string(FileAccess.get_file_as_string(MANIFEST))
	if not data is Dictionary:
		push_warning("VoiceBank: can't read %s" % MANIFEST)
		return
	for vid: String in data:
		var clips: Array = data[vid].get("clips", [])
		var pool: Array[Dictionary] = []
		for c: Dictionary in clips:
			pool.append({"file": String(c.file), "emotion": StringName(c.get("emotion", "")),
				"size": StringName(c.get("size", "")), "duration": float(c.get("duration", 0.0)),
				"named": bool(c.get("named", false)), "key": String(c.get("key", ""))})
		_pools[StringName(vid)] = pool
	_pools[&"villager"] = (_pools.get(&"villager_f", []) as Array) + (_pools.get(&"villager_m", []) as Array)


func has_voice(voice: StringName) -> bool:
	load_manifest()
	return not (_pools.get(voice, []) as Array).is_empty()


## Picks a clip for a line: {file, emotion, size, duration, named, key} or {} when the voice has none.
## `bark` asks for the shortest clips; clips longer than `max_length` seconds (the line's reading time)
## are avoided when shorter ones of the same mood exist. Clips heard lately come last. For the echo, `key`
## (the line's script key) picks the line's own spoken clip.
func pick(voice: StringName, emotion: StringName, text: String, bark := false, max_length := INF, key := "") -> Dictionary:
	load_manifest()
	var pool: Array = _pools.get(voice, [])
	if voice == &"echo":
		var spoken: Array = _pools.get(ECHO_VOICE, [])
		if key != "":
			for c: Dictionary in spoken:
				if c.key == key:
					return c
		var generic := spoken.filter(func(c: Dictionary) -> bool: return c.key == "")
		if not generic.is_empty():
			# A line without a clip of its own: a phrase of its mood and length (history under echo_voice).
			pool = generic
			voice = ECHO_VOICE
	if pool.is_empty():
		return {}
	var candidates: Array = []
	if voice == &"echo":
		candidates = _echo_candidates(pool, emotion, text)
	elif voice == ECHO_VOICE:
		candidates = _villager_candidates(pool, emotion, text, bark)
	else:
		var plain := pool.filter(func(c: Dictionary) -> bool: return not c.named)
		if NAME in text:
			var named := pool.filter(func(c: Dictionary) -> bool: return c.named)
			candidates = _villager_candidates(named, emotion, text, bark, true)
		if candidates.is_empty():
			candidates = _villager_candidates(plain, emotion, text, bark)
		pool = plain
	if candidates.is_empty():
		candidates = pool
	var short := candidates.filter(func(c: Dictionary) -> bool: return c.duration <= max_length)
	if short.is_empty():
		var shortest: Dictionary = candidates[0]
		for c: Dictionary in candidates:
			if c.duration < shortest.duration:
				shortest = c
		short = [shortest]
	candidates = short
	var history: Array = _recent.get(voice, [])
	var fresh := candidates.filter(func(c: Dictionary) -> bool: return not history.has(c.file))
	var clip: Dictionary
	if not fresh.is_empty():
		clip = fresh.pick_random()
	else:  # all heard lately: the one heard longest ago
		var oldest := history.size()
		for c: Dictionary in candidates:
			var i := history.find(c.file)
			if i < oldest:
				oldest = i
				clip = c
	history.erase(clip.file)
	history.append(clip.file)
	while history.size() > RECENT:
		history.pop_front()
	_recent[voice] = history
	return clip


func _echo_candidates(pool: Array, emotion: StringName, text: String) -> Array:
	var kind: StringName = ECHO_KIND.get(emotion, &"")
	if kind == &"" and text.strip_edges().ends_with("?"):
		kind = &"question"
	if kind != &"":
		var special := pool.filter(func(c: Dictionary) -> bool: return c.emotion == kind)
		if not special.is_empty():
			return special
	kind = &"short" if text.length() <= ECHO_SHORT_CHARS else &"medium"
	return pool.filter(func(c: Dictionary) -> bool: return c.emotion == kind)


## Clips of the emotion (or its fallbacks) closest to the line's length. `strict`: nothing rather than
## a clip of an unrelated emotion.
func _villager_candidates(pool: Array, emotion: StringName, text: String, bark: bool, strict := false) -> Array:
	var chain: Array = [emotion]
	chain.append_array(FALLBACK.get(emotion, []))
	chain.append(&"calm")
	var of_emotion: Array = []
	for e: StringName in chain:
		of_emotion = pool.filter(func(c: Dictionary) -> bool: return c.emotion == e)
		if not of_emotion.is_empty():
			break
	if of_emotion.is_empty():
		if strict:
			return []
		of_emotion = pool
	var n := text.length()
	var sizes: Array = [&"s", &"m", &"l"]
	if not bark and n > LONG_CHARS:
		sizes = [&"l", &"m", &"s"]
	elif not bark and n > SHORT_CHARS:
		sizes = [&"m", &"l", &"s"]
	elif bark and n > LONG_CHARS:
		sizes = [&"m", &"s"]
	for s: StringName in sizes:
		var fit := of_emotion.filter(func(c: Dictionary) -> bool: return c.size == s)
		if not fit.is_empty():
			return fit
	return of_emotion


func stream_of(clip: Dictionary) -> AudioStream:
	if clip.is_empty():
		return null
	var file: String = clip.file
	if not _streams.has(file):
		var path := DIR + file
		_streams[file] = load(path) as AudioStream if ResourceLoader.exists(path) else null
		if _streams[file] == null:
			push_warning("VoiceBank: missing %s" % path)
	return _streams[file]


## Plays a dialogue line's voice (replacing the one before). Returns its length in seconds (0 = silent).
func play_line(clip: Dictionary, at := Vector3.INF, echo := false) -> float:
	stop_line(0.08)
	var stream := stream_of(clip)
	if stream == null:
		return 0.0
	var pitch := randf_range(1.0 - PITCH_SPREAD_ECHO, 1.0 + PITCH_SPREAD_ECHO) if echo \
		else randf_range(1.0 - PITCH_SPREAD, 1.0 + PITCH_SPREAD)
	var length := stream.get_length() / pitch
	if is_muted():
		return length  # silent, but the timing stays the same as with sound
	if _fade:
		_fade.kill()
	if at.is_finite() and is_inside_tree():
		_line_3d.stream = stream
		_line_3d.volume_db = volume_db
		_line_3d.pitch_scale = pitch
		_line_3d.global_position = at
		_line_3d.play()
	else:
		_line_flat.stream = stream
		_line_flat.volume_db = volume_db
		_line_flat.pitch_scale = pitch
		_line_flat.play()
	return length


func line_playing() -> bool:
	return _line_flat.playing or _line_3d.playing


## Fades the line voice out (a skipped line, stop()).
func stop_line(fade := FADE_OUT) -> void:
	if not line_playing():
		return
	if _fade:
		_fade.kill()
	_fade = create_tween().set_parallel()
	for p: Node in [_line_flat, _line_3d]:
		if p.playing:
			_fade.tween_property(p, "volume_db", -60.0, fade)
	_fade.chain().tween_callback(func() -> void:
		_line_flat.stop()
		_line_3d.stop())


## A bark's voice in the world. Returns its length, or 0 when no player is free (barks never steal).
func play_bark(clip: Dictionary, at: Vector3) -> float:
	var stream := stream_of(clip)
	if stream == null:
		return 0.0
	var pitch := randf_range(1.0 - PITCH_SPREAD, 1.0 + PITCH_SPREAD)
	if is_muted():
		return stream.get_length() / pitch
	for p in _barks:
		if not p.playing:
			p.stream = stream
			p.volume_db = volume_db
			p.max_db = volume_db
			p.pitch_scale = pitch
			p.global_position = at
			p.play()
			return stream.get_length() / pitch
	return 0.0


func barks_playing() -> int:
	var n := 0
	for p in _barks:
		n += int(p.playing)
	return n
