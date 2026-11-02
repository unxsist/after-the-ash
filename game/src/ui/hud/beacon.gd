extends Node3D
## A world marker's presence on the planet (art/mockups/hud5_a.png): a tall soft column of warm light
## rising from the ground, and a ring of light painted on the ground at its foot. The column is a
## billboard standing on its foot along the camera's up, so it always rises straight up the screen
## (a world-vertical one leans out wildly near the screen edges under the pitched god camera). It fades when the camera comes close (it would only blind) and stays
## modest from orbit. The glyph on top and the label are 2D (markers.gd) so they stay crisp.

const Kit := preload("res://src/ui/hud/hud_kit.gd")

## Column size in meters at the village view; it grows a little with distance so it still reads
## from high above.
const HEIGHT := 46.0
const WIDTH := 9.0
const BASE_RADIUS := 7.0
const TINT := Color(1.0, 0.78, 0.42)

var up := Vector3.UP
var _column: MeshInstance3D
var _mat: ShaderMaterial
var _base: Decal
var _t := 0.0
var _fade := 0.0
var _target_alpha := 1.0


func _init() -> void:
	_column = MeshInstance3D.new()
	var q := QuadMesh.new()
	q.size = Vector2(WIDTH, HEIGHT)
	q.center_offset = Vector3(0, HEIGHT * 0.5, 0)
	_column.mesh = q
	_mat = ShaderMaterial.new()
	_mat.shader = _column_shader()
	_mat.set_shader_parameter("tex", Kit.hud_tex("beacon_column.png"))
	_mat.set_shader_parameter("tint", TINT)
	_column.material_override = _mat
	_column.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	_column.extra_cull_margin = HEIGHT
	add_child(_column)

	_base = Decal.new()
	_base.texture_albedo = Kit.hud_tex("beacon_base.png")
	_base.texture_emission = Kit.hud_tex("beacon_base_glow.png")
	_base.modulate = TINT
	_base.emission_energy = 1.4
	_base.albedo_mix = 0.35
	_base.upper_fade = 0.3
	_base.lower_fade = 0.3
	_base.normal_fade = 0.2
	_base.size = Vector3(BASE_RADIUS * 2.0, 24.0, BASE_RADIUS * 2.0)
	add_child(_base)


static var _shader: Shader


static func _column_shader() -> Shader:
	if _shader == null:
		_shader = Shader.new()
		_shader.code = COLUMN_SHADER
	return _shader


## Stands on the ground at `pos` (planet centred at the origin: up is the position's direction).
func place(pos: Vector3) -> void:
	up = pos.normalized() if pos.length() > 1.0 else Vector3.UP
	var ref := Vector3.FORWARD if absf(up.dot(Vector3.FORWARD)) < 0.9 else Vector3.RIGHT
	var x := up.cross(ref).normalized()
	var z := x.cross(up).normalized()
	# Its parent (GameUI's world node) sits at the origin: local is global, even before it enters
	# the tree.
	transform = Transform3D(Basis(x, up, z), pos)


## Where the 2D glyph floats: where the column's light fades out (straight above its foot on screen).
func top() -> Vector3:
	var cam := Kit.camera()
	var axis := cam.global_basis.y if cam else up
	return position + axis * HEIGHT * 0.62 * scale.y


func appear() -> void:
	_target_alpha = 1.0


func vanish() -> void:
	_target_alpha = 0.0


func gone() -> bool:
	return _target_alpha == 0.0 and _fade <= 0.01


func _process(delta: float) -> void:
	_t += delta
	_fade = move_toward(_fade, _target_alpha, delta * (0.8 if _target_alpha > 0.0 else 1.6))
	if Kit.quick():
		_fade = _target_alpha
	var cam := Kit.camera()
	var near := 1.0
	var grow := 1.0
	if cam:
		var dist := cam.global_position.distance_to(global_position)
		# Gone up close; full from a village view on; a little larger from far away.
		near = smoothstep(18.0, 60.0, dist)
		grow = clampf(dist / 260.0, 1.0, 1.8)
	scale = Vector3(grow, grow, grow)
	var breath := 0.85 + 0.15 * sin(_t * 1.6)
	_mat.set_shader_parameter("alpha", _fade * near * breath)
	_base.modulate = Color(TINT, _fade * (0.75 + 0.25 * breath))
	_base.rotate_object_local(Vector3.UP, delta * 0.25)
	visible = _fade > 0.001


const COLUMN_SHADER := """shader_type spatial;
render_mode unshaded, blend_add, depth_draw_never, cull_disabled, shadows_disabled;
uniform sampler2D tex : source_color, filter_linear_mipmap, repeat_disable;
uniform vec4 tint : source_color = vec4(1.0, 0.78, 0.42, 1.0);
uniform float alpha = 1.0;
uniform float energy = 1.6;
void vertex() {
	// A billboard standing on the marker's foot: across = camera right, along = camera up.
	float s = length(MODEL_MATRIX[1].xyz);
	vec3 world = MODEL_MATRIX[3].xyz + (INV_VIEW_MATRIX[0].xyz * VERTEX.x + INV_VIEW_MATRIX[1].xyz * VERTEX.y) * s;
	VERTEX = (inverse(MODEL_MATRIX) * vec4(world, 1.0)).xyz;
}
void fragment() {
	vec3 c = texture(tex, UV).rgb;
	// Soft at the foot where it meets the ground, and rising light drifting up the column.
	float foot = smoothstep(1.0, 0.94, UV.y);
	float drift = 0.85 + 0.15 * sin(UV.y * 18.0 + TIME * 2.2);
	ALBEDO = c * tint.rgb * energy * alpha * foot * drift;
}"""
