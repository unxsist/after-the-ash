class_name TargetMarker
extends Node3D
## The spell aim (Milestone 7, the plan of milestone 7 "Spells and targeting"): exactly the area a spell
## covers, painted on the ground in the spell's colour. It follows the slope (it is projected onto whatever
## ground the depth buffer shows) and paints only the ground: trees, villagers and Liora standing in it stay
## clean (shaders/fx/aim_area.gdshader). The painted ring (GPT-image art) sits on the exact edge and turns
## slowly, a faint wash fills the inside and a slow ripple runs out to the edge; an invalid target turns it
## a dull ember-grey and stills it.
##
## Out of Liora's reach it keeps the area and adds only a faint dotted path along the ground from her to
## where she will stand to cast (set_walk). Rootbind over water previews the root bridge as a band from the
## shore (set_bridge). A pending order (she is on her way) shows a dimmer copy pinned at its target
## (set_pending).
##
##   marker.set_planet(data, world)   # the height (and lava) cubemaps: paint only the ground, lie on the sea
##   marker.set_spell(&"rain")        # tint and radius from SpellDefs (spells and totems); &"" hides it
##   marker.set_radius(20.0)          # metres on the ground
##   marker.set_valid(ok)
##   marker.place(hit_point, hit_point.normalized())
##   marker.set_walk(liora_pos, stand_pos) / clear_walk()
##   marker.set_bridge(shore_pos, target_pos, width_m) / clear_bridge()

const DIR := "res://assets/ui/spells/"
const SHADER := preload("res://shaders/fx/aim_area.gdshader")
## Where the painted ring's centre line sits in its texture, as a fraction of the half-width
## (normalised by art/tools/spell_ui_assets.py): the shader puts it on the area's edge.
const RING_AT := 0.86
## Areas smaller than this are drawn at this radius so they read from the sky.
const MIN_RADIUS := 3.0
const INVALID := Color(0.62, 0.34, 0.3)
## Brightness; kept low enough that the tint survives the tonemapper by day.
const ENERGY := 1.15
const PATH_ENERGY := 1.3
## Height of the projection boxes above and below the aim point (m): enough for the hills inside an area.
const DEPTH := 30.0

var _area: MeshInstance3D
var _path: MeshInstance3D
var _band: MeshInstance3D
var _area_mat: ShaderMaterial
var _path_mat: ShaderMaterial
var _band_mat: ShaderMaterial
var _id := &""
var _radius := 20.0
var _valid := true
var _pending := false
var _tint := Color.WHITE
var _target_tint := Color.WHITE
var _spin := 0.0
var _life := 0.0
var _clock := 0.0
var _still := 0.0
var _walk_on := false
var _walk_a := 0.0
var _walk_ends := PackedVector3Array()
var _band_on := false
var _band_a := 0.0
var _band_ends := PackedVector3Array()
var _band_width := 5.0
var _planet_radius := 400.0


func _ready() -> void:
	_area_mat = _material(0)
	_path_mat = _material(1)
	_band_mat = _material(2)
	_area = _box(_area_mat)
	_path = _box(_path_mat)
	_band = _box(_band_mat)
	# The path and the band live in world space (they run from Liora, not from the aim point).
	_path.top_level = true
	_band.top_level = true
	_path.visible = false
	_band.visible = false
	set_radius(_radius)
	visible = _id != &""
	# Whatever was asked before the marker entered the tree.
	_area_mat.set_shader_parameter("center_dir", global_basis.y.normalized())
	if _walk_on:
		set_walk(_walk_ends[0], _walk_ends[1])
	if _band_on:
		set_bridge(_band_ends[0], _band_ends[1], _band_width)


func _material(mode: int) -> ShaderMaterial:
	var m := ShaderMaterial.new()
	m.shader = SHADER
	m.render_priority = 4  # over the water and the spell effects
	m.set_shader_parameter("mode", mode)
	m.set_shader_parameter("ring_tex", _tex(DIR + "target_ring_glow.png"))
	m.set_shader_parameter("wash_tex", _tex(DIR + "target_wash_glow.png"))
	m.set_shader_parameter("dot_tex", _tex("res://assets/fx/soft_glow.png"))
	m.set_shader_parameter("ring_at", RING_AT)
	m.set_shader_parameter("planet_radius", _planet_radius)
	return m


static func _tex(path: String) -> Texture2D:
	return load(path) if ResourceLoader.exists(path) else null


func _box(mat: ShaderMaterial) -> MeshInstance3D:
	var mi := MeshInstance3D.new()
	var b := BoxMesh.new()
	b.size = Vector3.ONE
	mi.mesh = b
	mi.material_override = mat
	mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	mi.gi_mode = GeometryInstance3D.GI_MODE_DISABLED
	add_child(mi)
	return mi


## The planet the aim lies on: its height (and live lava) cubemaps keep the paint on the ground, and the
## sea surface catches it over water. Without it (test scenes) the aim paints any gentle slope in the box.
func set_planet(planet: PlanetData, sim: Node = null) -> void:
	if planet == null:
		return
	_planet_radius = planet.radius
	for m in [_area_mat, _path_mat, _band_mat]:
		m.set_shader_parameter("planet_radius", planet.radius)
		m.set_shader_parameter("height_map", planet.height_texture)
		m.set_shader_parameter("use_height", true)
		m.set_shader_parameter("use_sea", true)
		var lava: Variant = sim.get("lava_texture") if sim else null
		if lava is Texture:
			m.set_shader_parameter("lava_map", lava)
			m.set_shader_parameter("use_lava", true)


## The spell whose area to show; also sets its radius from SpellDefs. `&""` hides the marker.
func set_spell(id: StringName) -> void:
	var changed := id != _id
	_id = id
	visible = id != &""
	if not visible or not SpellDefs.has(id):
		clear_walk()
		clear_bridge()
		return
	_target_tint = _vivid(SpellDefs.color_of(id))
	if _tint == Color.WHITE or changed:
		_tint = _target_tint
	set_radius(float(SpellDefs.def_of(id)["radius_m"]))
	if changed:
		_life = 0.0


## The element's colour, a little more saturated: on pale ash a soft tint would read as white.
static func _vivid(c: Color) -> Color:
	return Color.from_hsv(c.h, minf(c.s * 1.35, 1.0), c.v)


func set_radius(m: float) -> void:
	_radius = maxf(m, MIN_RADIUS)
	if _area == null:
		return
	var w := _radius * 2.0 / RING_AT + 2.0
	_area.scale = Vector3(w, DEPTH * 2.0 + _radius * 0.6, w)
	_area_mat.set_shader_parameter("radius_m", _radius)


func set_valid(ok: bool) -> void:
	_valid = ok


## A dimmer, calmer copy that marks where a cast will land once Liora gets there.
func set_pending(on: bool) -> void:
	_pending = on


## Lays the area on the ground at `pos`, facing `up` (the local up, usually `pos.normalized()`).
func place(pos: Vector3, up: Vector3) -> void:
	var y := up.normalized()
	var ref := Vector3.FORWARD if absf(y.dot(Vector3.FORWARD)) < 0.9 else Vector3.RIGHT
	var x := ref.cross(y).normalized()
	global_transform = Transform3D(Basis(x, y, x.cross(y)), pos)
	if _area_mat:
		_area_mat.set_shader_parameter("center_dir", y)


## The cue that Liora walks there first: a faint dotted path along the ground from her to her stand point.
func set_walk(from: Vector3, to: Vector3) -> void:
	_walk_on = true
	_walk_ends = PackedVector3Array([from, to])
	if _path:
		_lay(_path, _path_mat, from, to, 2.0)


func clear_walk() -> void:
	_walk_on = false


## Rootbind over water: the band of the root bridge from the shore to the target.
func set_bridge(from: Vector3, to: Vector3, width_m: float) -> void:
	_band_on = true
	_band_ends = PackedVector3Array([from, to])
	_band_width = width_m
	if _band:
		_band_mat.set_shader_parameter("path_width", width_m)
		_lay(_band, _band_mat, from, to, width_m + 2.0)


func clear_bridge() -> void:
	_band_on = false


## Visual layers the aim paints on. Kept for the M6 API: the aim is a projection now and paints only the
## ground, so there is nothing to mask.
func set_cull_mask(_mask: int) -> void:
	pass


## A box around the arc from `from` to `to` (world points), with the shader's ends set.
func _lay(mi: MeshInstance3D, mat: ShaderMaterial, from: Vector3, to: Vector3, width: float) -> void:
	var a := from.normalized()
	var b := to.normalized()
	mat.set_shader_parameter("path_from", a)
	mat.set_shader_parameter("path_to", b)
	var mid := (a + b).normalized()
	if mid.length_squared() < 0.5:
		mid = a
	var length := a.angle_to(b) * _planet_radius
	var along := (b - a)
	along = (along - mid * along.dot(mid))
	if along.length_squared() < 1e-10:
		along = mid.cross(Vector3.RIGHT if absf(mid.x) < 0.9 else Vector3.FORWARD)
	along = along.normalized()
	var side := mid.cross(along).normalized()
	var r := (from.length() + to.length()) * 0.5
	# Deep enough for the curve of the planet under a long path, and the hills along it.
	var sag := length * length / (8.0 * _planet_radius)
	var h := DEPTH * 2.0 + sag * 2.0
	mi.global_transform = Transform3D(Basis(along * (length + 4.0), mid * h, side * (width * 2.0 + 2.0)),
			mid * (r - sag * 0.5))


func _process(delta: float) -> void:
	if not visible or _area == null:
		return
	_life += delta
	var live := 0.0 if not _valid else (0.45 if _pending else 1.0)
	_still = lerpf(_still, live, 1.0 - exp(-delta * 6.0))
	_clock += delta * (0.25 + 0.75 * _still)
	var target := _target_tint if _valid else INVALID
	_tint = _tint.lerp(target, 1.0 - exp(-delta * 10.0))
	_spin += delta * (0.16 if _valid else 0.03)
	var appear := smoothstep(0.0, 0.25, _life)
	var dim := (0.55 if _pending else 1.0) * (1.0 if _valid else 0.7)
	var y := global_basis.y.normalized()
	var x := global_basis.x.normalized().rotated(y, _spin)
	_area_mat.set_shader_parameter("tangent_dir", x)
	_area_mat.set_shader_parameter("tint", _tint)
	_area_mat.set_shader_parameter("energy", ENERGY)
	_area_mat.set_shader_parameter("opacity", appear * dim)
	_area_mat.set_shader_parameter("clock", _clock)
	_area_mat.set_shader_parameter("life", _still)
	# The walk path and the bridge band fade in and out on their own.
	_walk_a = move_toward(_walk_a, 1.0 if _walk_on else 0.0, delta * 4.0)
	_path.visible = _walk_a > 0.0
	if _path.visible:
		_path_mat.set_shader_parameter("tint", _tint.lerp(Color(1.0, 0.92, 0.75), 0.35))
		_path_mat.set_shader_parameter("energy", PATH_ENERGY)
		_path_mat.set_shader_parameter("opacity", _walk_a * appear * dim * 0.85)
		_path_mat.set_shader_parameter("clock", _clock)
		_path_mat.set_shader_parameter("life", _still)
	_band_a = move_toward(_band_a, 1.0 if _band_on else 0.0, delta * 4.0)
	_band.visible = _band_a > 0.0
	if _band.visible:
		_band_mat.set_shader_parameter("tint", _tint)
		_band_mat.set_shader_parameter("energy", ENERGY)
		_band_mat.set_shader_parameter("opacity", _band_a * appear * dim)
		_band_mat.set_shader_parameter("clock", _clock)
		_band_mat.set_shader_parameter("life", _still)
