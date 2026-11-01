class_name FakeVillage
extends Node3D
## Stand-in for the real Village (same API, the plan of milestone 3) so the tribe can be built and tested
## on its own: huts on a ring around a central fire, a shrine, terraced field spots, a woodpile, a grove
## edge, a water spot and path waypoints, each with a simple marker mesh. It lights the fire at dusk.

signal built

var pois: Array[Dictionary] = []
var data: PlanetData
var center := Vector3.UP
var radius := 38.0

var _e1 := Vector3.RIGHT
var _e2 := Vector3.FORWARD
var _fire_light: OmniLight3D
var _fire_glow: MeshInstance3D
var _mat_cache := {}


func build(p_data: PlanetData, p_center: Vector3, radius_m: float, scatter: Scatter = null) -> void:
	data = p_data
	center = p_center.normalized()
	radius = radius_m
	_e1 = center.cross(Vector3.UP if absf(center.y) < 0.95 else Vector3.RIGHT).normalized()
	_e2 = center.cross(_e1)
	if scatter:
		scatter.add_exclusion(center, radius * 1.05)
	var rng := RandomNumberGenerator.new()
	rng.seed = 11
	# the fire at the heart of the village
	var fire_xy := _flattest(Vector2.ZERO, 8.0)
	_add(TribeDefs.Poi.FIRE, fire_xy, Vector2(1, 0), 40)
	_fire_marker(fire_xy)
	# huts on a ring, doors facing the fire
	var huts := 9
	for i in huts:
		var a := TAU * i / huts + rng.randf_range(-0.12, 0.12)
		var r := radius * rng.randf_range(0.55, 0.68)
		var hub := fire_xy + Vector2(cos(a), sin(a)) * r
		hub = _flattest(hub, 3.0)
		var out := (hub - fire_xy).normalized()
		var door := hub - out * 2.6
		_add(TribeDefs.Poi.HUT, door, -out, 4)
		_hut_marker(hub, out, rng)
		# a path waypoint in front of every door, and the ring path around the fire
		_add(TribeDefs.Poi.PATH, hub - out * 4.2, out, 0)
	for i in 10:
		var a := TAU * (i + 0.5) / 10
		_add(TribeDefs.Poi.PATH, fire_xy + Vector2(cos(a), sin(a)) * radius * 0.36, Vector2(cos(a), sin(a)), 0)
	# the shrine on one side, fields and the grove on the other
	var shrine_dir := Vector2(cos(2.2), sin(2.2))
	var shrine := _flattest(fire_xy + shrine_dir * radius * 0.92, 4.0)
	_add(TribeDefs.Poi.SHRINE, shrine, -shrine_dir, 24)
	_shrine_marker(shrine)
	_add(TribeDefs.Poi.PATH, shrine - shrine_dir * 5.0, shrine_dir, 0)
	var field_dir := Vector2(cos(-0.6), sin(-0.6))
	var field_c := fire_xy + field_dir * radius * 1.08
	var side := Vector2(-field_dir.y, field_dir.x)
	for row in 3:
		for k in 5:
			var p := field_c + side * (k - 2) * 3.4 + field_dir * (row - 1) * 3.0
			_add(TribeDefs.Poi.FIELD, p, side, 2)
	_field_marker(field_c, field_dir, side)
	_add(TribeDefs.Poi.PATH, field_c - field_dir * 7.0, field_dir, 0)
	var wood := fire_xy + Vector2(cos(1.0), sin(1.0)) * radius * 0.85
	_add(TribeDefs.Poi.WOODPILE, wood, Vector2(-cos(1.0), -sin(1.0)), 4)
	_woodpile_marker(wood)
	for k in 3:
		var a := 0.6 + k * 0.4
		var g := fire_xy + Vector2(cos(a), sin(a)) * radius * 1.25
		_add(TribeDefs.Poi.GROVE, g, -Vector2(cos(a), sin(a)), 3)
	var water := _find_water(fire_xy)
	_add(TribeDefs.Poi.WATER, water, (water - fire_xy).normalized(), 4)
	built.emit()


func pois_of(type: int) -> Array:
	return pois.filter(func(p): return p.type == type)


func set_hour(h: float) -> void:
	var lit := h >= 17.5 or h < 6.0
	if _fire_light:
		_fire_light.visible = lit
		_fire_glow.visible = lit


## World point on the ground for village-plane coordinates (meters from the village centre).
func plane_to_world(xy: Vector2) -> Vector3:
	var d := (center + (_e1 * xy.x + _e2 * xy.y) / data.radius).normalized()
	return d * (data.radius + maxf(data.height_at(d), 0.0))


func _add(type: int, xy: Vector2, facing_xy: Vector2, capacity: int) -> void:
	var pos := plane_to_world(xy)
	var up := pos.normalized()
	var f := _e1 * facing_xy.x + _e2 * facing_xy.y
	f = (f - up * f.dot(up)).normalized()
	pois.append({"type": type, "pos": pos, "up": up, "facing": f, "capacity": capacity})


## The flattest dry spot near xy (searching a small disc).
func _flattest(xy: Vector2, search: float) -> Vector2:
	var best := xy
	var best_s := INF
	for i in 25:
		var c := xy + Vector2(i % 5 - 2, i / 5 - 2) * search * 0.5
		var h := data.height_at((center + (_e1 * c.x + _e2 * c.y) / data.radius).normalized())
		if h < 0.8:
			continue
		var s := 0.0
		for k in 6:
			var o := c + Vector2.from_angle(k * TAU / 6.0) * 3.0
			s += absf(data.height_at((center + (_e1 * o.x + _e2 * o.y) / data.radius).normalized()) - h)
		s += c.distance_to(xy) * 0.05
		if s < best_s:
			best_s = s
			best = c
	return best


func _find_water(from: Vector2) -> Vector2:
	var best := from + Vector2(radius * 1.3, 0)
	var best_d := INF
	for i in 64:
		var a := TAU * i / 64.0
		for r in [0.7, 1.0, 1.3, 1.6, 2.0]:
			var p: Vector2 = from + Vector2.from_angle(a) * radius * r
			var h := data.height_at((center + (_e1 * p.x + _e2 * p.y) / data.radius).normalized())
			if h < 1.2 and h > 0.0 and r < best_d:
				best_d = r
				best = p
	return best


# --- markers ---------------------------------------------------------------------------------------

func _mat(col: Color, emit := 0.0) -> ShaderMaterial:
	var key := str(col) + str(emit)
	if _mat_cache.has(key):
		return _mat_cache[key]
	var m := ShaderMaterial.new()
	m.shader = Shader.new()
	m.shader.code = MARKER_SHADER
	m.set_shader_parameter("albedo", col)
	m.set_shader_parameter("emit", emit)
	_mat_cache[key] = m
	return m


func _place(mesh: Mesh, xy: Vector2, mat: Material, lift := 0.0, yaw := 0.0, scale := Vector3.ONE) -> MeshInstance3D:
	var mi := MeshInstance3D.new()
	mi.mesh = mesh
	mi.material_override = mat
	var pos := plane_to_world(xy)
	var up := pos.normalized()
	var f := (_e1 - up * _e1.dot(up)).normalized()
	var b := Basis(up.cross(f), up, f).rotated(up, yaw).scaled(scale)
	mi.transform = Transform3D(b, pos + up * lift)
	add_child(mi)
	return mi


func _hut_marker(hub: Vector2, out: Vector2, rng: RandomNumberGenerator) -> void:
	var wall := CylinderMesh.new()
	wall.top_radius = 2.2
	wall.bottom_radius = 2.35
	wall.height = 1.9
	wall.radial_segments = 20
	_place(wall, hub, _mat(Color(0.72, 0.6, 0.45)), 0.85)
	var dome := SphereMesh.new()
	dome.radius = 2.55
	dome.height = 2.6
	dome.radial_segments = 20
	dome.rings = 10
	_place(dome, hub, _mat(Color(0.3, 0.42, 0.2).lerp(Color(0.42, 0.48, 0.24), rng.randf())), 1.75)
	var door := BoxMesh.new()
	door.size = Vector3(0.9, 1.4, 0.3)
	var dxy := hub - out * 2.2
	_place(door, dxy, _mat(Color(0.12, 0.08, 0.05)), 0.6, -atan2(out.y, out.x) + PI * 0.5)


func _fire_marker(xy: Vector2) -> void:
	for k in 10:
		var st := SphereMesh.new()
		st.radius = 0.22
		st.height = 0.3
		var a := k * TAU / 10.0
		_place(st, xy + Vector2.from_angle(a) * 0.75, _mat(Color(0.45, 0.43, 0.4)), 0.08)
	var logs := CylinderMesh.new()
	logs.top_radius = 0.07
	logs.bottom_radius = 0.07
	logs.height = 0.9
	for k in 3:
		var mi := _place(logs, xy, _mat(Color(0.25, 0.17, 0.1)), 0.15, k * 1.05)
		mi.rotate_object_local(Vector3.RIGHT, PI * 0.5)
	var glow := SphereMesh.new()
	glow.radius = 0.35
	glow.height = 0.7
	_fire_glow = _place(glow, xy, _mat(Color(1.0, 0.5, 0.15), 6.0), 0.35)
	_fire_light = OmniLight3D.new()
	_fire_light.light_color = Color(1.0, 0.6, 0.28)
	_fire_light.light_energy = 3.5
	_fire_light.omni_range = 14.0
	_fire_light.shadow_enabled = true
	_fire_light.position = plane_to_world(xy) + plane_to_world(xy).normalized() * 1.0
	add_child(_fire_light)


func _shrine_marker(xy: Vector2) -> void:
	var stone := BoxMesh.new()
	stone.size = Vector3(0.7, 1.8, 0.4)
	_place(stone, xy, _mat(Color(0.55, 0.53, 0.5)), 0.85)
	var trunk := CylinderMesh.new()
	trunk.top_radius = 0.18
	trunk.bottom_radius = 0.3
	trunk.height = 3.0
	_place(trunk, xy + Vector2(1.6, 0.8), _mat(Color(0.3, 0.22, 0.15)), 1.4)
	var crown := SphereMesh.new()
	crown.radius = 2.0
	crown.height = 3.2
	_place(crown, xy + Vector2(1.6, 0.8), _mat(Color(0.85, 0.6, 0.68)), 3.6)


func _field_marker(c: Vector2, along: Vector2, side: Vector2) -> void:
	var plot := BoxMesh.new()
	plot.size = Vector3(18.0, 0.08, 10.0)
	_place(plot, c, _mat(Color(0.36, 0.26, 0.17)), 0.02, -atan2(side.y, side.x))
	var row := BoxMesh.new()
	row.size = Vector3(17.0, 0.25, 0.45)
	for k in 5:
		_place(row, c + along * (k - 2) * 1.9, _mat(Color(0.35, 0.55, 0.2)), 0.1, -atan2(side.y, side.x))


func _woodpile_marker(xy: Vector2) -> void:
	var log := CylinderMesh.new()
	log.top_radius = 0.12
	log.bottom_radius = 0.12
	log.height = 1.6
	for k in 6:
		var mi := _place(log, xy + Vector2((k % 3) * 0.26 - 0.26, 0.0), _mat(Color(0.38, 0.27, 0.17)), 0.12 + (k / 3) * 0.22, 0.0)
		mi.rotate_object_local(Vector3.FORWARD, PI * 0.5)
	var block := CylinderMesh.new()
	block.top_radius = 0.28
	block.bottom_radius = 0.3
	block.height = 0.45
	_place(block, xy + Vector2(1.2, 0.6), _mat(Color(0.45, 0.33, 0.2)), 0.22)


const MARKER_SHADER := """
shader_type spatial;
#include "res://shaders/include/planet_light.gdshaderinc"
uniform vec4 albedo : source_color = vec4(0.5);
uniform float emit = 0.0;
varying vec3 wpos;
void vertex() { wpos = (MODEL_MATRIX * vec4(VERTEX, 1.0)).xyz; }
void fragment() {
	ALBEDO = albedo.rgb;
	ROUGHNESS = 0.9;
	vec3 wn = normalize((INV_VIEW_MATRIX * vec4(NORMAL, 0.0)).xyz);
	EMISSION = ALBEDO * sky_ambient(wpos, wn) + albedo.rgb * emit;
}
"""
