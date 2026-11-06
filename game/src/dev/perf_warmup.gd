class_name PerfWarmup
extends RefCounted
## Behind the loading screen, shows the GPU (and the audio loader) once what the player would otherwise
## meet for the first time in play, where each first time is a hitch: a shader or pipeline compiled on
## the spot (Metal compiles them when first drawn), a sound decoded on the first cast.
##   - every spell and UI sound (Sfx; or Sfx.prewarm() when it has one)
##   - every spell effect, spawned for a few frames in front of the camera (or SpellFx.prewarm())
##   - every vegetation kind, near and far meshes, opaque and mid-fade (the visibility-range cross-fades
##     draw in the transparent pass, another pipeline), with their shadows
##   - the places the camera goes first: the village close up and from above, the plaza, the sacred site
##   - the valley mist (Godot's volumetric fog and its fog shader), which otherwise first runs at dawn
## Main awaits run() before LoadingScreen.finish(); it costs a few frames (seconds on a software GPU).

const FRAMES := 2

## The warm effects' materials and meshes, kept for the whole session: Godot frees a generated shader
## (ParticleProcessMaterial, BaseMaterial3D) when the last material using it goes, so an effect created
## after all of its kind were freed builds its shaders again (measured on a machine without a GPU by perf_fx.tscn: rain
## 1 ms to create while another lives, 36 ms after the last was freed; a volcano 1 ms vs 239 ms plus an
## 859 ms frame).
static var _keep: Array = []


static func run(main: Node) -> void:
	var t0 := Time.get_ticks_usec()
	var camera: PlanetCamera = main.camera
	var data: PlanetData = main.data
	var tree := main.get_tree()
	var saved := {focus = camera._focus_goal, alt = camera._altitude_goal, heading = camera._heading_goal,
		tilt = camera._tilt_goal, pitch = camera.pitch_override, yaw = camera.frame_yaw}
	camera.pitch_override = 0.0
	camera.frame_yaw = 0.0
	_sounds()
	var village: Node3D = main.get("village")
	var center: Vector3 = (village.get("center") as Vector3).normalized() if village else main.oasis_dir
	# The village close up, with every effect and every vegetation kind in front of the camera.
	camera.look_from(center, 42.0, deg_to_rad(25.0), -22.0)
	camera.snap()
	var spot := center * (data.radius + maxf(data.height_at(center), 0.0))
	var made: Array = []
	var sky: Node = main.get("sky")
	if sky and "warm_mist" in sky:
		sky.set("warm_mist", true)
	made.append_array(_effects(main, spot, center))
	var scatter: Node = main.get("_scatter")
	if scatter and scatter.has_method("warm_meshes"):
		made.append_array(scatter.call("warm_meshes", main, spot, center))
	for i in FRAMES + 2:
		await tree.process_frame
	if sky and "warm_mist" in sky:
		sky.set("warm_mist", false)
	for n in made:
		if is_instance_valid(n):
			_hold(n)
			n.queue_free()
	# Where the camera goes first: the plaza, the village from higher up (far trees fading), the site.
	var views: Array = [[center, 16.0, -42.0], [center, 170.0, 0.0]]
	var site: Node3D = main.get("site")
	if site:
		views.append([(main.site_dir as Vector3), 30.0, -14.0])
	# M8 sacred: what is hidden until its moment: the echo, the column of light, the small wildlife and the deer.
	var fauna: Node = main.get_node_or_null("Fauna")
	if site and site.has_method("warm_draw"):
		site.call("warm_draw", true)
	if fauna and fauna.has_method("warm_draw"):
		fauna.call("warm_draw", true)
	for v in views:
		camera.look_from(v[0], v[1], deg_to_rad(25.0), v[2])
		camera.snap()
		for i in FRAMES:
			await tree.process_frame
	if site and site.has_method("warm_draw"):
		site.call("warm_draw", false)
	if fauna and fauna.has_method("warm_draw"):
		fauna.call("warm_draw", false)
	camera.look_from(saved.focus, saved.alt, saved.heading, saved.tilt)
	camera.pitch_override = saved.pitch
	camera.frame_yaw = saved.yaw
	camera.snap()
	print("warmup: %d ms" % ((Time.get_ticks_usec() - t0) / 1000))


## Every sound loaded once (Sfx loads a sound's variations the first time it plays).
static func _sounds() -> void:
	var sfx: Script = load("res://src/audio/sfx.gd") if ResourceLoader.exists("res://src/audio/sfx.gd") else null
	if sfx == null:
		return
	if _has(sfx, "prewarm"):
		sfx.call("prewarm")
		return
	for id in sfx.get_script_constant_map().get("IDS", []):
		sfx.call("length_of", id)


## One of each spell effect at `pos` (they free themselves; the caller frees them sooner).
static func _effects(main: Node, pos: Vector3, up: Vector3) -> Array:
	var fx: Script = load("res://src/fx/spell_fx.gd") if ResourceLoader.exists("res://src/fx/spell_fx.gd") else null
	if fx == null:
		return []
	if _has(fx, "prewarm"):
		# The effects' own warm-up (the mana and magic part knows its effects best).
		var args: Array = [main] if _arg_count(fx, "prewarm") > 0 else []
		fx.callv("prewarm", args)
		return []
	var out: Array = []
	var p := pos + up.cross(Vector3.UP if absf(up.y) < 0.95 else Vector3.RIGHT).normalized() * 6.0
	var calls := [
		["cast", [main, p, up, Color(1.0, 0.86, 0.55), 6.0]],
		["rain", [main, p, up, 10.0, 3.0]],
		["spring", [main, p, up]],
		["sprout", [main, p, up, 5.0]],
		["uplift", [main, p, up, 8.0, 3.0]],
		["volcano", [main, p, up, 3.0]],
		["steam", [main, p, up, 1.0]],
	]
	for c in calls:
		if _has(fx, c[0]):
			var n: Variant = fx.callv(c[0], c[1])
			if n is Node:
				out.append(n)
	return out


## Keeps the materials and meshes of a node tree alive (see _keep).
static func _hold(n: Node) -> void:
	if n is GPUParticles3D:
		var p := n as GPUParticles3D
		if p.process_material:
			_keep.append(p.process_material)
		for i in p.draw_passes:
			if p.get_draw_pass_mesh(i):
				_keep.append(p.get_draw_pass_mesh(i))
	if n is GeometryInstance3D and (n as GeometryInstance3D).material_override:
		_keep.append((n as GeometryInstance3D).material_override)
	if n is MeshInstance3D and (n as MeshInstance3D).mesh:
		_keep.append((n as MeshInstance3D).mesh)
	for c in n.get_children():
		_hold(c)


static func _has(script: Script, method: String) -> bool:
	for m in script.get_script_method_list():
		if m.name == method:
			return true
	return false


static func _arg_count(script: Script, method: String) -> int:
	for m in script.get_script_method_list():
		if m.name == method:
			return (m.args as Array).size()
	return 0
