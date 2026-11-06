class_name WorldSim
extends Node
## The living world: steps water, erosion, lava and the ecology on the GPU every frame, applies spell
## effects as brushes, and reads the state back for gameplay every couple of seconds.
##
## State (cubemaps, FACE_SIZE per face): height and surface (owned by PlanetData), water, sediment,
## flux, velocity, flow (PlanetSim), lava + lava_tmp + lava flux, eco + eco_tmp (float ecology: ash, life,
## soil moisture, fire), cover_f + cover_tmp (float: marsh, roots, fertile, ground water) published as the
## rgba8 cover (marsh, roots, fertile, damp), surface2 (basalt, wetness, heat, lava cover), and a change
## snapshot. An events buffer collects world reactions (steam, fire) between readbacks (WorldReactions).
## Shaders: erosion.glsl (water), brush.glsl, lava.glsl, eco.glsl, change.glsl. Rates: SpellPhysics.SIM.

signal started

## M7 (the plan of milestone 7): RAIN soaks (the soil drinks it; only a thin film runs off into hollows),
## WETLAND makes marsh (holds shallow pools, grows life fast, spreads along wet ground), ROOTBIND binds the
## soil against erosion. BRIDGE is the growing tip of a root bridge (add_bridge), not a spell brush.
## M8: ASH_WIND is the Stillness's ash front (AshWind, Mission 2): ash and wilting on dry, bare, unrooted land.
enum Brush { WATER, LIFE, UPLIFT, LAVA, CONE, RAIN, WETLAND, ROOTBIND, BRIDGE, ASH_WIND, STILLNESS }

const MAX_BRUSHES := 16
const READBACK_INTERVAL := 2.0
## Lava keeps flowing and cooling a while after its brush ends: the lava passes run this much longer (and
## as long as the readbacks still find lava or its heat).
const LAVA_LINGER := 180.0
## World reaction cells (sim_common.glslinc: EV_CELLS^2 per face: steam, fire, spray).
const EV_CELLS := 32
const EVENT_SLOTS := 3 * 6 * EV_CELLS * EV_CELLS

## Simulation steps per real second (each advances STEP_DT simulated seconds), at most 4 per frame.
@export var steps_per_second := 60.0
## When > 0, run exactly this many steps every frame (demos and screenshots on slow machines).
var fixed_steps_per_frame := 0
const STEP_DT := 0.12

var data: PlanetData
var paused := false
## Nominal seconds of simulation run so far (steps / steps_per_second): use for gameplay timers that
## must stay in step with the simulation (e.g. a volcano erupting after its cone has risen).
var sim_clock := 0.0

## Textures for renderers (valid after setup).
var water_texture := TextureCubemapRD.new()
var velocity_texture := TextureCubemapRD.new()
var lava_texture := TextureCubemapRD.new()
var surface2_texture := TextureCubemapRD.new()
## M7: the cover state (rgba8): r = marsh, g = roots, b = fertile (burn scars), a = damp (soil moisture as
## a 0..1 wet look: 0.45 -> 0, 0.9 -> 1). PlanetData.cover_at() has the CPU copy.
var cover_texture := TextureCubemapRD.new()
## M7: running average of the water's discharge (r32f, m^2/s = speed x depth): where water really runs
## (waterfalls, rapids, foam), unlike a momentary depth.
var flow_texture := TextureCubemapRD.new()
## M7: world reactions since the last readback (steam where lava meets water, fire), decoded on the main
## thread: [{kind = &"steam" | &"fire", dir, intensity}]. WorldReactions shows them; `reacted` fires.
signal reacted(events: Array)
var reactions: Node

## Active effects: {type, dir, radius (rad), amount (per sim-second), time_left (s, <0 = forever)}, and for
## bridges {from, to, length (rad), grow (s)} (the tip `dir` moves from `from` to `to`).
var _effects: Array[Dictionary] = []
var _timers: Array[Dictionary] = []
var _accum := 0.0
var _readback_timer := 0.0
var _readback_pending := 0
var _readback := {}
var _ready_rt := false
## The readback's CPU work (float conversion, life scan, changed tiles) runs on a worker thread; the
## result is committed to PlanetData on the main thread once the task is done.
var _apply_task := -1
var _apply_rb := {}
## A saved world to start from instead of the generated one (SaveGame): {textures = {name: [6 faces of
## bytes]}, clock, step, effects}. Set before setup().
var restore := {}
## True when the world came back from a save with its running effects (rain, lava, springs): systems that
## restore their own state (Caster's storms and eruptions) must then not add those effects a second time.
var restored_effects := false
## Dev (src/sim/sim_lab.gd): simulate only a window of one face (see PlanetSim.window). Set before setup().
var window := Vector4i(-1, 0, 0, 0)

# Render-thread state.
var _rd: RenderingDevice
var _water: PlanetSim
var _size := 0
var _lava: RID
var _lava_tmp: RID
var _lava_flux: RID
var _eco: RID
var _eco_tmp: RID
var _cover_f: RID
var _cover_tmp: RID
var _cover: RID
var _events_buf: RID
## Lava passes only run while there is (or may be) lava: until this sim_clock.
var _lava_until := 0.0
var _surface2: RID
var _snapshot: RID
var _brush_buf: RID
var _flags_buf: RID
var _pipes := {}   # name -> {shader, pipeline, set}


func setup(planet: PlanetData) -> void:
	data = planet
	_size = PlanetData.FACE_SIZE
	if Shot.args.has("dyn-demo") and ResourceLoader.exists("res://src/sim/dyn_demo.gd"):
		# Dev (M7): a staged dynamics scene for screenshots (src/sim/dyn_demo.gd).
		var demo: Node = (load("res://src/sim/dyn_demo.gd") as Script).new()
		demo.name = "DynDemo"
		add_child(demo)
		demo.call("prepare", self)
		started.connect(func() -> void: demo.call("run"), CONNECT_DEFERRED | CONNECT_ONE_SHOT)
	if not restore.is_empty():
		sim_clock = float(restore.get("clock", 0.0))
		restored_effects = restore.has("effects")
		for e: Dictionary in restore.get("effects", []):
			var copy := e.duplicate()
			if copy.type == Brush.WATER and copy.get("forever", false):
				copy.radius = SpellPhysics.SPRING.radius_m / planet.radius  # M7: springs as add_effect makes them
				copy.amount = SpellPhysics.SPRING.amount
			_effects.append(copy)
	RenderingServer.call_on_render_thread(_setup_rt)


## The simulation's state textures by name (render-thread RIDs), for saving. Height and surface belong to
## PlanetData; scratch textures (lava_tmp, eco_tmp, the change snapshot) are left out.
func state_textures() -> Dictionary:
	return {water = _water.water, flux = _water.flux, velocity = _water.velocity, flow = _water.flow,
		sediment_a = _water._sediment[0], sediment_b = _water._sediment[1], lava = _lava, lava_flux = _lava_flux,
		eco = _eco, surface2 = _surface2, cover_f = _cover_f}


## Plain-data state besides the textures: the clock, the water step (which sediment buffer is current) and
## the running effects (with their ids, so systems holding an id, like springs, keep it valid). Timers
## (`after`) hold callables and are not saved.
func save_state() -> Dictionary:
	var effects: Array = []
	for e in _effects:
		if e.get("transient", false):
			continue  # M8: driven by its owner, which starts it again on Continue (the ash wind)
		effects.append(e.duplicate())
	return {clock = sim_clock, step = _water._step if _water else 0, effects = effects}


## Starts an effect. `radius_m` on the ground, `amount` per simulated second, `duration` in real
## seconds (-1 = permanent). Returns an id usable with stop_effect().
func add_effect(type: Brush, dir: Vector3, radius_m: float, amount: float, duration: float) -> int:
	if type == Brush.WATER and duration < 0.0:
		# M7: a permanent water source is a spring, and every spring gives SpellPhysics.SPRING's flow (M6's
		# callers asked for about 20x more, which flooded the valleys).
		radius_m = SpellPhysics.SPRING.radius_m
		amount = SpellPhysics.SPRING.amount
	var id := randi()
	_effects.append({id = id, type = type, dir = dir.normalized(), radius = radius_m / data.radius,
		amount = amount, time_left = duration, forever = duration < 0.0})
	if type == Brush.LAVA:
		_lava_until = maxf(_lava_until, sim_clock + maxf(duration, 0.0) + LAVA_LINGER)
	return id


## Longest root bridge (m): Liora's reach.
const BRIDGE_MAX_M := 42.0
## How high the deck stands above the water it crosses (m).
const BRIDGE_DECK_M := 0.5


## Grows a root bridge across water from `from_dir` (the shore near Liora) toward `to_dir`, over `duration_s`
## nominal seconds: a strip of rooted ground `width_m` wide rising to BRIDGE_DECK_M above the water, from the
## shore outward. Capped at BRIDGE_MAX_M. Returns an effect id (saved like other effects), or -1 when there is
## no water to cross or the ends are too close. Uses the last readback (the CPU copy) and the water level
## around the far end (the sea, or a lake's surface).
func add_bridge(from_dir: Vector3, to_dir: Vector3, width_m: float, duration_s: float) -> int:
	var a := from_dir.normalized()
	var b := to_dir.normalized()
	var ang := a.angle_to(b)
	if ang * data.radius < 3.0:
		return -1
	if ang * data.radius > BRIDGE_MAX_M:
		b = a.slerp(b, BRIDGE_MAX_M / (ang * data.radius))
		ang = a.angle_to(b)
	# The deck's height: half a meter over the highest water surface along the way (the sea is at 0); no
	# water at all on the way means there is nothing to cross.
	var level := -INF
	var wet := false
	for i in 17:
		var d := a.slerp(b, i / 16.0)
		var h := data.height_at(d)
		var s2 := data.surface2_at(d)
		if h < 0.0:
			level = maxf(level, 0.0)
			wet = true
		elif s2.g > 0.3:
			level = maxf(level, h + 0.05 + 0.2 * s2.g)
			wet = true
	if not wet:
		return -1
	var id := randi()
	_effects.append({id = id, type = Brush.BRIDGE, dir = a, radius = width_m * 0.5 / data.radius,
		amount = level + BRIDGE_DECK_M, time_left = maxf(duration_s, 0.5) + 1.5, forever = false,
		from = a, to = b, grow = maxf(duration_s, 0.5)})
	return id


## Calls `fn` once the simulation has run `seconds` more nominal seconds.
func after(seconds: float, fn: Callable) -> void:
	_timers.append({at = sim_clock + seconds, fn = fn})


## M8: changes a running effect in place (`changes` merged into it: dir, radius, amount, p0, p1, ...). An effect
## that moves (the ash wind) is updated every frame by its owner. Returns false when it has ended.
func update_effect(id: int, changes: Dictionary) -> bool:
	for e in _effects:
		if e.id == id:
			e.merge(changes, true)
			return true
	return false


func has_effect(id: int) -> bool:
	return _effects.any(func(e: Dictionary) -> bool: return e.id == id)


func stop_effect(id: int) -> void:
	_effects = _effects.filter(func(e: Dictionary) -> bool: return e.id != id)


func effect_count(type: Brush) -> int:
	return _effects.filter(func(e: Dictionary) -> bool: return e.type == type and e.forever).size()


func _process(delta: float) -> void:
	if not _ready_rt or paused:
		return
	_accum = minf(_accum + delta * steps_per_second, float(GameSettings.sim_max_steps()))  # M7: per preset (Low 2 ... Ultra 4)
	var steps := int(_accum)
	_accum -= steps
	if fixed_steps_per_frame > 0:
		steps = fixed_steps_per_frame
	# Effects tick in real time; brushes only apply while steps run.
	var brushes := PackedFloat32Array()
	for e in _effects:
		if e.type == Brush.BRIDGE:
			# The tip grows from the shore outward over `grow` seconds, then holds at the far end a moment.
			var k := clampf(1.0 - (float(e.time_left) - 1.5) / float(e.grow), 0.0, 1.0)
			e.dir = (e.from as Vector3).slerp(e.to, k)
		var d: Vector3 = e.dir
		var extra: Array = SpellPhysics.BRUSH_PARAMS.get(int(e.type), [0.0, 0.0])
		brushes.append_array([d.x, d.y, d.z, e.radius, float(e.type), e.amount,
			float(e.get("p0", extra[0])), float(e.get("p1", extra[1]))])
		if brushes.size() >= MAX_BRUSHES * 8:
			break
	# Effects last a number of simulation steps (duration x steps_per_second), so they do the same work
	# however fast or slow the simulation runs on this machine.
	for e in _effects:
		if not e.forever:
			e.time_left -= steps / steps_per_second
	_effects = _effects.filter(func(e: Dictionary) -> bool: return e.forever or e.time_left > 0.0)
	sim_clock += steps / steps_per_second
	if not _timers.is_empty():
		var due := _timers.filter(func(t: Dictionary) -> bool: return t.at <= sim_clock)
		_timers = _timers.filter(func(t: Dictionary) -> bool: return t.at > sim_clock)
		for t in due:
			(t.fn as Callable).call()
	_readback_timer += delta
	_poll_apply()
	if not _readback_more.is_empty():
		RenderingServer.call_on_render_thread(_request_more)
	var do_readback := _readback_timer >= READBACK_INTERVAL and _readback_pending == 0 and _apply_task < 0
	if do_readback:
		_readback_timer = 0.0
	if steps > 0 or do_readback:
		RenderingServer.call_on_render_thread(_step_rt.bind(steps, brushes, do_readback, _eco_params(),
			sim_clock < _lava_until))


## Push constants for eco.glsl (after the pass id): size, dt, step, sun (xyz, known), then SpellPhysics.SIM.
func _eco_params() -> PackedFloat32Array:
	var sun := Vector4(0, 0, 0, 0)
	var sky: Variant = get_parent().get("sky") if get_parent() else null
	if sky is Object and is_instance_valid(sky) and "sun_dir" in sky:
		var sd: Vector3 = sky.sun_dir
		sun = Vector4(sd.x, sd.y, sd.z, 1.0)
	var r := SpellPhysics.SIM
	return PackedFloat32Array([_size, STEP_DT, 0.0, sun.x, sun.y, sun.z, sun.w, r.growth, r.wilt, r.scour,
		r.dry, r.infil, r.soil, r.perc, r.gw, r.capil, r.evap, r.drift, r.marsh_rate, r.fire_rate, r.gw_flow, 0.0, 0.0])


## Frees the GPU state when the world goes (quitting to the title reloads the scene; without this every
## reload left ~250 MB of cubemaps behind). Only plain values are captured: the node is being deleted.
func _notification(what: int) -> void:
	if what != NOTIFICATION_PREDELETE or _rd == null:
		return
	var rd := _rd
	var water := _water
	var sets: Array[RID] = []
	var rids: Array[RID] = []
	for p in _pipes.values():
		sets.append(p.set)
		rids.append_array([p.pipeline, p.shader])
	rids.append_array([_lava, _lava_tmp, _lava_flux, _eco, _eco_tmp, _surface2, _snapshot, _brush_buf, _flags_buf,
		_cover_f, _cover_tmp, _cover, _events_buf])
	# A frame later: the old scene's materials (still holding these textures for a moment) go first, or
	# they rebuild their uniform sets against freed textures.
	var tree := Engine.get_main_loop() as SceneTree
	if tree:
		tree.process_frame.connect(_free_later.bind(rd, sets, rids, water), CONNECT_ONE_SHOT)


static func _free_later(rd: RenderingDevice, sets: Array[RID], rids: Array[RID], water: PlanetSim) -> void:
	RenderingServer.call_on_render_thread(func() -> void:
		for s in sets:
			if rd.uniform_set_is_valid(s):
				rd.free_rid(s)
		for r in rids:
			if r.is_valid():
				rd.free_rid(r)
		if water:
			water.free_all())


# --- Render thread ---------------------------------------------------------------------------------

func _setup_rt() -> void:
	_rd = RenderingServer.get_rendering_device()
	_cover = _cube(RenderingDevice.DATA_FORMAT_R8G8B8A8_UNORM)
	_water = PlanetSim.new()
	_water.rain = 0.0
	# Open water evaporates in eco.glsl now (by the sun, per meter rather than a share of the depth).
	_water.evaporate = SpellPhysics.SIM.evap_share
	_water.capacity = SpellPhysics.SIM.capacity
	_water.dissolve = SpellPhysics.SIM.dissolve
	_water.deposit = SpellPhysics.SIM.deposit
	_water.flow_decay = SpellPhysics.SIM.flow_decay
	_water.marsh_hold = SpellPhysics.SIM.marsh_hold
	_water.root_bind = SpellPhysics.SIM.root_bind
	# Wet banks give way above the wet talus angle, so channels widen instead of cutting slots and pits fill.
	_water.thermal = SpellPhysics.SIM.bank_slump
	_water.slump_wet = true
	_water.live = true
	_water.talus_deg = SpellPhysics.SIM.wet_talus_deg
	_water.dt = STEP_DT
	_water.window = window
	_water.setup(_rd, data.height_rid(), _size, data.radius, _cover)
	_lava = _cube(RenderingDevice.DATA_FORMAT_R32G32_SFLOAT)
	_lava_tmp = _cube(RenderingDevice.DATA_FORMAT_R32G32_SFLOAT)
	_lava_flux = _cube(RenderingDevice.DATA_FORMAT_R32G32B32A32_SFLOAT)
	_eco = _cube(RenderingDevice.DATA_FORMAT_R32G32B32A32_SFLOAT)
	_eco_tmp = _cube(RenderingDevice.DATA_FORMAT_R32G32B32A32_SFLOAT)
	_cover_f = _cube(RenderingDevice.DATA_FORMAT_R32G32B32A32_SFLOAT)
	_cover_tmp = _cube(RenderingDevice.DATA_FORMAT_R32G32B32A32_SFLOAT)
	_surface2 = _cube(RenderingDevice.DATA_FORMAT_R8G8B8A8_UNORM)
	_snapshot = _cube(RenderingDevice.DATA_FORMAT_R32G32B32A32_SFLOAT)
	_brush_buf = _rd.storage_buffer_create(MAX_BRUSHES * 8 * 4)
	var regions := PlanetData.REGIONS
	# The changed tiles, then one flag for "lava or its heat anywhere".
	_flags_buf = _rd.storage_buffer_create((6 * regions * regions + 1) * 4)
	_events_buf = _rd.storage_buffer_create(EVENT_SLOTS * 4)

	var nb := _water.neighbors()
	var height := data.height_rid()
	var surface := data.surface_rid()
	_pipe("brush", "res://shaders/compute/brush.glsl",
		[_img(0, height), _img(1, _water.water), _img(2, _eco), _img(3, _lava), _buf(4, _brush_buf), _img(5, _cover_f)])
	_pipe("lava", "res://shaders/compute/lava.glsl",
		[_img(0, height), _img(1, _water.water), _img(2, _lava), _img(3, _lava_tmp), _img(4, _lava_flux),
		_img(5, nb), _img(6, _surface2), _buf(7, _events_buf)])
	_pipe("eco", "res://shaders/compute/eco.glsl",
		[_img(0, _eco), _img(1, _eco_tmp), _img(2, _water.water), _img(3, _water.velocity), _img(4, _lava),
		_img(5, surface), _img(6, _surface2), _img(7, nb), _img(8, _cover_f), _img(9, _cover_tmp), _img(10, _cover),
		_img(11, height), _buf(12, _events_buf)])
	_pipe("change", "res://shaders/compute/change.glsl",
		[_img(0, surface), _img(1, _surface2), _img(2, height), _img(3, _snapshot), _buf(4, _flags_buf),
		_img(5, _cover)])

	# Seed the ecology from the generated surface (or restore a saved world), and the change snapshot
	# from the start state. A save from before the cover existed (Milestone 6) is migrated: its eco alpha
	# held crystals (fire now), and the ground water starts from the moisture.
	var restored := _restore_rt()
	var cl := _rd.compute_list_begin()
	var init := _eco_params()
	if restored != 1:
		init.insert(0, 0.0 if restored == 0 else 3.0)
		_run(cl, "eco", init)
	_run(cl, "change", PackedFloat32Array([_size, regions, 0, 0]))
	_rd.compute_list_end()
	_rd.buffer_clear(_flags_buf, 0, (6 * regions * regions + 1) * 4)
	_lava_until = sim_clock + LAVA_LINGER  # a restored world may hold lava: look for a while
	_finish_setup.call_deferred()


## Uploads a saved world's textures (see `restore`). Returns 0 when there is nothing to restore, 1 when
## restored, 2 when restored from a save without the cover state (Milestone 6: migrate it).
func _restore_rt() -> int:
	var tex: Dictionary = restore.get("textures", {})
	if tex.is_empty():
		return 0
	var rids := state_textures()
	for key in rids:
		var faces: Array = tex.get(key, [])
		if faces.size() != 6:
			if key != "cover_f":
				push_warning("WorldSim: the save has no '%s'; it starts empty" % key)
			continue
		for f in 6:
			_rd.texture_update(rids[key], f, faces[f])
	_water._step = int(restore.get("step", 0))
	return 1 if (tex.get("cover_f", []) as Array).size() == 6 else 2


func _finish_setup() -> void:
	water_texture.texture_rd_rid = _water.water
	velocity_texture.texture_rd_rid = _water.velocity
	lava_texture.texture_rd_rid = _lava
	surface2_texture.texture_rd_rid = _surface2
	cover_texture.texture_rd_rid = _cover
	flow_texture.texture_rd_rid = _water.flow
	if reactions == null and ResourceLoader.exists("res://src/sim/world_reactions.gd"):
		reactions = (load("res://src/sim/world_reactions.gd") as Script).new()
		reactions.name = "WorldReactions"
		reactions.set("world", self)
		add_child(reactions)
	_ready_rt = true
	started.emit()


var _step_count := 0


func _step_rt(steps: int, brushes: PackedFloat32Array, do_readback: bool, eco: PackedFloat32Array, lava: bool) -> void:
	var t0 := Time.get_ticks_usec()
	var count := brushes.size() / 8
	if count > 0:
		var bytes := brushes.to_byte_array()
		_rd.buffer_update(_brush_buf, 0, bytes.size(), bytes)
	var cell := PI * 0.5 * data.radius / _size
	var lava_params := [_size, STEP_DT, cell, 0.007, 6.0, 0.9, 0.12]
	var cl := _rd.compute_list_begin()
	for i in steps:
		if count > 0:
			_run(cl, "brush", PackedFloat32Array([_size, STEP_DT, count, 0]))
		_water.step_into(cl)
		if lava:
			for pass_id in 3:
				_run(cl, "lava", PackedFloat32Array([pass_id] + lava_params))
		_step_count += 1
		eco[2] = float(_step_count % 8192)
		for pass_id in [1.0, 2.0]:
			var pc := eco.duplicate()
			pc.insert(0, pass_id)
			_run(cl, "eco", pc)
	if do_readback:
		_run(cl, "change", PackedFloat32Array([_size, PlanetData.REGIONS, 0, 0]))
	_rd.compute_list_end()
	if do_readback:
		_start_readback()
	Perf.since(&"sim.record", t0)


func _start_readback() -> void:
	_readback = {height = [], surface = [], surface2 = [], cover = [], flags = PackedByteArray(),
		events = PackedByteArray()}
	for k in ["height", "surface", "surface2", "cover"]:
		_readback[k].resize(6)
	_readback_pending = 26
	# Height, the change flags and the events now; surface, surface2 and cover on the next frames
	# (_request_more), so the copies (6 MB per cubemap) land one per frame.
	for f in 6:
		_rd.texture_get_data_async(data.height_rid(), f, _on_layer.bind("height", f))
	_rd.buffer_get_data_async(_flags_buf, _on_flags)
	_rd.buffer_get_data_async(_events_buf, _on_events)
	_readback_more = ["surface", "surface2", "cover"]


## The rest of a readback, one cubemap per frame (render thread).
func _request_more() -> void:
	if _readback_more.is_empty():
		return
	var k: String = _readback_more.pop_front()
	var rid: RID = {surface = data.surface_rid(), surface2 = _surface2, cover = _cover}[k]
	for f in 6:
		_rd.texture_get_data_async(rid, f, _on_layer.bind(k, f))


func _on_events(bytes: PackedByteArray) -> void:
	_readback.events = bytes
	_rd.buffer_clear(_events_buf, 0, EVENT_SLOTS * 4)
	_readback_part_done()


var _readback_more: Array = []


func _on_layer(bytes: PackedByteArray, key: String, face: int) -> void:
	var t0 := Time.get_ticks_usec()
	_readback[key][face] = bytes
	_readback_part_done()
	Perf.since(&"~readback.copy", t0)


func _on_flags(bytes: PackedByteArray) -> void:
	_readback.flags = bytes
	var n := (6 * PlanetData.REGIONS * PlanetData.REGIONS + 1) * 4
	_rd.buffer_clear(_flags_buf, 0, n)
	_readback_part_done()


func _readback_part_done() -> void:
	_readback_pending -= 1
	if _readback_pending == 0:
		_apply_readback.call_deferred(_readback.duplicate())


## The bytes are in: convert and scan them on a worker thread (they are several MB), then commit.
func _apply_readback(rb: Dictionary) -> void:
	_apply_rb = rb
	_apply_task = WorkerThreadPool.add_task(_prepare_readback.bind(rb), false, "readback")


## Worker thread: heights to floats, the life fraction and the changed tiles. Touches only `rb`.
static func _prepare_readback(rb: Dictionary) -> void:
	var t0 := Time.get_ticks_usec()
	var heights: Array = []
	for b in rb.height:
		heights.append((b as PackedByteArray).to_float32_array())
	rb.heights = heights
	rb.life = PlanetData.life_of(heights, rb.surface)
	var flags: PackedInt32Array = (rb.flags as PackedByteArray).to_int32_array()
	var regions: Array = []
	var r := PlanetData.REGIONS
	for i in 6 * r * r:
		if flags[i] != 0:
			regions.append(Vector3i(i / (r * r), i % r, (i / r) % r))
	rb.regions = regions
	rb.lava_seen = flags[6 * r * r] != 0
	rb.reactions = decode_events(rb.events)
	rb.worker_usec = Time.get_ticks_usec() - t0


## World reaction cells -> [{kind, dir, intensity}] (pure: any thread).
static func decode_events(bytes: PackedByteArray) -> Array:
	var out: Array = []
	if bytes.size() < EVENT_SLOTS * 4:
		return out
	var ev := bytes.to_int32_array()
	var n := PlanetData.FACE_SIZE
	var span := n / EV_CELLS
	var per_kind := 6 * EV_CELLS * EV_CELLS
	for i in ev.size():
		var v := ev[i]
		if v == 0:
			continue
		var kind := i / per_kind
		var c := i % per_kind
		var face := c / (EV_CELLS * EV_CELLS)
		var cy := (c / EV_CELLS) % EV_CELLS
		var cx := c % EV_CELLS
		var x := cx * span + ((v >> 8) & 255)
		var y := cy * span + (v & 255)
		out.append({kind = [&"steam", &"fire", &"spray"][kind], intensity = ((v >> 16) & 255) / 255.0,
			dir = PlanetData.cube_dir(face, (x + 0.5) / n, (y + 0.5) / n).normalized()})
	return out


## Main thread: once the worker is done, swap the new arrays in and tell everyone (Scatter queues tiles).
func _poll_apply() -> void:
	if _apply_task < 0 or not WorkerThreadPool.is_task_completed(_apply_task):
		return
	WorkerThreadPool.wait_for_task_completion(_apply_task)
	_apply_task = -1
	var rb := _apply_rb
	_apply_rb = {}
	var t0 := Time.get_ticks_usec()
	Perf.add(&"readback.worker(bg)", rb.get("worker_usec", 0))
	data.commit_readback(rb.heights, rb.surface, rb.surface2, rb.life, rb.cover)
	if rb.lava_seen:
		_lava_until = maxf(_lava_until, sim_clock + 20.0)
	t0 = Perf.since(&"readback.commit", t0)
	if not (rb.reactions as Array).is_empty():
		reacted.emit(rb.reactions)
	var regions: Array = rb.regions
	Perf.event("refresh %d tiles" % regions.size())
	data.refreshed.emit(regions)
	Perf.since(&"refreshed.emit", t0)


## Dev: named state cubemaps read synchronously (render thread): {name: [6 faces of PackedFloat32Array]}
## (RGBA8 textures as their raw PackedByteArray). Names: water, velocity, flow, eco, lava, height, surface,
## surface2. Slow; tests only (src/sim/sim_lab.gd).
func debug_read(names: Array) -> Dictionary:
	var out := {}
	var done := [false]
	RenderingServer.call_on_render_thread(func() -> void:
		var rids := _debug_rids()
		for k: String in names:
			var faces := []
			for f in 6:
				var b := _rd.texture_get_data(rids[k], f)
				faces.append(b if k in _BYTE_TEXTURES else b.to_float32_array())
			out[k] = faces
		done[0] = true)
	while not done[0]:
		await get_tree().process_frame
	return out


const _BYTE_TEXTURES := ["surface", "surface2", "cover"]


func _debug_rids() -> Dictionary:
	return {water = _water.water, velocity = _water.velocity, flow = _water.flow, eco = _eco, lava = _lava,
		height = data.height_rid(), surface = data.surface_rid(), surface2 = _surface2, cover_f = _cover_f, cover = _cover}


## Dev: water depth per face, read synchronously (render thread). Slow; tests only.
func debug_read_water() -> Array:
	var out := []
	var done := [false]
	RenderingServer.call_on_render_thread(func() -> void:
		for f in 6:
			out.append(_rd.texture_get_data(_water.water, f).to_float32_array())
		var lv := []
		for f in 6:
			lv.append(_rd.texture_get_data(_lava, f).to_float32_array())
		out.append(lv)
		var hv := []
		for f in 6:
			hv.append(_rd.texture_get_data(data.height_rid(), f).to_float32_array())
		out.append(hv)
		done[0] = true)
	while not done[0]:
		await get_tree().process_frame
	return out


# --- Helpers ---------------------------------------------------------------------------------------

func _cube(format: int) -> RID:
	var fmt := RDTextureFormat.new()
	fmt.width = _size
	fmt.height = _size
	fmt.array_layers = 6
	fmt.texture_type = RenderingDevice.TEXTURE_TYPE_CUBE
	fmt.format = format
	fmt.usage_bits = RenderingDevice.TEXTURE_USAGE_STORAGE_BIT | RenderingDevice.TEXTURE_USAGE_SAMPLING_BIT \
		| RenderingDevice.TEXTURE_USAGE_CAN_COPY_FROM_BIT | RenderingDevice.TEXTURE_USAGE_CAN_UPDATE_BIT \
		| RenderingDevice.TEXTURE_USAGE_CAN_COPY_TO_BIT
	var tex := _rd.texture_create(fmt, RDTextureView.new())
	_rd.texture_clear(tex, Color(0, 0, 0, 0), 0, 1, 0, 6)
	return tex


func _img(binding: int, tex: RID) -> RDUniform:
	var u := RDUniform.new()
	u.uniform_type = RenderingDevice.UNIFORM_TYPE_IMAGE
	u.binding = binding
	u.add_id(tex)
	return u


func _buf(binding: int, buf: RID) -> RDUniform:
	var u := RDUniform.new()
	u.uniform_type = RenderingDevice.UNIFORM_TYPE_STORAGE_BUFFER
	u.binding = binding
	u.add_id(buf)
	return u


func _pipe(name: String, path: String, uniforms: Array) -> void:
	var file: RDShaderFile = load(path)
	var spirv := file.get_spirv()
	if spirv.compile_error_compute != "":
		push_error("%s: %s" % [path, spirv.compile_error_compute])
		return
	var shader := _rd.shader_create_from_spirv(spirv, name)
	_pipes[name] = {
		shader = shader,
		pipeline = _rd.compute_pipeline_create(shader, PlanetSim.window_constants(window)),
		set = _rd.uniform_set_create(uniforms, shader, 0),
	}


func _run(cl: int, name: String, params: PackedFloat32Array) -> void:
	var p: Dictionary = _pipes.get(name, {})
	if p.is_empty():
		return
	var push := params.to_byte_array()
	# Push constants are padded to 16 bytes.
	while push.size() % 16 != 0:
		push.append(0)
	_rd.compute_list_bind_compute_pipeline(cl, p.pipeline)
	_rd.compute_list_bind_uniform_set(cl, p.set, 0)
	_rd.compute_list_set_push_constant(cl, push, push.size())
	if window.x >= 0:
		_rd.compute_list_dispatch(cl, window.w / 8, window.w / 8, 1)
	else:
		_rd.compute_list_dispatch(cl, _size / 8, _size / 8, 6)
	_rd.compute_list_add_barrier(cl)
