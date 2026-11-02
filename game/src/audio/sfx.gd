class_name Sfx
extends RefCounted
## One-shot sound effects. Call from anywhere, no node needed:
##   Sfx.play(&"cast_tide")                          flat, in the head (UI and casting sounds)
##   Sfx.play(&"thunder", Vector3(40, 380, 10))       positional, world space
##   Sfx.play(&"sprout", pos, -6.0)                   with a volume offset in dB
## Ids are the file names in assets/audio/sfx/; `thunder` picks at random among `thunder_1`, `thunder_2`,
## and so on (any id with numbered variations works the same). Pitch varies slightly on every play.
## Silent under the same rules as Soundscape: while the Shot autoload is active, or with `--mute`.
## Plays on the SFX bus (game/default_bus_layout.tres), or Master if that is missing.

const DIR := "res://assets/audio/sfx/"
const BUS := &"SFX"
## Every id the game uses (the variations of an id are found by file name).
const IDS: Array[StringName] = [
	&"cast_tide", &"cast_stone", &"cast_ember", &"cast_bloom",
	&"thunder", &"uplift_rumble", &"volcano_erupt", &"lava_hiss", &"steam_hiss", &"sprout", &"spring_open",
	&"spell_select", &"spell_denied",
	# Milestone 6 spell feel: wind-up, whoosh and impact per element, the spells' signatures, worship.
	&"spell_windup_tide", &"spell_windup_stone", &"spell_windup_ember", &"spell_windup_bloom",
	&"spell_whoosh_tide", &"spell_whoosh_stone", &"spell_whoosh_ember", &"spell_whoosh_bloom",
	&"spell_impact_tide", &"spell_impact_stone", &"spell_impact_ember", &"spell_impact_bloom",
	&"rain_gather", &"spring_burst", &"seed_burst", &"uplift_crack", &"volcano_rumble",
	&"call_prayer", &"totem_place", &"mote_absorb",
	# M7 spells: the gentle rain's gather, Wetland, Rootbind (and its bridge), Liora setting off to cast.
	&"rain_gather_soft", &"wetland_rise", &"rootbind_grow", &"rootbind_bridge", &"spell_order",
]
## Interface sounds: they keep their pitch (almost).
const UI_IDS: Array[StringName] = [&"spell_select", &"spell_denied", &"ui_hover", &"ui_select", &"spell_order"]  # M7 spells: spell_order

## Positional sounds sit at full level up to UNIT_SIZE metres and fall off by 6 dB per doubling after that:
## about -10 dB at the 200 m of a high camera and -12 dB at 250 m, still audible across a 400 m planet.
## There is no max_distance, which would cut a sound off abruptly.
const UNIT_SIZE := 60.0
const POOL_3D := 16
const POOL_FLAT := 6
const PITCH_SPREAD := 0.05
const PITCH_SPREAD_UI := 0.02

static var _pool: _Pool
static var _variants := {}  # id -> Array[AudioStream]
static var _warned := {}
static var _muted := -1  # -1 unknown, 0 sound on, 1 silent


static func play(id: StringName, pos := Vector3.INF, volume_db := 0.0) -> void:
	if is_muted():
		return
	var streams := _streams_of(id)
	if streams.is_empty():
		return
	var pool := _get_pool()
	if pool == null:
		return
	var stream: AudioStream = streams[randi() % streams.size()]
	var spread := PITCH_SPREAD_UI if UI_IDS.has(id) else PITCH_SPREAD
	var pitch := randf_range(1.0 - spread, 1.0 + spread)
	pool.start(stream, pos, volume_db, pitch)


static func is_muted() -> bool:
	if _muted < 0:
		var tree := Engine.get_main_loop() as SceneTree
		if tree == null:
			return false  # too early to know; ask again next time
		var shot := tree.root.get_node_or_null("Shot")
		var shooting: bool = shot != null and shot.has_method("active") and shot.active()
		var flagged: bool = "--mute" in OS.get_cmdline_user_args() or "--mute" in OS.get_cmdline_args()
		_muted = 1 if (shooting or flagged) else 0
	return _muted == 1


## True if `id` has at least one sound file (callers fall back to an older sound otherwise).
static func has(id: StringName) -> bool:
	return not _streams_of_quiet(id).is_empty()


## Loads every sound and creates the players now (behind the loading screen), so the first cast doesn't
## hitch on file loading.
static func prewarm() -> void:
	for id in IDS:
		_streams_of_quiet(id)
	_get_pool()


## Length in seconds of the longest variation of `id` (0 if it has no sound); for tests and timing.
static func length_of(id: StringName) -> float:
	var longest := 0.0
	for s: AudioStream in _streams_of(id):
		longest = maxf(longest, s.get_length())
	return longest


static func _streams_of(id: StringName) -> Array:
	var found := _streams_of_quiet(id)
	if found.is_empty() and not _warned.has(id):
		_warned[id] = true
		push_warning("Sfx: no sound for '%s'" % id)
	return found


static func _streams_of_quiet(id: StringName) -> Array:
	if _variants.has(id):
		return _variants[id]
	var found := []
	var base := String(id)
	var candidates := [DIR + base + ".ogg"]
	for i in range(1, 10):
		candidates.append(DIR + "%s_%d.ogg" % [base, i])
	for path: String in candidates:
		if ResourceLoader.exists(path):
			var s := load(path) as AudioStream
			if s != null:
				found.append(s)
	_variants[id] = found
	return found


static func _get_pool() -> _Pool:
	if _pool != null and is_instance_valid(_pool):
		return _pool
	var tree := Engine.get_main_loop() as SceneTree
	if tree == null:
		return null
	_pool = _Pool.new()
	_pool.name = "SfxPool"
	# Deferred: the root may still be setting up its children when a scene's _ready plays something.
	tree.root.add_child.call_deferred(_pool)
	return _pool


## The players, under one node in the scene tree root. Oldest-first stealing when every player is busy.
class _Pool extends Node:
	var _players_3d: Array[AudioStreamPlayer3D] = []
	var _players_flat: Array[AudioStreamPlayer] = []
	var _bus := Sfx.BUS
	var _pending := []  # starts requested before the node joined the tree (end of the first frame)

	func _init() -> void:
		process_mode = Node.PROCESS_MODE_ALWAYS  # sounds finish even while the game is paused
		for i in Sfx.POOL_3D:
			var p := AudioStreamPlayer3D.new()
			p.unit_size = Sfx.UNIT_SIZE
			p.attenuation_model = AudioStreamPlayer3D.ATTENUATION_INVERSE_DISTANCE
			p.max_distance = 0.0
			p.attenuation_filter_cutoff_hz = 6000.0  # far sounds lose their top end, as in air
			p.doppler_tracking = AudioStreamPlayer3D.DOPPLER_TRACKING_DISABLED
			add_child(p)
			_players_3d.append(p)
		for i in Sfx.POOL_FLAT:
			var p := AudioStreamPlayer.new()
			add_child(p)
			_players_flat.append(p)

	func _ready() -> void:
		if AudioServer.get_bus_index(Sfx.BUS) == -1:
			_bus = &"Master"
		for p in _players_3d:
			p.bus = _bus
		for p in _players_flat:
			p.bus = _bus
		for args: Array in _pending:
			start.callv(args)
		_pending.clear()

	func start(stream: AudioStream, pos: Vector3, volume_db: float, pitch: float) -> void:
		if not is_node_ready():
			_pending.append([stream, pos, volume_db, pitch])
			return
		if pos.is_finite():
			var p := _free_3d()
			p.stream = stream
			p.volume_db = volume_db
			p.max_db = volume_db  # never louder than authored, however close the camera comes
			p.pitch_scale = pitch
			p.global_position = pos
			p.set_meta(&"t", Time.get_ticks_msec())
			p.play()
		else:
			var p := _free_flat()
			p.stream = stream
			p.volume_db = volume_db
			p.pitch_scale = pitch
			p.set_meta(&"t", Time.get_ticks_msec())
			p.play()

	func _free_3d() -> AudioStreamPlayer3D:
		var oldest := _players_3d[0]
		for p in _players_3d:
			if not p.playing:
				return p
			if int(p.get_meta(&"t", 0)) < int(oldest.get_meta(&"t", 0)):
				oldest = p
		return oldest

	func _free_flat() -> AudioStreamPlayer:
		var oldest := _players_flat[0]
		for p in _players_flat:
			if not p.playing:
				return p
			if int(p.get_meta(&"t", 0)) < int(oldest.get_meta(&"t", 0)):
				oldest = p
		return oldest
