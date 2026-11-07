extends "res://src/dev/village_test.gd"
## Shows any new asset under the game's light and materials, at a chosen distance and angle: the last check of the premium asset
## workflow (the working notes, stage 9). It stands on the kit gallery's little world (no planet, about 5 s a shot).
##
## Run from game/ (no import needed for a glb outside res://, it's read at run time):
##   godot_console --rendering-driver vulkan res://scenes/dev/asset_view.tscn -- --glb=build/demo_jar/demo_jar.glb --dist=20 --pitch=45 \
##       --hour=15 --shot=build/demo_jar/godot.jpg --shot-size=2560x1440
## Options:
##   --glb=PATH        a .glb (res://..., or relative to the repo root, or absolute) or a .tscn (Scatter's rocks and plants, with their materials)
##   --dist=M          camera distance in metres (the game's: plaza 16, village 42, low 55, village-far 95). --dists=20,50,100 takes one shot each: <shot>_d20.jpg ...
##   --pitch=DEG       degrees down from the horizon (default 45). The game's village camera works at about 22-45.
##   --yaw=DEG         the camera's side of the asset: 0 looks at the asset's Blender +Y side (doors), 90 its +X side (default -30: at the default hour the sun then comes from the side and the asset's shadow shows)
##   --hour=H          sun position (default 15); --hours=9,15,18.5 takes one shot each
##   --target=Y        height to look at (default: half the asset's height)
##   --fov=DEG         default 50, the game's
##   --surfaces=a,b    material slot names for kit pieces, in surface order: they get VillageKit's materials. Without it each surface uses the kit material of the same name if
##                     there is one, else what the glb brought: embedded maps through the village shader (--pbr=standard keeps Godot's StandardMaterial3D, which stands black in shade here)
##   --kit-id=ID       use kit.json's surfaces for ID
##   --material=a,b    .tres materials per surface (res:// paths; the last one repeats): for a glb on the rocks' or plants' shaders. Wins over everything else.
##   --ground=yard     trodden earth (default) or moss
##   --no-person       no 1.7 m scale figure beside it
## Saves JPGs with village_test's _capture and quits by itself (a watchdog kills it after 120 s).

var _asset_root: Node3D
var _height := 1.0


func _ready() -> void:
	Shot.hold()
	get_tree().create_timer(120.0, true, false, true).timeout.connect(func() -> void:
		push_error("asset_view: timed out")
		OS.kill(OS.get_process_id()))
	cam = Camera3D.new()
	cam.fov = float(Shot.arg("fov", "50"))
	cam.near = 0.05
	cam.far = 12000.0
	add_child(cam)
	cam.make_current()
	if Shot.args.has("lod"):  # premium buildings: --lod=PIXELS sets the viewport's mesh_lod_threshold (0: always the full mesh), to compare a far view against its automatic LOD
		cam.get_viewport().mesh_lod_threshold = float(Shot.arg("lod", "1"))
	LoadingScreen.call("_hide")
	var hours := String(Shot.arg("hours", Shot.arg("hour", "15"))).split(",", false)
	var dists := String(Shot.arg("dists", Shot.arg("dist", "40"))).split(",", false)
	var path := String(Shot.arg("glb", ""))
	if path == "":
		push_error("asset_view: pass --glb=PATH")
		_exit()
		return
	_asset_root = _load_asset(path)
	if _asset_root == null:
		push_error("asset_view: can't load " + path)
		_exit()
		return
	add_child(_asset_root)
	_premium_shadow(path)
	var at := _surface(0.0, 0.0)
	_asset_root.global_transform = _upright(at, 0.0)
	_apply_materials(_asset_root)
	var box := _world_aabb(_asset_root)
	_height = maxf(box.end.y - at.y, 0.2)
	print("asset_view: size %s, %d triangles, %d surfaces" % [str(box.size), _tris(_asset_root), _surfaces(_asset_root)])
	if not Shot.args.has("no-person"):
		_add_person(at + Vector3((box.size.x * 0.5 + 0.55), 0.0, 0.0))
	var base := String(Shot.arg("shot", "build/asset_view.jpg")).get_basename()
	for h in hours:
		var sky := _kit_sky(float(h))
		_set_ground()
		for d in dists:
			_aim(float(d))
			var tag := ""
			if dists.size() > 1:
				tag += "_d" + d
			if hours.size() > 1:
				tag += "_h" + h.replace(".", "")
			await _capture(base + tag + ".jpg")
		for n in sky:
			n.queue_free()
	_exit()


## premium vegetation: a plant with a shadow proxy (<id>_shadow.tscn) shows here as in the game: its cards cast nothing, the proxy casts the shadows.
func _premium_shadow(path: String) -> void:
	var proxy_path := path.get_basename() + "_shadow.tscn"
	if not path.ends_with(".tscn") or not ResourceLoader.exists(proxy_path):
		return
	for mi: MeshInstance3D in _asset_root.find_children("*", "MeshInstance3D", true, false):
		mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	var proxy := (load(proxy_path) as PackedScene).instantiate() as Node3D
	_asset_root.add_child(proxy)
	for mi: MeshInstance3D in proxy.find_children("*", "MeshInstance3D", true, false):
		mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_SHADOWS_ONLY


func _load_asset(path: String) -> Node3D:
	var res_path := path
	if path.ends_with(".tscn") or path.begins_with("res://"):
		if ResourceLoader.exists(res_path):
			var packed := load(res_path) as PackedScene
			return packed.instantiate() as Node3D if packed else null
	var abs_path := path
	if path.begins_with("res://"):
		abs_path = ProjectSettings.globalize_path(path)
	elif not path.is_absolute_path():
		abs_path = ProjectSettings.globalize_path("res://").path_join("..").path_join(path).simplify_path()
	var doc := GLTFDocument.new()
	var state := GLTFState.new()
	var err := doc.append_from_file(abs_path, state)
	if err != OK:
		push_error("asset_view: glTF error %d on %s" % [err, abs_path])
		return null
	return doc.generate_scene(state) as Node3D


func _apply_materials(root: Node) -> void:
	var names: Array = []
	if Shot.args.has("surfaces"):
		names = String(Shot.arg("surfaces")).split(",", false)
	var kit := VillageKit.get_kit()
	if Shot.args.has("kit-id"):
		names = kit.info(String(Shot.arg("kit-id"))).get("surfaces", [])
	var forced := String(Shot.arg("material", "")).split(",", false)
	for mi: MeshInstance3D in root.find_children("*", "MeshInstance3D", true, false):
		var mesh: Mesh = mi.mesh
		if mesh == null:
			continue
		for s in mesh.get_surface_count():
			if not forced.is_empty():
				mi.set_surface_override_material(s, load(forced[mini(s, forced.size() - 1)]))
				continue
			if mi.get_surface_override_material(s) != null or mi.material_override != null:
				continue  # (a .tscn from the catalog brings its own shader)
			var key := ""
			if s < names.size():
				key = String(names[s])
			else:
				var mat := mesh.surface_get_material(s)
				if mat:
					key = mat.resource_name
			if kit.materials.has(key):
				mi.set_surface_override_material(s, kit.materials[key])
				print("asset_view: surface %d uses the kit's '%s'" % [s, key])
			else:
				var m := mesh.surface_get_material(s)
				if m is BaseMaterial3D and String(Shot.arg("pbr", "game")) == "game":
					mi.set_surface_override_material(s, _game_material(m as BaseMaterial3D))
					print("asset_view: surface %d: '%s' through the village shader, with its own maps" % [s, m.resource_name])
				else:
					print("asset_view: surface %d keeps '%s' (%s)" % [s, m.resource_name if m else "none", m.get_class() if m else "-"])


## The game's light comes through its shaders (space is black, so sky light is emission: planet_light.gdshaderinc): a plain StandardMaterial3D stands black in the shade.
## So embedded maps go through the village shader unless --pbr=standard: albedo, normal, ORM (R AO, G roughness).
func _game_material(bm: BaseMaterial3D) -> ShaderMaterial:
	var m := ShaderMaterial.new()
	m.shader = VillageKit.VILLAGE_SHADER
	m.set_shader_parameter("albedo_tex", bm.albedo_texture)
	m.set_shader_parameter("tint", bm.albedo_color)
	m.set_shader_parameter("hue_variation", 0.0)
	m.set_shader_parameter("roughness_value", bm.roughness)
	if bm.normal_enabled and bm.normal_texture:
		m.set_shader_parameter("normal_tex", bm.normal_texture)
		m.set_shader_parameter("has_normal", true)
	var orm: Texture2D = bm.roughness_texture if bm.roughness_texture else bm.metallic_texture
	if orm:
		m.set_shader_parameter("orm_tex", orm)
		m.set_shader_parameter("has_orm", true)
	return m


func _aim(d: float) -> void:
	var target := _surface(0.0, 0.0) + Vector3.UP * float(Shot.arg("target", str(_height * 0.5)))
	var pitch := deg_to_rad(float(Shot.arg("pitch", "45")))
	var yaw := deg_to_rad(float(Shot.arg("yaw", "-30")))
	# Blender +Y (door side) is Godot -Z, Blender +X is Godot +X
	var dir := Vector3(sin(yaw) * cos(pitch), sin(pitch), -cos(yaw) * cos(pitch))
	cam.look_at_from_position(target + dir * d, target, Vector3.UP)


func _add_person(at: Vector3) -> void:
	var body := MeshInstance3D.new()
	var capsule := CapsuleMesh.new()
	capsule.radius = 0.17
	capsule.height = 1.7
	body.mesh = capsule
	var m := ShaderMaterial.new()
	m.shader = VillageKit.VILLAGE_SHADER
	m.set_shader_parameter("tint", Color(0.42, 0.47, 0.56))
	m.set_shader_parameter("hue_variation", 0.0)
	body.material_override = m
	body.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF  # (it must never shade the asset)
	add_child(body)
	body.global_position = at + Vector3.UP * 0.85


## Trodden earth instead of the gallery's moss, by default: the asset's value reads against what it stands on (--ground=moss keeps the moss).
func _set_ground() -> void:
	if String(Shot.arg("ground", "yard")) != "yard":
		return
	for c in get_children():
		if c is MeshInstance3D and (c as MeshInstance3D).mesh is SphereMesh:
			var mat := (c as MeshInstance3D).material_override as ShaderMaterial
			mat.set_shader_parameter("albedo_tex", load("res://assets/textures/village/village_yard.png"))
			mat.set_shader_parameter("tint", Color(1.0, 0.98, 0.94))
			mat.set_shader_parameter("triplanar", 0.4)


func _world_aabb(root: Node) -> AABB:
	var out := AABB()
	var first := true
	for mi: MeshInstance3D in root.find_children("*", "MeshInstance3D", true, false):
		var b: AABB = mi.global_transform * mi.get_aabb()
		out = b if first else out.merge(b)
		first = false
	return out


func _tris(root: Node) -> int:
	var n := 0
	for mi: MeshInstance3D in root.find_children("*", "MeshInstance3D", true, false):
		var m: Mesh = mi.mesh
		for s in m.get_surface_count():
			var arr := m.surface_get_arrays(s)
			var idx: Variant = arr[Mesh.ARRAY_INDEX]
			n += (idx as PackedInt32Array).size() / 3 if idx != null else (arr[Mesh.ARRAY_VERTEX] as PackedVector3Array).size() / 3
	return n


func _surfaces(root: Node) -> int:
	var n := 0
	for mi: MeshInstance3D in root.find_children("*", "MeshInstance3D", true, false):
		n += mi.mesh.get_surface_count()
	return n
