class_name SacredSite
extends Node3D
## A sacred site of the fallen god (the plan of milestone 3, "Sacred site"; rebuilt in Milestone 8): a colossal
## stone head sunk into a crag of its own stone, its face turned up over a ring of glyph-carved standing stones
## (two fallen, one broken) around a cracked dais, ash crystals in the cracks, rubble, dead roots gripping the head.
## It sleeps under ash (`dormant`), wakes in a cinematic `awaken()` and stays `awake`: markings and glyphs breathing
## gold light, lichen in colour, moss, vines and a meadow of pale flowers, a column of light that opens the clouds.
##
## Site frame: Y = up (the planet's normal at the plaza), +Z = toward the nearest oasis (the head lies
## behind the dais at -Z and gazes that way). 1 unit = 1 m. Models and textures are built from source:
## art/blender/sites/ (Blender, SDF sculpts baked high to low), art/tools/site_textures.py and
## art/tools/sacred_textures.py (GPT image).
##
## The awakening (about 8 s, then the echo of the god holds and fades; `awakened` at ~11 s):
##   0.0  the ground trembles (`shake`), dust lifts off the ash
##   0.8  the stones kindle one by one around the ring: ash crumbles off, glyphs ignite from the foot up
##   2.6  the dais design lights from its rim inward
##   4.2  the head's cracks and markings blaze outward from the jewel on its brow, its crystals flare
##   5.0  a column of light climbs into the sky and the clouds part around it, motes swirl up
##   5.4  the echo, a face of light, rises over the head, holds, and dissolves into motes (to ~10.8)
##   6.0  moss, vines and flowers grow in, rippling outward; the glyphs settle into a slow breathing glow
## Afterwards the echo comes back over the head whenever it speaks (Dialogue, speaker &"echo").

signal shake(strength: float)
## Emitted when the awakening has finished (the site is `awake`).
signal awakened
signal state_changed(state: StringName)

const MODELS := "res://assets/models/sites/"
const TEX := "res://assets/textures/sites/"
const VEG := "res://assets/textures/vegetation/"
const FXTEX := "res://assets/fx/"
const STONE_SHADER := preload("res://shaders/sites/site_stone.gdshader")
const GROWTH_SHADER := preload("res://shaders/sites/site_growth.gdshader")
const ROOT_SHADER := preload("res://shaders/sites/site_root.gdshader")
const BEAM_SHADER := preload("res://shaders/sites/site_beam.gdshader")
const ECHO_SHADER := preload("res://shaders/sites/site_echo.gdshader")
const HALO_SHADER := preload("res://shaders/sites/site_echo_halo.gdshader")
const HAIR_SHADER := preload("res://shaders/sites/site_echo_hair.gdshader")
const SWIRL_SHADER := preload("res://shaders/sites/site_swirl.gdshader")
const GLOW_SHADER := preload("res://shaders/fx/fx_glow.gdshader")
const PUFF_SHADER := preload("res://shaders/fx/fx_puff.gdshader")
const CRYSTAL_SHADER := preload("res://shaders/crystal.gdshader")

const GOLD := Color(1.0, 0.74, 0.40)
## Sleeping crystals glow like the world's ash crystals; awake ones burn gold.
const CRYSTAL_COOL := Color(0.55, 0.78, 1.0)
const CRYSTAL_GOLD := Color(1.0, 0.82, 0.55)
const AWAKEN_SECONDS := 11.0
## Seconds into the awakening at which each part starts.
const T_STONES := 0.8
const STONE_STEP := 0.36
const T_DAIS := 2.6
const T_HEAD := 4.2
const T_BEAM := 5.0
const T_ECHO := 5.4
const T_GROW := 6.0

const RING_RADIUS := 18.0
## The standing stones are modelled 5-7.6 m tall; scaled up to hold their own next to the head.
const STONE_SCALE := 1.3
const HEAD_POS := Vector3(0.0, 0.0, -24.5)
## Where the chin is, in front of the head's origin (site Z), and how far it sinks into the land.
const CHIN_Z := 13.2
const CHIN_SINK := 0.9
## The echo's eye line over the head's origin, its scale (the mesh is the head's own, 24 m chin to crown), and how
## far it may turn to keep its face to the camera.
const ECHO_OVER_HEAD := Vector3(0.0, 25.5, 4.0)
const ECHO_SCALE := 0.7
const ECHO_MAX_YAW := 1.05
const ECHO_MAX_PITCH := 0.42
const DAIS_TOP := 0.55
## Radius kept free of scattered vegetation and rocks.
const EXCLUSION_M := 40.0
const BEAM_HEIGHT := 620.0

## Stones around the ring: [model, angle (deg, 0 = +Z, the open side), radius offset, yaw jitter,
## lean (deg), pose]. pose: "" standing, "fallen" lying with its glyphs to the sky, "broken" (stone d,
## its top piece e lies beside it). The head fills the gap around 180 degrees.
const RING := [
	["site_stone_a", -142.0, 0.4, 6.0, 4.0, ""],
	["site_stone_c", -101.0, -0.6, -8.0, 7.0, ""],
	["site_stone_b", -60.0, 0.3, 4.0, 3.0, ""],
	["site_stone_d", -20.0, 0.0, -5.0, 2.0, "broken"],
	["site_stone_a", 20.0, 0.8, 9.0, 0.0, "fallen"],
	["site_stone_b", 60.0, -0.3, -6.0, 9.0, ""],
	["site_stone_c", 101.0, 0.5, 5.0, 3.0, ""],
	["site_stone_a", 142.0, -0.4, -9.0, 11.0, ""],
]

## The echo is speaking over the head, on camera: the dialogue leaves out its 2D face (one god, not two).
static var echo_in_view := false

var data: PlanetData
var state: StringName = &"dormant"
## Seconds into the awakening (the timeline position; AWAKEN_SECONDS once awake).
var time := 0.0
## Unit direction of the plaza centre.
var center := Vector3.UP
## Advance the awakening by itself (off: a test harness steps `time`).
var running := true

var _plaza_h := 0.0
var _stones: Array[Dictionary] = []
var _head: MeshInstance3D
var _head_mat: ShaderMaterial
var _crag_mat: ShaderMaterial
var _root_mat: ShaderMaterial
var _dais_mat: ShaderMaterial
var _crystal_mat: ShaderMaterial
var _head_crystal_mat: ShaderMaterial
var _growth_mats: Array[ShaderMaterial] = []
var _beam: Node3D
var _beam_mats: Array[ShaderMaterial] = []
var _echo: MeshInstance3D
var _echo_mat: ShaderMaterial
var _hair_mat: ShaderMaterial
var _halo_mat: ShaderMaterial
var _echo_base := Vector3.ZERO
var _echo_yaw := 0.0
var _echo_pitch := 0.12
## Awake: how present the echo is (it comes back over the head while it speaks).
var _echo_speak := 0.0
var _echo_speaking := false
var _center_light: OmniLight3D
var _head_lights: Array[OmniLight3D] = []
var _fx: FxEffect
var _emit: Dictionary = {}  # name -> GPUParticles3D
var _rng := RandomNumberGenerator.new()
var _built := false
var _shaking := false


# --- Public API -----------------------------------------------------------------------------------

## Builds the site on the planet around the unit direction `dir` (on gentle ground; the dais is set
## level at the mean height around it) and keeps the scatter clear of it.
func build(planet: PlanetData, dir: Vector3, scatter: Scatter = null) -> void:
	data = planet
	center = dir.normalized()
	_rng.seed = 1337
	_plaza_h = _mean_height(center, 8.0)
	var pos := center * (data.radius + _plaza_h)
	var xf := Transform3D(_site_basis(), pos)
	if is_inside_tree():
		global_transform = xf
	else:
		transform = xf
	_build_dais()
	_build_head()
	_build_stones()
	_build_crystals()
	_build_rubble()
	_build_growth()
	_build_beam()
	_build_echo()
	_build_lights()
	_build_fx()
	if scatter:
		_clear_scatter(scatter)
	var dialogue: Node = get_node_or_null("/root/Dialogue")
	if dialogue:
		dialogue.connect("line_started", func(speaker: StringName, _text: String) -> void:
			_echo_speaking = speaker == &"echo"
			echo_in_view = _echo_speaking and state == &"awake" and _echo_on_camera())
		dialogue.connect("line_finished", func(_speaker: StringName, _text: String) -> void:
			_echo_speaking = false
			echo_in_view = false)
	_built = true
	set_state(state)


## Jumps to a state: &"dormant", &"awake", or &"awakening" (starts awaken()).
func set_state(s: StringName) -> void:
	if s == &"awakening":
		awaken()
		return
	state = s
	time = AWAKEN_SECONDS if s == &"awake" else 0.0
	if _built:
		_apply(time)
		_set_emitters(time)
	state_changed.emit(state)


## The cinematic awakening (see the class docs). Does nothing once awake.
func awaken() -> void:
	if state != &"dormant":
		return
	state = &"awakening"
	time = 0.0
	state_changed.emit(state)
	if _built:
		_apply(0.0)


## Moves the awakening to `t` seconds (screenshots, tests). Particles start from there.
func seek(t: float) -> void:
	if state == &"dormant":
		state = &"awakening"
	time = t
	_apply(time)
	_set_emitters(time)


## Behind the loading screen: draws what is hidden until its moment, so its first sight doesn't compile on the spot.
func warm_draw(on: bool) -> void:
	if not _built:
		return
	_beam.visible = on
	_echo.visible = on
	if not on:
		_apply(time)


## The world position of the dais centre (on its top).
func plaza_point() -> Vector3:
	return to_global(Vector3(0.0, DAIS_TOP, 0.0))


## The world position of the head (its crown).
func head_point() -> Vector3:
	return to_global(HEAD_POS + Vector3(0.0, 12.0, 0.0))


# --- Timeline -------------------------------------------------------------------------------------

func _process(delta: float) -> void:
	if not _built:
		return
	if state == &"awakening" and running:
		advance(delta)
	_update_echo(delta)
	var atmosphere: Variant = get_parent().get("atmosphere") if get_parent() else null
	if atmosphere != null and "echo_sphere" in atmosphere:
		var at := to_global(_echo.position + _echo.basis.y * 1.0)
		atmosphere.echo_sphere = Vector4(at.x, at.y, at.z, 15.0 if _echo.visible else 0.0)


func _exit_tree() -> void:
	echo_in_view = false  # a static: it outlives the scene when Quit to Title reloads it
	var atmosphere: Variant = get_parent().get("atmosphere") if get_parent() else null
	if atmosphere != null and "clearing" in atmosphere:
		atmosphere.clearing = Vector4.ZERO
		atmosphere.beam = Vector4.ZERO
		atmosphere.echo_sphere = Vector4.ZERO


## Whether the face over the head can be seen from the player's camera, and isn't lost in the distance.
func _echo_on_camera() -> bool:
	var cam := Shot.view_camera()
	if cam == null:
		return false
	var p := to_global(_echo_base)
	return cam.is_position_in_frustum(p) and cam.global_position.distance_to(p) < 220.0


## The echo keeps its face to the camera (within reason), and once the site is awake it comes back while it speaks.
func _update_echo(delta: float) -> void:
	if state == &"awake":
		var was := _echo_speak
		_echo_speak = move_toward(_echo_speak, 1.0 if _echo_speaking else 0.0, delta / (1.8 if _echo_speaking else 2.6))
		if _echo_speak != was or _echo_speak > 0.0:
			var k := smoothstep(0.0, 1.0, _echo_speak)
			_echo.visible = k > 0.0
			_echo.position = _echo_base + Vector3(0.0, lerpf(-3.0, 0.0, k), 0.0)
			_echo_mat.set_shader_parameter("intensity", k)
			_echo_mat.set_shader_parameter("dissolve", 0.0)
			_hair_mat.set_shader_parameter("intensity", k * 0.7)
			_hair_mat.set_shader_parameter("dissolve", 0.0)
			_halo_mat.set_shader_parameter("intensity", k * 0.7)
	if not _echo.visible:
		return
	var cam := Shot.view_camera()
	if cam == null:
		return
	var rel := to_local(cam.global_position) - _echo.position
	var want_yaw := clampf(atan2(rel.x, rel.z), -ECHO_MAX_YAW, ECHO_MAX_YAW)
	var want_pitch := clampf(atan2(-rel.y, Vector2(rel.x, rel.z).length()), -ECHO_MAX_PITCH, ECHO_MAX_PITCH)
	var k := 1.0 - exp(-delta * 1.2)
	_echo_yaw = lerp_angle(_echo_yaw, want_yaw, k)
	_echo_pitch = lerpf(_echo_pitch, want_pitch, k)
	_echo.basis = (Basis(Vector3.UP, _echo_yaw) * Basis(Vector3.RIGHT, _echo_pitch)).scaled(Vector3.ONE * ECHO_SCALE)


## Steps the awakening by `delta` seconds (called every frame while it runs).
func advance(delta: float) -> void:
	time += delta
	_apply(time)
	_set_emitters(time)
	if time >= AWAKEN_SECONDS:
		state = &"awake"
		time = AWAKEN_SECONDS
		_apply(time)
		if _shaking:
			_shaking = false
			shake.emit(0.0)
		state_changed.emit(state)
		awakened.emit()


## 0 before a, rising to 1 at b.
static func _ramp(t: float, a: float, b: float) -> float:
	return clampf((t - a) / maxf(b - a, 0.001), 0.0, 1.0)


static func _smooth(t: float, a: float, b: float) -> float:
	return smoothstep(a, b, t)


## A pulse that rises from a to b and falls back by c.
static func _bump(t: float, a: float, b: float, c: float) -> float:
	return smoothstep(a, b, t) * (1.0 - smoothstep(b, c, t))


## Every material, light and transform is a pure function of the timeline position.
func _apply(t: float) -> void:
	var awake := state == &"awake"
	var settle := _smooth(t, 7.0, 10.5)
	# tremor
	var tremor := _bump(t, 0.0, 0.7, 6.5) * (1.0 + 0.6 * _bump(t, 4.6, 5.0, 5.8))
	if state == &"awakening":
		if tremor > 0.01 or _shaking:
			_shaking = tremor > 0.01
			shake.emit(clampf(tremor * 0.55, 0.0, 1.0))
	# stones, one by one around the ring
	for st in _stones:
		var t0: float = st.t0
		var m: ShaderMaterial = st.mat
		var k := _ramp(t, t0, t0 + 1.1)
		m.set_shader_parameter("ignite", 1.0 - pow(1.0 - k, 2.0))
		var flash := _bump(t, t0 + 0.6, t0 + 1.2, t0 + 3.0)
		m.set_shader_parameter("glyph_glow", _smooth(t, t0, t0 + 0.3) * (0.75 + flash * 1.6 - settle * 0.15))
		m.set_shader_parameter("crack_glow", _smooth(t, t0 + 0.5, t0 + 1.5) * 0.45)
		m.set_shader_parameter("ash", 1.0 - _smooth(t, t0 - 0.2, t0 + 1.8))
		m.set_shader_parameter("moss", _smooth(t, T_GROW + 0.5, T_GROW + 4.5) * 0.85)
		m.set_shader_parameter("lichen", 0.3 + 0.7 * _smooth(t, t0 + 0.5, t0 + 3.0))
		m.set_shader_parameter("pulse", settle)
		var light: OmniLight3D = st.light
		light.light_energy = _smooth(t, t0 + 0.1, t0 + 0.8) * (2.2 + flash * 3.0 - settle * 0.4)
		light.visible = light.light_energy > 0.01
	# the dais, from its rim inward
	var kd := _ramp(t, T_DAIS, T_DAIS + 2.0)
	_dais_mat.set_shader_parameter("ignite", 1.0 - pow(1.0 - kd, 1.6))
	var dflash := _bump(t, T_DAIS + 1.6, T_BEAM, T_BEAM + 2.5)
	_dais_mat.set_shader_parameter("glyph_glow", _smooth(t, T_DAIS, T_DAIS + 0.3) * (0.7 + dflash * 1.4))
	_dais_mat.set_shader_parameter("crack_glow", _smooth(t, T_DAIS + 1.0, T_DAIS + 2.5) * (0.6 + dflash))
	_dais_mat.set_shader_parameter("ash", 1.0 - _smooth(t, T_DAIS - 0.5, T_DAIS + 2.6))
	_dais_mat.set_shader_parameter("moss", _smooth(t, T_GROW, T_GROW + 4.0) * 0.8)
	_dais_mat.set_shader_parameter("lichen", 0.3 + 0.7 * _smooth(t, T_DAIS + 1.0, T_DAIS + 4.0))
	_dais_mat.set_shader_parameter("pulse", settle)
	# the head: cracks and markings blaze outward from the brow jewel, crystals flare
	var kh := _ramp(t, T_HEAD, T_HEAD + 1.8)
	_head_mat.set_shader_parameter("ignite", 1.0 - pow(1.0 - kh, 1.5))
	var hflash := _bump(t, T_HEAD + 0.6, T_HEAD + 1.4, T_HEAD + 4.0)
	_head_mat.set_shader_parameter("crack_glow", _smooth(t, T_HEAD, T_HEAD + 0.3) * (0.9 + hflash * 1.8 - settle * 0.2))
	_head_mat.set_shader_parameter("glyph_glow", _smooth(t, T_HEAD + 0.4, T_HEAD + 1.6) * (0.8 + hflash))
	_head_mat.set_shader_parameter("ash", 1.0 - _smooth(t, T_HEAD - 0.6, T_HEAD + 2.4))
	_head_mat.set_shader_parameter("moss", _smooth(t, T_GROW + 1.0, T_GROW + 5.0) * 0.72)
	_head_mat.set_shader_parameter("lichen", 0.3 + 0.7 * _smooth(t, T_HEAD + 1.0, T_HEAD + 4.0))
	_head_mat.set_shader_parameter("pulse", settle)
	# the crag wakes with the head: its ash slides off, and the green takes it
	_crag_mat.set_shader_parameter("ash", 1.0 - _smooth(t, T_HEAD, T_HEAD + 3.0))
	_crag_mat.set_shader_parameter("moss", _smooth(t, T_GROW + 1.5, T_GROW + 5.0) * 0.8)
	_crag_mat.set_shader_parameter("lichen", 0.3 + 0.7 * _smooth(t, T_HEAD + 1.0, T_HEAD + 4.0))
	_root_mat.set_shader_parameter("life", _smooth(t, T_GROW - 0.5, T_GROW + 4.5))
	var cry := _smooth(t, T_HEAD + 0.3, T_HEAD + 1.2)
	_head_crystal_mat.set_shader_parameter("glow_day", 0.05 + cry * (0.28 + hflash * 1.6))
	_head_crystal_mat.set_shader_parameter("glow_night", 0.8 + cry * (0.6 + hflash * 2.2))
	_head_crystal_mat.set_shader_parameter("ash_base", 0.55 * (1.0 - _smooth(t, T_HEAD, T_HEAD + 2.0)))
	_crystal_mat.set_shader_parameter("glow_day", 0.05 + _smooth(t, T_STONES, T_DAIS + 2.0) * (0.15 + dflash * 0.8))
	_crystal_mat.set_shader_parameter("glow_night", 0.8 + _smooth(t, T_STONES, T_DAIS + 2.0) * (0.35 + dflash * 1.0))
	_crystal_mat.set_shader_parameter("ash_base", 0.5 * (1.0 - _smooth(t, T_STONES, T_DAIS + 2.0)))
	_crystal_mat.set_shader_parameter("glow_color", CRYSTAL_COOL.lerp(CRYSTAL_GOLD, _smooth(t, T_STONES, T_DAIS + 1.0)))
	_head_crystal_mat.set_shader_parameter("glow_color", CRYSTAL_COOL.lerp(CRYSTAL_GOLD, cry))
	for i in _head_lights.size():
		_head_lights[i].light_energy = cry * (2.2 + hflash * 4.0 - settle * 0.8)
		_head_lights[i].visible = _head_lights[i].light_energy > 0.01
	# the column of light
	var rise := _smooth(t, T_BEAM, T_BEAM + 1.3)
	var bflash := _bump(t, T_BEAM, T_BEAM + 0.8, T_BEAM + 3.0)
	_beam.visible = rise > 0.0
	for m in _beam_mats:
		m.set_shader_parameter("rise", rise)
		m.set_shader_parameter("intensity", (0.55 + bflash * 1.4) * (1.0 - settle * 0.35))
	_center_light.light_energy = _smooth(t, T_DAIS + 1.0, T_BEAM) * 1.6 + rise * (1.4 + bflash * 5.0) * (1.0 - settle * 0.3)
	_center_light.visible = _center_light.light_energy > 0.01
	# the clouds part around the column and stay open over the waking land; the column itself is drawn with the sky
	_part_clouds(rise, (0.55 + bflash * 0.8) * (1.0 - settle * 0.42))
	# the echo
	var e_in := _smooth(t, T_ECHO, T_ECHO + 1.8)
	var e_dis := _ramp(t, T_ECHO + 3.8, T_ECHO + 5.4)
	if not awake:
		_echo_speak = 0.0
		_echo.visible = e_in > 0.0 and e_dis < 1.0
		_echo.position = _echo_base + Vector3(0.0, lerpf(-12.0, 0.0, 1.0 - pow(1.0 - e_in, 3.0)) + e_dis * 2.5, 0.0)
		_echo_mat.set_shader_parameter("intensity", e_in)
		_echo_mat.set_shader_parameter("dissolve", e_dis)
		_hair_mat.set_shader_parameter("intensity", _smooth(t, T_ECHO + 0.6, T_ECHO + 2.4))
		_hair_mat.set_shader_parameter("dissolve", e_dis)
		_halo_mat.set_shader_parameter("intensity", e_in * (1.0 - e_dis))
	elif _echo_speak <= 0.0:
		_echo.visible = false
	# growth ripples outward from the dais
	for m in _growth_mats:
		m.set_shader_parameter("grow_time", 1000.0 if awake else (t - T_GROW if t > 0.0 else -100.0))
		m.set_shader_parameter("glow", _smooth(t, T_GROW, T_GROW + 4.0))


## The sky opens over the site: Main's atmosphere clears its clouds around us and draws the column of light.
func _part_clouds(rise: float, intensity: float) -> void:
	var atmosphere: Variant = get_parent().get("atmosphere") if get_parent() else null
	if atmosphere != null and "clearing" in atmosphere:
		atmosphere.clearing = Vector4(center.x, center.y, center.z, rise * 0.9)
		var foot := to_global(Vector3(0.0, _dais_y() + DAIS_TOP, 0.0))
		atmosphere.beam = Vector4(foot.x, foot.y, foot.z, intensity * smoothstep(0.0, 0.05, rise))
		atmosphere.beam_top = rise * BEAM_HEIGHT * 1.05
		atmosphere.beam_fade = BEAM_HEIGHT


## Particle rates along the timeline (the awake state keeps a few going).
func _set_emitters(t: float) -> void:
	if _emit.is_empty():
		return
	var awake := state == &"awake"
	_rate("tremor", _bump(t, 0.1, 0.8, 4.5) * 1.0)
	for i in _stones.size():
		var t0: float = _stones[i].t0
		_rate("dust_%d" % i, _bump(t, t0 - 0.1, t0 + 0.4, t0 + 2.2))
		_rate("glyph_%d" % i, _smooth(t, t0 + 0.4, t0 + 1.0) * (0.25 if awake else 1.0 - _smooth(t, 7.0, 10.0) * 0.6))
	_rate("head_dust", _bump(t, T_HEAD - 0.4, T_HEAD + 0.6, T_HEAD + 2.8))
	_rate("head_sparks", _bump(t, T_HEAD + 0.2, T_HEAD + 1.0, T_HEAD + 4.0) + (0.2 if awake else 0.0))
	_rate("swirl", _smooth(t, T_BEAM - 0.2, T_BEAM + 0.6) * (1.0 - _smooth(t, 8.5, 11.0) * 0.88))
	_rate("echo_motes", _bump(t, T_ECHO + 0.5, T_ECHO + 2.0, T_ECHO + 5.6) + _bump(t, T_ECHO + 3.8, T_ECHO + 4.6, T_ECHO + 6.5) * 1.5)
	_rate("beam_sparks", _smooth(t, T_BEAM, T_BEAM + 0.5) * (1.0 - _smooth(t, 8.0, 11.0) * 0.5))
	_rate("pollen", _smooth(t, T_GROW, T_GROW + 3.0) * (0.55 if awake else 1.0))


func _rate(key: String, r: float) -> void:
	var p: GPUParticles3D = _emit.get(key)
	if p == null:
		return
	p.amount_ratio = clampf(r, 0.0, 1.0)
	var on := r > 0.003
	# The swirl's own particle shader keeps its motes alive at ratio 0: hidden until its moment, or they hang around
	# the sleeping site as a cloud of gold dots over the land and the sea.
	if key == "swirl":
		p.visible = on
	if p.emitting != on:
		p.emitting = on


## Keeps scattered vegetation and rocks off the site. Two Scatter quirks are worked around here:
## add_exclusion() samples its disc at the texel spacing of a cube face's centre, so toward the face
## edges (smaller texels) it leaves holes: it is called on a 3x3 grid of sub-texel offsets. And Scatter
## re-evaluates only cells whose surface data changed, so plants already standing inside the exclusion
## would stay: the touched tiles are marked unseen to force a full pass (they die like any plant).
func _clear_scatter(scatter: Scatter) -> void:
	var t := center.cross(Vector3.UP if absf(center.y) < 0.95 else Vector3.RIGHT).normalized()
	var b := center.cross(t)
	var step := PI * 0.5 / PlanetData.FACE_SIZE
	for oy in 3:
		for ox in 3:
			scatter.add_exclusion((center + (t * ox + b * oy) * step / 3.0).normalized(), EXCLUSION_M)
	var regions := {}
	for ring: float in [0.0, 0.5, 1.0]:
		for i in 16:
			var a := i * TAU / 16.0
			var d := (center + (t * cos(a) + b * sin(a)) * EXCLUSION_M * ring / data.radius).normalized()
			regions[PlanetData.region_of(d)] = true
	for key in regions:
		var tile: Variant = scatter._tiles.get(key)
		if tile != null and "seen" in tile:
			tile.seen = false
	scatter.refresh_regions(regions.keys(), true)


# --- Layout ---------------------------------------------------------------------------------------

## Y = up; Z = toward the nearest oasis on the ground plane (the head gazes that way).
func _site_basis() -> Basis:
	var up := center
	var toward := Vector3.ZERO
	var best := INF
	for o in data.oases:
		var od := Vector3(o.x, o.y, o.z)
		var ang := od.angle_to(up)
		if ang > 0.001 and ang < best:
			best = ang
			toward = od
	var z := toward - up * toward.dot(up)
	if z.length() < 0.01:
		z = up.cross(Vector3.RIGHT if absf(up.x) < 0.9 else Vector3.FORWARD)
	z = z.normalized()
	var x := up.cross(z).normalized()
	return Basis(x, up, z)


## Ground height (site-local Y) under a site-local horizontal point (curvature included).
func _ground_y(local: Vector3) -> float:
	var p := transform * Vector3(local.x, 0.0, local.z)
	var d := p.normalized()
	var g := d * (data.radius + data.height_at(d))
	return (g - transform.origin).dot(transform.basis.y)


func _mean_height(dir: Vector3, radius_m: float) -> float:
	var t := dir.cross(Vector3.UP if absf(dir.y) < 0.95 else Vector3.RIGHT).normalized()
	var b := dir.cross(t)
	var sum := data.height_at(dir)
	var n := 1
	for ring: float in [0.5, 1.0]:
		for i in 8:
			var a := i * TAU / 8.0
			var d := (dir + (t * cos(a) + b * sin(a)) * radius_m * ring / data.radius).normalized()
			sum += data.height_at(d)
			n += 1
	return sum / n


func _ground_range(points: Array) -> Vector2:
	var lo := INF
	var hi := -INF
	for p in points:
		var y := _ground_y(p)
		lo = minf(lo, y)
		hi = maxf(hi, y)
	return Vector2(lo, hi)


# --- Materials ------------------------------------------------------------------------------------

func _stone_material(model: String, seed_v: float) -> ShaderMaterial:
	var m := ShaderMaterial.new()
	m.shader = STONE_SHADER
	m.set_shader_parameter("stone_tex", load(TEX + "site_stone.png"))
	m.set_shader_parameter("stone_normal", load(TEX + "site_stone_n.png"))
	m.set_shader_parameter("baked_normal", load(MODELS + model + "_n.png"))
	m.set_shader_parameter("mask_tex", load(MODELS + model + "_mask.png"))
	m.set_shader_parameter("ash_tex", load(VEG + "ash_dust.png"))
	m.set_shader_parameter("ash_normal", load(VEG + "ash_dust_n.png"))
	m.set_shader_parameter("moss_tex", load(TEX + "site_moss.png"))
	m.set_shader_parameter("moss_normal", load(TEX + "site_moss_n.png"))
	m.set_shader_parameter("lichen_tex", load(TEX + "site_lichen.png"))
	m.set_shader_parameter("glow_color", GOLD)
	m.set_shader_parameter("seed", seed_v)
	# premium stone: the ring is one set: pale limestone keyed to the ash, whether the stone is rebuilt or not
	# stone rollout: the dais and the head are of the same stone, or the site reads as two values
	if model.begins_with("site_stone") or model == "site_dais" or model == "site_head" or model == "site_crag":
		m.set_shader_parameter("lichen_tex", load(VEG + "rock_lichen_crust.png"))
		m.set_shader_parameter("lichen_scale", 0.55)
		m.set_shader_parameter("stone_tex", load(TEX + "stone_limestone.png"))
		m.set_shader_parameter("stone_normal", load(TEX + "stone_limestone_n.png"))
		m.set_shader_parameter("tex_scale", 0.42)
		m.set_shader_parameter("detail_normal", 0.4)
		m.set_shader_parameter("rain_tint", Color(0.96, 0.84, 0.7))
		m.set_shader_parameter("tint", Color(1.2, 1.19, 1.15))
		m.set_shader_parameter("ash_floor", 0.05)
		m.set_shader_parameter("ash_color", Color(1.2, 1.18, 1.16))   # as pale as the ground's ash: the fallen stone lay darker than the land under it
		m.set_shader_parameter("ash_foot", 0.75)
		m.set_shader_parameter("glyph_soften", 0.8)
		m.set_shader_parameter("cavity_dark", 0.24)
		m.set_shader_parameter("sat_dormant", 0.42)
		m.set_shader_parameter("sat_awake", 0.8)
		m.set_shader_parameter("streaks", 0.5)   # the old stones' rain comes from the swatch alone; it blotches at the rebuilt stones' strength
		m.set_shader_parameter("lichen_value", 0.78)   # stone send-back: the crusts break the value up (darker), not only the colour
		m.set_shader_parameter("dead_moss", 0.6)   # stone wave 2: dry dead moss and stain in the hollows while the god sleeps
		# the rebuilt stones (art/blender/sites/site_stone_chisel.py) have rain and edge wear in a second mask
		if model == "site_head":
			m.set_shader_parameter("cavity_dark", 0.42)   # its relief is deep and broad: it keeps more of its shadow than the ring's fine carving
			m.set_shader_parameter("glyph_soften", 0.3)
		elif ResourceLoader.exists(MODELS + model + "_mask2.png"):
			m.set_shader_parameter("mask2_tex", load(MODELS + model + "_mask2.png"))
			m.set_shader_parameter("use_mask2", 1.0)
			m.set_shader_parameter("streaks", 0.72)
			m.set_shader_parameter("edge_wear", 0.5)
			m.set_shader_parameter("top_bleach", 0.3)
			m.set_shader_parameter("ledge_moss", 0.85)
			if model == "site_dais":
				m.set_shader_parameter("mask2_tone", 0.34)
	return m


func _mesh_of(model: String) -> Mesh:
	var scene: PackedScene = load(MODELS + model + ".glb")
	var root := scene.instantiate()
	var mi := _find_mesh(root)
	var mesh := mi.mesh if mi else null
	root.free()
	return mesh


static func _find_mesh(n: Node) -> MeshInstance3D:
	if n is MeshInstance3D:
		return n
	for c in n.get_children():
		var f := _find_mesh(c)
		if f:
			return f
	return null


func _mesh_node(model: String, mat: Material, node_name: String) -> MeshInstance3D:
	var mi := MeshInstance3D.new()
	mi.name = node_name
	mi.mesh = _mesh_of(model)
	mi.material_override = mat
	add_child(mi)
	return mi


# --- Parts ----------------------------------------------------------------------------------------

func _build_dais() -> void:
	var pts := [Vector3.ZERO]
	for i in 12:
		var a := i * TAU / 12.0
		pts.append(Vector3(sin(a), 0, cos(a)) * 8.5)
	var gr := _ground_range(pts)
	_dais_mat = _stone_material("site_dais", 0.3)
	_dais_mat.set_shader_parameter("ignite_mode", 2)
	_dais_mat.set_shader_parameter("ignite_origin", Vector3.ZERO)
	_dais_mat.set_shader_parameter("ignite_extent", 8.0)
	_dais_mat.set_shader_parameter("ignite_band", 1.4)
	_dais_mat.set_shader_parameter("upright", 0.0)
	_dais_mat.set_shader_parameter("glow_energy", 6.0)
	var dais := _mesh_node("site_dais", _dais_mat, "Dais")
	# level, its rim at least a little proud of the highest ground and never floating over the lowest
	dais.position.y = clampf((gr.x + gr.y) * 0.5, gr.y - 0.4, gr.x + 0.9)


func _build_head() -> void:
	var info: Dictionary = JSON.parse_string(FileAccess.get_file_as_string(MODELS + "site_head.json"))
	_head_mat = _stone_material("site_head", 0.7)
	_head_mat.set_shader_parameter("ignite_mode", 1)
	_head_mat.set_shader_parameter("ignite_extent", 22.0)
	_head_mat.set_shader_parameter("ignite_band", 2.5)
	_head_mat.set_shader_parameter("upright", 0.0)
	_head_mat.set_shader_parameter("tex_scale", 0.3)
	_head_mat.set_shader_parameter("mask2_tex", load(MODELS + "site_head_mask2.png"))
	_head_mat.set_shader_parameter("use_mask2", 1.0)
	if ResourceLoader.exists(MODELS + "site_head_paint.png"):
		# stone wave 2: the projection paint (six views), as value only
		_head_mat.set_shader_parameter("paint_tex", load(MODELS + "site_head_paint.png"))
		_head_mat.set_shader_parameter("paint_amount", 0.8)
	var jewel: Array = info.get("jewel", [0, 12, 0])
	_head_mat.set_shader_parameter("ignite_origin", Vector3(jewel[0], jewel[1], jewel[2]))
	_head = _mesh_node("site_head", _head_mat, "Head")
	# Seated by its chin, at the front: the land falls away behind it, and the crag fills that.
	_head.position = HEAD_POS + Vector3(0.0, _ground_y(HEAD_POS + Vector3(0.0, 0.0, CHIN_Z)) - CHIN_SINK, 0.0)
	_head.set_meta("crystals", info.get("crystals", []))
	# The crag it rests in, a hill's worth of the same stone.
	_crag_mat = _stone_material("site_crag", 0.91)
	_crag_mat.set_shader_parameter("ignite_mode", 1)
	_crag_mat.set_shader_parameter("upright", 0.0)
	_crag_mat.set_shader_parameter("tex_scale", 0.17)
	_crag_mat.set_shader_parameter("tint", Color(1.08, 1.06, 1.02))  # stone rollout: it bridges from the land's ash to the head
	_crag_mat.set_shader_parameter("detail_normal", 0.6)
	_crag_mat.set_shader_parameter("glow_energy", 0.0)
	_crag_mat.set_shader_parameter("streaks", 1.0)
	_crag_mat.set_shader_parameter("mask2_tone", 0.6)  # (stone wave 2: 0.3 left the slabs one cream; each slab its own tone now)
	# (at the ring's strength, awake, its broad ledges wore flat lime mats with hard edges)
	_crag_mat.set_shader_parameter("ledge_moss", 0.12)
	_crag_mat.set_shader_parameter("moss_tint", Color(0.62, 0.66, 0.5))
	_crag_mat.set_shader_parameter("edge_wear", 0.35)
	var crag := _mesh_node("site_crag", _crag_mat, "Crag")
	crag.position = _head.position
	# Roots gripping the head: dead and pale until it wakes.
	_root_mat = ShaderMaterial.new()
	_root_mat.shader = ROOT_SHADER
	_root_mat.set_shader_parameter("bark_tex", load(VEG + "bark_oak_old.png"))
	_root_mat.set_shader_parameter("bark_normal", load(VEG + "bark_oak_old_n.png"))
	_root_mat.set_shader_parameter("moss_tex", load(TEX + "site_moss.png"))
	var roots := _mesh_node("site_head_roots", _root_mat, "Roots")
	roots.position = _head.position


func _build_stones() -> void:
	for i in RING.size():
		var spec: Array = RING[i]
		var model: String = spec[0]
		var ang := deg_to_rad(spec[1])
		var r: float = RING_RADIUS + spec[2]
		var pos := Vector3(sin(ang), 0.0, cos(ang)) * r
		var pose: String = spec[5]
		var to_center := -Vector3(pos.x, 0.0, pos.z).normalized()
		# +Z (the glyph face) toward the centre, then jitter, then lean
		var b := Basis.looking_at(-to_center, Vector3.UP).rotated(Vector3.UP, deg_to_rad(spec[3]))
		var lean_axis := Vector3(cos(ang * 3.1 + i), 0.0, sin(ang * 3.1 + i)).normalized()
		var sink := 0.25 + 0.1 * (i % 3)
		if pose == "fallen":
			b = b * Basis(Vector3.RIGHT, deg_to_rad(-84.0))
			sink = 0.18
			# premium stone: it fell along the land: with a fixed direction most of it lay inside the hill, and only a dark corner of it showed
			var lie: Array = _fallen_lie(pos)
			if not lie.is_empty():
				b = lie[0]
				sink = lie[1]
		else:
			b = Basis(lean_axis, deg_to_rad(spec[4])) * b
		var mat := _stone_material(model, float(i) * 0.137)
		mat.set_shader_parameter("ignite_mode", 0)
		mat.set_shader_parameter("ignite_extent", 7.6 if model == "site_stone_c" else 6.6)
		mat.set_shader_parameter("upright", 0.0 if pose == "fallen" else 1.0)
		var node := _mesh_node(model, mat, "Stone%d" % i)
		# stone send-back: a darker damp foot, so the ring doesn't melt into the ash, and old stain under the broken tops
		mat.set_shader_parameter("foot_dark", 0.34)
		mat.set_shader_parameter("top_streak", 1.0)
		if node.mesh:
			mat.set_shader_parameter("top_y", node.mesh.get_aabb().end.y)
		node.transform = Transform3D(b.scaled(Vector3.ONE * STONE_SCALE), pos + Vector3(0.0, _ground_y(pos) - sink, 0.0))
		var st := {node = node, mat = mat, t0 = T_STONES + i * STONE_STEP, fallen = pose == "fallen", model = model}
		_stones.append(st)
		if pose == "broken":
			var top_mat := _stone_material("site_stone_e", float(i) * 0.137 + 0.05)
			top_mat.set_shader_parameter("ignite_mode", 1)
			top_mat.set_shader_parameter("ignite_origin", Vector3(0, 0, -2.2))
			top_mat.set_shader_parameter("ignite_extent", 4.5)
			top_mat.set_shader_parameter("upright", 0.0)
			var top := _mesh_node("site_stone_e", top_mat, "Stone%dTop" % i)
			var side := b.x * 2.6 - to_center * 1.2
			var tp := pos + side
			top.transform = Transform3D((Basis(Vector3.UP, ang + 0.9) * Basis(Vector3.RIGHT, 0.04)).scaled(Vector3.ONE * STONE_SCALE), tp + Vector3(0.0, _ground_y(tp) - 0.12, 0.0))
			_stones.append({node = top, mat = top_mat, t0 = st.t0 + 0.15, fallen = true, model = "site_stone_e"})
	# lights in front of each stone's glyphs, warm and soft
	for st in _stones:
		var node: MeshInstance3D = st.node
		var l := OmniLight3D.new()
		l.light_color = GOLD
		l.omni_range = 12.0
		l.omni_attenuation = 1.2
		l.light_energy = 0.0
		l.shadow_enabled = false
		l.light_specular = 0.3
		l.position = Vector3(0.0, 0.9, 1.4) if st.fallen else Vector3(0.0, 2.6, 1.3)
		node.add_child(l)
		st.light = l


## premium stone: the way a fallen stone lies: of 24 directions, the one where the ground under its length is straightest, clear of the dais and the other stones. Returns [basis (glyph face up), how far the origin goes below the ground there].
func _fallen_lie(pos: Vector3) -> Array:
	const LENGTH := 6.6 * STONE_SCALE
	const THICK := 0.46  # how far its centre line lies below the ground: the glyph face stays out of it
	var best: Array = []
	var best_cost := INF
	for k in 24:
		var a := k * TAU / 24.0
		var h := Vector3(cos(a), 0.0, sin(a))
		var tip := pos + h * LENGTH
		var mid := pos + h * LENGTH * 0.5
		if minf(Vector2(tip.x, tip.z).length(), Vector2(mid.x, mid.z).length()) < 11.0 or tip.z < -12.0:
			continue
		var clear := true
		for spec: Array in RING:
			var ang := deg_to_rad(spec[1])
			var other := Vector3(sin(ang), 0.0, cos(ang)) * (RING_RADIUS + float(spec[2]))
			if other.distance_to(pos) > 1.0 and (other.distance_to(tip) < 3.5 or other.distance_to(mid) < 3.0):
				clear = false
		if not clear:
			continue
		# a straight line through the ground along it
		var sx := 0.0
		var sy := 0.0
		var sxx := 0.0
		var sxy := 0.0
		var ys: Array[float] = []
		for s in 9:
			var t := LENGTH * s / 8.0
			var y := _ground_y(pos + h * t)
			ys.append(y)
			sx += t
			sy += y
			sxx += t * t
			sxy += t * y
		var slope := (9.0 * sxy - sx * sy) / (9.0 * sxx - sx * sx)
		var y0 := (sy - slope * sx) / 9.0
		var cost := 0.0
		for s in 9:
			cost = maxf(cost, absf(ys[s] - (y0 + slope * LENGTH * s / 8.0)))
		cost += absf(slope) * 1.5
		if cost < best_cost:
			best_cost = cost
			var ay := (h + Vector3.UP * slope).normalized()
			var ax := ay.cross(Vector3.UP).normalized()
			var az := ax.cross(ay).normalized()
			best = [Basis(ax, ay, az), _ground_y(pos) - y0 + THICK]
	return best


func _crystal_material(glow: Color) -> ShaderMaterial:
	var base: ShaderMaterial = load("res://assets/models/ash/materials/crystal.tres")
	var m: ShaderMaterial = base.duplicate()
	m.set_shader_parameter("glow_color", glow)
	m.set_shader_parameter("transmit_color", Color(1.0, 0.92, 0.8))
	m.set_shader_parameter("deep_color", Color(0.78, 0.74, 0.7))
	return m


func _build_crystals() -> void:
	_crystal_mat = _crystal_material(Color(1.0, 0.82, 0.55))
	_head_crystal_mat = _crystal_material(Color(1.0, 0.8, 0.5))
	var kinds := ["ash_crystal_cluster", "ash_crystal_spire", "ash_crystal_small"]
	# model heights (m): sizes below are the crystal heights wanted
	var tall := [2.5, 4.2, 0.93]
	var head_xf: Array = [[], [], []]
	var site_xf: Array = [[], [], []]
	# along the head's cracks and its crown
	for c in _head.get_meta("crystals", []):
		var p := Vector3(c.pos[0], c.pos[1], c.pos[2])
		var n := Vector3(c.normal[0], c.normal[1], c.normal[2]).normalized()
		var size: float = c.size
		var k := 1 if c.kind == "crown" else (0 if size > 1.1 else 2)
		var h := clampf(size * 0.9, 0.6, 1.8)
		if c.kind == "crown":
			h = size * 1.2
		elif c.kind == "jewel":
			k = 1
			h = 1.9
		var up := (n * 0.8 + Vector3.UP * 0.2).normalized() if c.kind != "jewel" else n
		head_xf[k].append(_crystal_xf(_head.transform * p, _head.transform.basis * up, h / tall[k]))
	# at the feet of the stones
	for st in _stones:
		var node: MeshInstance3D = st.node
		for j in 2:
			var a := _rng.randf() * TAU
			var off := Vector3(cos(a), 0.0, sin(a)) * _rng.randf_range(0.9, 1.6)
			var p := node.position + off
			p.y = _ground_y(p) - 0.15
			var k := 0 if _rng.randf() < 0.6 else 2  # spires read as pillars at this size
			site_xf[k].append(_crystal_xf(p, Vector3.UP.slerp(off.normalized(), 0.3), _rng.randf_range(0.9, 1.7) / tall[k]))
	# in the gaps of missing slabs in the dais, a few real clusters rather than litter (Blender x, y -> site x, -y)
	var spots := [[-4.9, 1.9], [2.0, -5.6], [4.6, 3.8], [-3.5, -5.2], [5.6, 4.9]]
	for s in spots:
		var p := Vector3(s[0], DAIS_TOP - 0.15, -s[1])
		p.y += _dais_y()
		site_xf[0].append(_crystal_xf(p, Vector3.UP.slerp(Vector3(s[0], 0, -s[1]).normalized(), 0.25), _rng.randf_range(0.9, 1.4) / tall[0]))
	var mound: Material = load("res://assets/models/ash/materials/ash_mound.tres")
	for i in kinds.size():
		var mesh := _mesh_of_scene("res://assets/models/ash/%s.glb" % kinds[i])
		_multimesh("Crystals%d" % i, mesh, site_xf[i], _crystal_mat, [], [mound])
		# on the head, the crystals grow straight out of the stone (no ash mound)
		var bare := ArrayMesh.new()
		bare.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, mesh.surface_get_arrays(0))
		_multimesh("HeadCrystals%d" % i, bare, head_xf[i], _head_crystal_mat)


func _dais_y() -> float:
	var d := get_node_or_null("Dais") as Node3D
	return d.position.y if d else 0.0


func _crystal_xf(p: Vector3, up: Vector3, s: float) -> Transform3D:
	var y := up.normalized()
	var x := y.cross(Vector3.FORWARD if absf(y.z) < 0.9 else Vector3.RIGHT).normalized()
	var z := x.cross(y)
	var b := Basis(x, y, z).rotated(y, _rng.randf() * TAU)
	return Transform3D(b.scaled(Vector3.ONE * s), p)


func _mesh_of_scene(path: String) -> Mesh:
	var scene: PackedScene = load(path)
	var root := scene.instantiate()
	var mi := _find_mesh(root)
	var mesh := mi.mesh
	root.free()
	return mesh


## A MultiMesh of `xfs` (site-local); surface 0 gets `mat`, the rest keep the mesh's own materials
## unless `mats` gives them. INSTANCE_CUSTOM from `custom` (Colors) or zeros.
func _multimesh(node_name: String, mesh: Mesh, xfs: Array, mat: Material, custom: Array = [], mats: Array = []) -> MultiMeshInstance3D:
	if xfs.is_empty():
		return null
	var mm := MultiMesh.new()
	mm.transform_format = MultiMesh.TRANSFORM_3D
	mm.use_custom_data = true
	mm.mesh = mesh
	mm.instance_count = xfs.size()
	for i in xfs.size():
		mm.set_instance_transform(i, xfs[i])
		mm.set_instance_custom_data(i, custom[i] if i < custom.size() else Color(0, 0, 0, 0))
	var mmi := MultiMeshInstance3D.new()
	mmi.name = node_name
	mmi.multimesh = mm
	if mesh.get_surface_count() > 1:
		# no per-surface overrides on a MultiMeshInstance3D: a copy of the mesh carries the materials
		var m2: Mesh = mesh.duplicate()
		m2.surface_set_material(0, mat)
		for s in range(1, m2.get_surface_count()):
			if s - 1 < mats.size():
				m2.surface_set_material(s, mats[s - 1])
		mm.mesh = m2
	else:
		mmi.material_override = mat
	add_child(mmi)
	return mmi


func _build_rubble() -> void:
	var kinds := ["rock_medium_a", "rock_medium_b", "rock_medium_a"]  # (the boulder scaled to rubble read as a clam shell)
	var xfs: Array = [[], [], []]
	var custom: Array = [[], [], []]
	for st in _stones:
		var node: MeshInstance3D = st.node
		for j in 4:
			var a := _rng.randf() * TAU
			var p := node.position + Vector3(cos(a), 0.0, sin(a)) * _rng.randf_range(1.2, 3.4)
			p.y = _ground_y(p) - 0.12
			var k := 0 if j < 2 else 1
			var s := _rng.randf_range(0.35, 0.9)
			xfs[k].append(Transform3D(Basis(Vector3.UP, _rng.randf() * TAU).scaled(Vector3.ONE * s), p))
			custom[k].append(Color(_rng.randf(), 0.55, 0.0, 0.0))
	for i in 10:
		var a := _rng.randf() * TAU
		var p := Vector3(cos(a), 0.0, sin(a)) * _rng.randf_range(9.6, 13.0)
		p.y = _ground_y(p) - 0.15
		var k := _rng.randi() % 3
		var s := _rng.randf_range(0.8, 1.7) if k == 2 else _rng.randf_range(0.4, 1.0)
		xfs[k].append(Transform3D(Basis(Vector3.UP, _rng.randf() * TAU).scaled(Vector3.ONE * s), p))
		custom[k].append(Color(_rng.randf(), 0.6, 0.0, 0.0))
	for i in kinds.size():
		var scene: PackedScene = load("res://assets/models/rocks/%s.tscn" % kinds[i])
		var root := scene.instantiate()
		var mi := _find_mesh(root)
		var mat: Material = mi.get_surface_override_material(0)
		var mesh := mi.mesh
		root.free()
		_multimesh("Rubble%d" % i, mesh, xfs[i], mat, custom[i])


## Patches over the ground: -1..1 in drifts of about 15 m (two seeds give two independent fields).
static func _drift(p: Vector3, seed_v: float) -> float:
	return 0.55 * sin(p.x * 0.31 + seed_v) * sin(p.z * 0.27 - seed_v * 1.7) + 0.45 * sin(p.x * 0.13 - p.z * 0.17 + seed_v * 3.1)


func _build_growth() -> void:
	var moss_mat := _growth_material(0, load(TEX + "site_moss.png"))
	var card_mat := _growth_material(1, load(TEX + "site_bloom.png"))
	var sets := {"site_moss": [[], []], "site_bloom_star": [[], []], "site_bloom_lily": [[], []], "site_bloom_daisy": [[], []],
		"site_bloom_fern": [[], []]}
	var dy := _dais_y()
	# Low settings keep the composition with fewer plants.
	var plenty: float = [0.45, 0.7, 1.0, 1.0][clampi(GameSettings.quality, 0, 3)]

	var add := func(model: String, p: Vector3, s: float, delay: float, yaw := -1.0) -> void:
		var b := Basis(Vector3.UP, _rng.randf() * TAU if yaw < 0.0 else yaw).scaled(Vector3(s, s * _rng.randf_range(0.85, 1.2), s))
		sets[model][0].append(Transform3D(b, p))
		sets[model][1].append(Color(delay + _rng.randf() * 0.6, _rng.randf(), 0.0, 0.0))

	# the dais: moss in the ring joints and at its rim, a few flowers breaking through
	for ring: float in [3.12, 4.78, 7.18, 8.05]:
		var n := int(ring * 2.6)
		for i in n:
			var a := (i + _rng.randf() * 0.6) * TAU / n
			var p := Vector3(sin(a), 0.0, cos(a)) * (ring + _rng.randf_range(-0.1, 0.1))
			p.y = dy + (DAIS_TOP - 0.04 if ring < 8.0 else 0.22)
			var delay := ring * 0.07
			var pick := _rng.randf()
			if pick < 0.62:
				add.call("site_moss", p, _rng.randf_range(0.28, 0.5), delay)
			elif pick < 0.86 or ring >= 8.0:
				add.call("site_bloom_daisy", p, _rng.randf_range(0.5, 0.8), delay)
			else:
				add.call("site_bloom_star", p, _rng.randf_range(0.5, 0.8), delay)
	# around the foot of each stone and the head: moss mats, ferns, the tall lilies
	var feet: Array = []
	for st in _stones:
		feet.append([(st.node as Node3D).position, 1.0 if not st.fallen else 1.8])
	for k in 11:
		var a := deg_to_rad(-75.0 + k * 15.0)
		feet.append([_head.position + Vector3(sin(a) * 12.0, 0.0, cos(a) * 13.5 + 1.5), 1.6])
	for f in feet:
		var c: Vector3 = f[0]
		var spread: float = f[1]
		for j in 10:
			if j >= 5 and _rng.randf() > plenty:
				continue
			var a := _rng.randf() * TAU
			var p := c + Vector3(cos(a), 0.0, sin(a)) * _rng.randf_range(0.7, 2.8) * spread
			p.y = _ground_y(p) - 0.04
			var delay := Vector2(p.x, p.z).length() * 0.07
			if j < 3:
				add.call("site_moss", p, _rng.randf_range(0.7, 1.5), delay)
			elif j < 5:
				add.call("site_bloom_fern", p, _rng.randf_range(0.8, 1.5), delay + 0.3)
			elif j < 7:
				add.call("site_bloom_lily", p, _rng.randf_range(0.9, 1.6), delay + 0.4)
			else:
				add.call("site_bloom_star", p, _rng.randf_range(0.8, 1.3), delay + 0.3)
	# a meadow between the stones, in drifts: star flowers toward the dais, daisies further out, moss under them
	for i in int(520 * plenty):
		var a := _rng.randf() * TAU
		var r := lerpf(8.9, 30.0, pow(_rng.randf(), 1.15))
		var p := Vector3(sin(a), 0.0, cos(a)) * r
		if (p - _head.position).length() < 11.0:
			continue
		var d1 := _drift(p, 1.3)
		var closeness := 1.0 - (r - 8.9) / 21.1
		if d1 < 0.1 - closeness * 0.75:
			continue
		p.y = _ground_y(p) - 0.04
		if p.y < dy - 9.0:
			continue  # not down the cliffs
		var d2 := _drift(p, 4.1)
		var pick := _rng.randf()
		var model := "site_bloom_daisy"
		if pick < 0.2:
			model = "site_moss"
		elif d2 > 0.15:
			model = "site_bloom_star"
		elif pick > 0.93:
			model = "site_bloom_lily"
		add.call(model, p, _rng.randf_range(0.7, 1.35) if model != "site_moss" else _rng.randf_range(0.6, 1.3), r * 0.07)
	# on the head, along the roots: moss where they lie flat, flowers where they catch
	var growth_info: Variant = JSON.parse_string(FileAccess.get_file_as_string(MODELS + "site_head_growth.json"))
	if growth_info is Dictionary:
		for an: Dictionary in growth_info.get("anchors", []):
			if _rng.randf() > plenty * 0.85:
				continue
			var pos := Vector3(an.pos[0], an.pos[1], an.pos[2])
			var nrm := Vector3(an.normal[0], an.normal[1], an.normal[2]).normalized()
			var y := nrm.slerp(Vector3.UP, 0.35).normalized()
			var x := y.cross(Vector3.FORWARD if absf(y.z) < 0.9 else Vector3.RIGHT).normalized()
			var z := x.cross(y)
			var s := _rng.randf_range(0.7, 1.2)
			var model := "site_moss" if _rng.randf() < 0.4 else ("site_bloom_star" if _rng.randf() < 0.65 else "site_bloom_daisy")
			var basis_a := Basis(x, y, z).rotated(y, _rng.randf() * TAU).scaled(Vector3(s, s, s))
			sets[model][0].append(Transform3D(basis_a, _head.position + pos + nrm * 0.02))
			sets[model][1].append(Color(float(an.get("along", 0.0)) * 4.0 + 0.8 + _rng.randf() * 0.8, _rng.randf(), 0.0, 0.0))
	for model in sets:
		var mat := moss_mat if model == "site_moss" else card_mat
		var mmi := _multimesh("Growth_" + model, _mesh_of(model), sets[model][0], mat, sets[model][1])
		if mmi:
			mmi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	_build_vines()


## Vines: ribbons along the roots on the head, and strips climbing the backs and edges of the standing stones.
func _build_vines() -> void:
	var head_mat := _growth_material(2, load(TEX + "site_vines.png"))
	var vines := _mesh_node("site_head_vines", head_mat, "Vines")
	vines.position = _head.position
	vines.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	var strip_mat := _growth_material(2, load(TEX + "site_vines.png"))
	strip_mat.set_shader_parameter("ribbon_instanced", 1.0)
	var xfs: Array = []
	var custom: Array = []
	for st in _stones:
		if st.fallen:
			continue
		var node: MeshInstance3D = st.node
		var model: String = st.model
		var half := 0.62 if model == "site_stone_c" else 0.8
		for j in 3:
			if j == 2 and _rng.randf() < 0.4:
				continue
			# 0: the back; 1, 2: an edge. The glyph face (+Z) stays clear.
			var side: float = [PI, PI * 0.5, -PI * 0.5][j]
			var r: float = 0.46 if j == 0 else half
			var b := Basis(Vector3.UP, side)
			var off := b * Vector3(_rng.randf_range(-0.25, 0.25) if j == 0 else 0.0, 0.0, r)
			var h := _rng.randf_range(2.8, 5.4)
			var w := _rng.randf_range(0.95, 1.5)
			xfs.append(node.transform * Transform3D(b.scaled(Vector3(w, h, 1.0)), off + Vector3(0.0, -0.1, 0.0)))
			custom.append(Color((node.position.length() * 0.07) + _rng.randf(), _rng.randf(), float(_rng.randi() % 4), 0.0))
	var mmi := _multimesh("Vines_stones", _mesh_of("site_vine_strip"), xfs, strip_mat, custom)
	if mmi:
		mmi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF


func _growth_material(mode: int, tex: Texture2D) -> ShaderMaterial:
	var m := ShaderMaterial.new()
	m.shader = GROWTH_SHADER
	m.set_shader_parameter("mode", mode)
	m.set_shader_parameter("tex", tex)
	m.set_shader_parameter("glow_color", GOLD)
	_growth_mats.append(m)
	return m


func _build_beam() -> void:
	_beam = Node3D.new()
	_beam.name = "Beam"
	_beam.position = Vector3(0.0, _dais_y() + DAIS_TOP - 0.05, 0.0)
	add_child(_beam)
	var wisps: Texture2D = load(TEX + "site_echo_wisps.png")
	var shafts: Texture2D = load(TEX + "site_light_shafts.png")
	# The column itself, from its foot all the way into the sky, is drawn by the atmosphere pass (AtmosphereEffect.beam, see
	# _part_clouds): that pass paints clouds over anything without depth, even clouds far behind it, so a column made of
	# meshes comes out cut in pieces with hard-edged cards around it. Only the flare on the dais is a mesh.
	var specs := [
		[2, 14.0, 1.0, 0.0, 1.1],    # the flare at its foot
	]
	for s in specs:
		var m := ShaderMaterial.new()
		m.shader = BEAM_SHADER
		m.set_shader_parameter("mode", s[0])
		m.set_shader_parameter("width", s[1])
		m.set_shader_parameter("height", s[2])
		m.set_shader_parameter("shaft_index", s[3])
		m.set_shader_parameter("energy", s[4])
		m.set_shader_parameter("fade_from", 0.05)  # it melts into the column the sky draws
		m.set_shader_parameter("wisps", wisps)
		m.set_shader_parameter("shafts", shafts)
		m.set_shader_parameter("flare", load(FXTEX + "soft_glow.png"))
		m.set_shader_parameter("glow_color", Color(1.0, 0.86, 0.62) if s[0] == 1 else GOLD)
		var mi := MeshInstance3D.new()
		mi.mesh = _tube_mesh() if s[0] == 0 else _card_mesh(s[0] == 2)
		mi.material_override = m
		mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		mi.custom_aabb = AABB(Vector3(-20, -1, -20), Vector3(40, BEAM_HEIGHT + 2, 40))
		mi.extra_cull_margin = 20.0
		_beam.add_child(mi)
		_beam_mats.append(m)


## An open cylinder of radius 1 from Y = 0 to 1 (the beam shader scales it).
static func _tube_mesh() -> ArrayMesh:
	var st := SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)
	var n := 24
	var rows := 24
	for j in rows:
		for i in n:
			var quad := [[i, j], [i + 1, j], [i + 1, j + 1], [i, j + 1]]
			for idx in [0, 1, 2, 0, 2, 3]:
				var a: float = float(quad[idx][0]) / n * TAU
				var y: float = pow(float(quad[idx][1]) / rows, 2.0)
				st.set_uv(Vector2(float(quad[idx][0]) / n, y))
				st.set_normal(Vector3(cos(a), 0.0, sin(a)))
				st.add_vertex(Vector3(cos(a), y, sin(a)))
	return st.commit()


## A quad from X = -0.5..0.5, Y = 0..1 (turned to the camera by the beam shader).
static func _card_mesh(flat := false) -> ArrayMesh:
	var st := SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)
	var rows := 1 if flat else 16
	for j in rows:
		var y0 := float(j) / rows if flat else pow(float(j) / rows, 2.0)
		var y1 := float(j + 1) / rows if flat else pow(float(j + 1) / rows, 2.0)
		for v in [[-0.5, y0, 0.0], [0.5, y0, 1.0], [0.5, y1, 1.0], [-0.5, y0, 0.0], [0.5, y1, 1.0], [-0.5, y1, 0.0]]:
			st.set_uv(Vector2(v[2], v[1]))
			st.set_normal(Vector3.BACK)
			st.add_vertex(Vector3(v[0], v[1], 0.0))
	return st.commit()


func _build_echo() -> void:
	_echo_mat = ShaderMaterial.new()
	_echo_mat.shader = ECHO_SHADER
	_echo_mat.set_shader_parameter("wisps", load(TEX + "site_echo_wisps.png"))
	_echo_mat.set_shader_parameter("face_tex", load(TEX + "site_echo_face.png"))
	_echo = MeshInstance3D.new()
	_echo.name = "Echo"
	_echo.mesh = _mesh_of("site_echo")
	_echo.material_override = _echo_mat
	_echo.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	add_child(_echo)
	_hair_mat = ShaderMaterial.new()
	_hair_mat.shader = HAIR_SHADER
	_hair_mat.set_shader_parameter("wisps", load(TEX + "site_echo_wisps.png"))
	var hair := MeshInstance3D.new()
	hair.name = "Hair"
	hair.mesh = _mesh_of("site_echo_hair")
	hair.material_override = _hair_mat
	hair.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	_echo.add_child(hair)
	# a soft glow behind the face, so it holds against a bright sky and lights the air around it
	_halo_mat = ShaderMaterial.new()
	_halo_mat.shader = HALO_SHADER
	_halo_mat.set_shader_parameter("flare", load(FXTEX + "soft_glow.png"))
	var halo := MeshInstance3D.new()
	halo.name = "Halo"
	var quad := QuadMesh.new()
	quad.size = Vector2.ONE
	halo.mesh = quad
	halo.material_override = _halo_mat
	halo.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	halo.extra_cull_margin = 40.0
	_echo.add_child(halo)
	# high over the head, looking out over the dais and down at whoever is watching
	_echo_base = _head.position + ECHO_OVER_HEAD
	_echo.position = _echo_base
	_echo.basis = Basis(Vector3.RIGHT, _echo_pitch).scaled(Vector3.ONE * ECHO_SCALE)
	_echo.visible = false


func _build_lights() -> void:
	_center_light = OmniLight3D.new()
	_center_light.name = "BeamLight"
	_center_light.light_color = Color(1.0, 0.82, 0.55)
	_center_light.omni_range = 34.0
	_center_light.omni_attenuation = 1.2
	_center_light.shadow_enabled = true
	_center_light.light_energy = 0.0
	_center_light.position = Vector3(0.0, _dais_y() + DAIS_TOP + 2.2, 0.0)
	add_child(_center_light)
	for p in [Vector3(-3.0, 9.0, 6.0), Vector3(4.0, 7.0, 9.0)]:
		var l := OmniLight3D.new()
		l.light_color = GOLD
		l.omni_range = 16.0
		l.omni_attenuation = 1.3
		l.light_energy = 0.0
		l.position = _head.position + p
		add_child(l)
		_head_lights.append(l)


# --- Particles ------------------------------------------------------------------------------------

func _build_fx() -> void:
	_fx = FxEffect.new()
	_fx.name = "Fx"
	_fx.duration = -1.0
	_fx.fade_in = 0.0
	add_child(_fx)
	var ash_puffs: Texture2D = load(FXTEX + ("ash_puffs.png" if ResourceLoader.exists(FXTEX + "ash_puffs.png") else "smoke.png"))
	var sparkle: Texture2D = load(FXTEX + "sparkle.png")
	var glyphs: Texture2D = load(TEX + "site_glyph_sheet.png")
	var dy := _dais_y()
	var up := Vector3.UP

	# dust lifting off the ash all over the site as the ground trembles
	var pm := _pm(up, 25.0, 0.4, 1.4)
	_ring(pm, 26.0, 6.0, 0.5)
	pm.gravity = Vector3(0.0, -0.15, 0.0)
	pm.scale_min = 3.0
	pm.scale_max = 6.5
	pm.color_ramp = _alpha_ramp(0.15, 0.6)
	_emitter("tremor", 260, 3.5, pm, _puff_mat(ash_puffs, Color(0.78, 0.76, 0.73), 0.7), Vector3.ZERO, false, true)
	# per stone: dust sloughing off, glyphs drifting up off the light
	for i in _stones.size():
		var st: Dictionary = _stones[i]
		var node: MeshInstance3D = st.node
		var h := 1.5 if st.fallen else 3.4
		var dp := _pm(Vector3.DOWN, 30.0, 0.2, 0.8)
		dp.emission_shape = ParticleProcessMaterial.EMISSION_SHAPE_BOX
		dp.emission_box_extents = Vector3(0.9, h, 0.6) if not st.fallen else Vector3(0.9, 0.5, 2.2)
		dp.gravity = Vector3(0.0, -2.2, 0.0)
		dp.damping_min = 0.4
		dp.damping_max = 0.8
		dp.scale_min = 0.7
		dp.scale_max = 1.8
		dp.scale_curve = _curve([[0.0, 0.4], [1.0, 1.0]])
		dp.color_ramp = _alpha_ramp(0.08, 0.5)
		_emitter("dust_%d" % i, 70, 2.6, dp, _puff_mat(ash_puffs, Color(0.8, 0.78, 0.75), 0.5),
			node.position + Vector3(0.0, h * 0.9 if not st.fallen else 0.6, 0.0), false, true)
		var gp := _pm(up, 12.0, 0.25, 0.7)
		gp.emission_shape = ParticleProcessMaterial.EMISSION_SHAPE_BOX
		gp.emission_box_extents = Vector3(0.5, h * 0.8, 0.5) if not st.fallen else Vector3(0.6, 0.3, 1.8)
		gp.gravity = Vector3(0.0, 0.12, 0.0)
		gp.angle_min = -12.0
		gp.angle_max = 12.0
		gp.scale_min = 0.22
		gp.scale_max = 0.42
		gp.color = Color(GOLD.r, GOLD.g, GOLD.b, 1.0)
		gp.color_ramp = _alpha_ramp(0.15, 0.55)
		var front := node.basis.z.normalized() * (0.55 if not st.fallen else 0.0) + (Vector3.UP * 0.5 if st.fallen else Vector3.ZERO)
		_emitter("glyph_%d" % i, 26, 5.0, gp, _glow_mat(glyphs, Vector2(4, 4), 3.0, 1.0), node.position + front + Vector3(0.0, h * 0.85 if not st.fallen else 0.4, 0.0))
	# the head: dust off its brow and sparks from its cracks
	var hp := _pm(Vector3.DOWN, 40.0, 0.3, 1.2)
	hp.emission_shape = ParticleProcessMaterial.EMISSION_SHAPE_BOX
	hp.emission_box_extents = Vector3(7.0, 3.0, 9.0)
	hp.gravity = Vector3(0.0, -2.0, 0.0)
	hp.scale_min = 1.5
	hp.scale_max = 3.5
	hp.color_ramp = _alpha_ramp(0.1, 0.5)
	_emitter("head_dust", 160, 3.0, hp, _puff_mat(ash_puffs, Color(0.8, 0.78, 0.75), 0.45), _head.position + Vector3(0, 9.0, 2.0), false, true)
	var sp := _pm(up, 25.0, 0.8, 2.4)
	sp.emission_shape = ParticleProcessMaterial.EMISSION_SHAPE_BOX
	sp.emission_box_extents = Vector3(6.0, 2.0, 8.0)
	sp.gravity = Vector3(0.0, 0.3, 0.0)
	sp.damping_min = 0.3
	sp.damping_max = 0.6
	sp.scale_min = 0.1
	sp.scale_max = 0.28
	sp.color = Color(1.0, 0.85, 0.6)
	sp.color_ramp = _alpha_ramp(0.05, 0.6)
	_emitter("head_sparks", 120, 3.5, sp, _glow_mat(sparkle, Vector2(2, 2), 4.0, 1.0), _head.position + Vector3(0, 9.0, 3.0))
	# motes swirling up around the column (a particle shader: deterministic spirals)
	var sw := ShaderMaterial.new()
	sw.shader = SWIRL_SHADER
	sw.set_shader_parameter("radius_min", 1.5)
	sw.set_shader_parameter("radius_max", 16.0)
	sw.set_shader_parameter("height_max", 3.0)
	sw.set_shader_parameter("rise_speed", 2.6)
	sw.set_shader_parameter("tint", Color(1.0, 0.86, 0.58, 1.0))
	sw.set_shader_parameter("size_min", 0.12)
	sw.set_shader_parameter("size_max", 0.32)
	_emitter("swirl", 600, 9.0, sw, _glow_mat(sparkle, Vector2(2, 2), 4.5, 1.0), Vector3(0.0, dy + DAIS_TOP, 0.0), true)
	# motes falling off the echo as it dissolves, drifting up
	var ep := _pm(up, 60.0, 0.4, 1.6)
	ep.emission_shape = ParticleProcessMaterial.EMISSION_SHAPE_BOX
	ep.emission_box_extents = Vector3(8.0, 8.0, 4.0)
	ep.gravity = Vector3(0.0, 0.5, 0.0)
	ep.damping_min = 0.2
	ep.damping_max = 0.4
	ep.scale_min = 0.14
	ep.scale_max = 0.34
	ep.color = Color(1.0, 0.9, 0.72)
	ep.color_ramp = _alpha_ramp(0.1, 0.55)
	_emitter("echo_motes", 300, 4.5, ep, _glow_mat(sparkle, Vector2(2, 2), 3.2, 1.0), _echo_base)
	# sparks climbing the column
	var bp := _pm(up, 4.0, 6.0, 16.0)
	_ring(bp, 1.2, 0.0, 0.5)
	bp.scale_min = 0.14
	bp.scale_max = 0.34
	bp.color = Color(1.0, 0.92, 0.75)
	bp.color_ramp = _alpha_ramp(0.05, 0.4)
	_emitter("beam_sparks", 160, 6.0, bp, _glow_mat(sparkle, Vector2(2, 2), 4.0, 1.0), Vector3(0.0, dy + DAIS_TOP, 0.0))
	# gold pollen hanging over the blooming ring: it stays, faintly, for as long as the site is awake
	var pl := _pm(up, 80.0, 0.05, 0.3)
	_ring(pl, 22.0, 6.0, 2.5)
	pl.gravity = Vector3(0.0, 0.03, 0.0)
	pl.scale_min = 0.05
	pl.scale_max = 0.13
	pl.color = Color(1.0, 0.88, 0.55)
	pl.color_ramp = _alpha_ramp(0.2, 0.6)
	_emitter("pollen", 90, 7.0, pl, _glow_mat(sparkle, Vector2(2, 2), 2.6, 1.0), Vector3(0.0, dy + 1.2, 0.0))


func _emitter(key: String, amount: int, lifetime: float, process: Material, mat: Material, local_pos: Vector3,
		local_coords := false, sort := false) -> GPUParticles3D:
	var p := GPUParticles3D.new()
	p.name = key
	p.amount = amount
	p.lifetime = lifetime
	p.fixed_fps = 30
	p.local_coords = local_coords
	p.process_material = process
	p.draw_order = GPUParticles3D.DRAW_ORDER_VIEW_DEPTH if sort else GPUParticles3D.DRAW_ORDER_INDEX
	p.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	p.visibility_aabb = AABB(Vector3(-40, -10, -40), Vector3(80, 120, 80))
	var quad := QuadMesh.new()
	quad.material = mat
	p.draw_pass_1 = quad
	p.position = local_pos
	p.emitting = false
	p.amount_ratio = 0.0
	p.visible = key != "swirl"  # (see _rate)
	_fx.add_child(p)
	_fx.add_emitter(p, 1.0, false)
	_emit[key] = p
	return p


static func _pm(dir: Vector3, spread: float, v_min: float, v_max: float) -> ParticleProcessMaterial:
	var pm := ParticleProcessMaterial.new()
	pm.direction = dir
	pm.spread = spread
	pm.initial_velocity_min = v_min
	pm.initial_velocity_max = v_max
	pm.gravity = Vector3.ZERO
	pm.anim_offset_max = 1.0
	pm.angle_min = -180.0
	pm.angle_max = 180.0
	return pm


static func _ring(pm: ParticleProcessMaterial, radius: float, inner: float, height: float) -> void:
	pm.emission_shape = ParticleProcessMaterial.EMISSION_SHAPE_RING
	pm.emission_ring_axis = Vector3.UP
	pm.emission_ring_radius = radius
	pm.emission_ring_inner_radius = inner
	pm.emission_ring_height = height


static func _alpha_ramp(fade_in: float, fade_out_from: float) -> GradientTexture1D:
	var g := Gradient.new()
	g.offsets = PackedFloat32Array([0.0, fade_in, fade_out_from, 1.0])
	g.colors = PackedColorArray([Color(1, 1, 1, 0), Color(1, 1, 1, 1), Color(1, 1, 1, 0.8), Color(1, 1, 1, 0)])
	var t := GradientTexture1D.new()
	t.gradient = g
	return t


static func _curve(points: Array) -> CurveTexture:
	var c := Curve.new()
	for p in points:
		c.add_point(Vector2(p[0], p[1]))
	var t := CurveTexture.new()
	t.curve = c
	return t


static func _puff_mat(tex: Texture2D, col: Color, opacity: float) -> ShaderMaterial:
	var m := ShaderMaterial.new()
	m.shader = PUFF_SHADER
	m.set_shader_parameter("puff_tex", tex)
	m.set_shader_parameter("albedo", col)
	m.set_shader_parameter("albedo_base", col * 0.8)
	m.set_shader_parameter("base_height", 2.0)
	m.set_shader_parameter("opacity", opacity)
	m.set_shader_parameter("erode", 0.55)
	m.set_shader_parameter("ambient", 1.1)
	m.set_shader_parameter("soft_distance", 1.5)
	return m


static func _glow_mat(tex: Texture2D, frames: Vector2, energy: float, emissive: float) -> ShaderMaterial:
	var m := ShaderMaterial.new()
	m.shader = GLOW_SHADER
	m.set_shader_parameter("tex", tex)
	m.set_shader_parameter("frames", frames)
	m.set_shader_parameter("energy", energy)
	m.set_shader_parameter("emissive", emissive)
	m.set_shader_parameter("min_pixels", 1.5)
	m.set_shader_parameter("soft_distance", 0.3)
	return m


## A gentle, ashen hilltop 90-160 m from the first oasis, away from the water (soft scores only, so
## some spot is always found).
static func pick_spot(planet: PlanetData) -> Vector3:
	var o := planet.oases[0]
	var c := Vector3(o.x, o.y, o.z)
	var t := c.cross(Vector3.UP).normalized()
	var b := c.cross(t)
	var best := Vector3.ZERO
	var best_score := -INF
	var best_info := ""
	for dist in range(90, 161, 10):
		for i in 48:
			var a := i * TAU / 48.0
			var d := c.rotated((t * cos(a) + b * sin(a)).normalized(), dist / planet.radius)
			var h := planet.height_at(d)
			if h < 1.5:
				continue
			var tt := d.cross(Vector3.UP).normalized()
			var bb := d.cross(tt)
			var rough := 0.0
			var ring := 0.0
			var wet := 0.0
			for k in 12:
				var ka := k * TAU / 12.0
				var off := (tt * cos(ka) + bb * sin(ka))
				var hn := planet.height_at((d + off * 12.0 / planet.radius).normalized())
				var hr := planet.height_at((d + off * 30.0 / planet.radius).normalized())
				var hw := planet.height_at((d + off * 45.0 / planet.radius).normalized())
				rough = maxf(rough, absf(hn - h))
				ring += hr / 12.0
				if hw < 0.5:
					wet += 1.0
			var prominence := h - ring
			var score := prominence * 0.8 + minf(h, 20.0) * 0.08 - maxf(rough - 1.0, 0.0) * 1.2 - wet * 0.6 \
					- absf(dist - 125.0) * 0.02 - planet.surface_at(d).g * 4.0
			if score > best_score:
				best_score = score
				best = d
				best_info = "h %.1f, prominence %.1f, roughness %.1f, wet %d" % [h, prominence, rough, wet]
	if best == Vector3.ZERO:
		best = c.rotated(t, 125.0 / planet.radius)
	print("site_test: spot %.0f m from the oasis, score %.2f (%s)" % [best.angle_to(c) * planet.radius, best_score, best_info])
	return best
