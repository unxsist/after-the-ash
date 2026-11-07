extends "res://src/dev/tribe_test.gd"
## Villagers v3 harness (Milestone 6): contact sheets of the new clips and the fade / weary / arrival
## effects on a patch of a 400 m planet (no world generation, about 1 GB). One run renders many images into
## its own offscreen viewport, then quits.
##
##   godot --rendering-driver vulkan --fixed-fps 10 res://scenes/dev/villagers_v3_test.tscn -- \
##       --out=the working notes [--mode=sheets|fade|all] [--time=day|dusk] [--size=1280x720]
##       [--clips=build,run] [--phases=6]
##
## sheets: per clip three sheets (adults, then children and the rest, then the named villagers): rows = variants, columns = phases
##         (once-clips from start to end), clock stopped. Files sheet_<clip>_<a|b>.png.
## fade:   fade_away on three villagers, captured as it runs (fade_<n>.png), then a weariness row
##         (weary.png: 0, 1/3, 2/3, 1) and an arrival shimmer (arrive_<n>.png).
##
## In-game check (the real planet, village and tribe through main.tscn; a heavy job):
##   godot --rendering-driver vulkan --fixed-fps 4 res://scenes/dev/villagers_v3_test.tscn -- --mode=plaza \
##       --view=plaza --hour=18.9 --shot=PATH --shot-size=1280x720 --shot-frames=2 [--demo-wait=5.5]
## Once the tribe is out, villagers in view near the camera get the new things: one passes away (lies down,
## glows and breaks into petals), three look weary, a few cheer, one runs in place, one shimmers; the shot is
## taken --demo-wait crowd seconds later.

const GROUPS := [
	[&"woman", &"man", &"elder_woman", &"elder_man", &"keeper"],
	[&"gatherer", &"mother", &"girl", &"boy", &"toddler"],
	[&"ilu", &"oru", &"mimi", &"sela", &"nahla"],  # the named villagers (Meshy, 2026-11-07)
]
const FADE_TIMES := [0.6, 2.2, 3.3, 3.9, 4.6, 5.2, 5.8, 6.5, 7.2, 8.0]

var _vp: SubViewport
var _cam: Camera3D
var _out := ""
var _sun: DirectionalLight3D


func _ready() -> void:
	if String(Shot.arg("mode", "")) == "plaza":
		_plaza.call_deferred()
		return
	var tod := String(Shot.arg("time", "day"))
	_sky_and_lights(tod)
	for ch in get_children():
		if ch is DirectionalLight3D and (ch as DirectionalLight3D).visible:
			_sun = ch
			_sun.directional_shadow_max_distance = 140.0
	_ground()
	crowd = Crowd.new()
	add_child(crowd)
	crowd.setup(40)
	crowd.follow_camera = false
	crowd.set_view_range(2000.0, 2100.0, 0.0)
	_out = String(Shot.arg("out", "the working notes"))
	if not _out.is_absolute_path():
		_out = ProjectSettings.globalize_path("res://").path_join("..").path_join(_out).simplify_path()
	DirAccess.make_dir_recursive_absolute(_out)
	var size := String(Shot.arg("size", "1280x720")).split("x")
	_vp = SubViewport.new()
	_vp.size = Vector2i(int(size[0]), int(size[1]))
	_vp.world_3d = get_tree().root.world_3d
	_vp.render_target_update_mode = SubViewport.UPDATE_ALWAYS
	_vp.positional_shadow_atlas_size = 2048
	add_child(_vp)
	_cam = Camera3D.new()
	_cam.near = 0.1
	_cam.far = 400.0
	_vp.add_child(_cam)
	_cam.current = true
	get_viewport().disable_3d = true
	_run.call_deferred()


func _run() -> void:
	var mode := String(Shot.arg("mode", "all"))
	if mode == "sheets" or mode == "all":
		await _sheets()
	if mode == "fade" or mode == "all":
		await _fade()
	print("villagers_v3_test: done")
	get_tree().quit()


func _save(name: String) -> void:
	await RenderingServer.frame_post_draw
	var img := _vp.get_texture().get_image()
	var path := _out.path_join(name)
	img.save_png(path)
	print("villagers_v3_test: saved ", path)


func _frames(n: int) -> void:
	for i in n:
		await get_tree().process_frame


func _clear() -> void:
	for h in crowd.count():
		crowd.set_shown(h, false)


var _spawned := {}


## A villager of `variant` (reusing hidden ones: the crowd only grows).
func _villager(variant: StringName, idx: int) -> int:
	var key := "%s_%d" % [variant, idx]
	if not _spawned.has(key):
		var h := crowd.spawn(variant)
		var rng := RandomNumberGenerator.new()
		rng.seed = hash(key)
		crowd.set_look(h, Crowd.random_look(variant, rng))
		_spawned[key] = h
	var hh: int = _spawned[key]
	crowd.set_shown(hh, true)
	return hh


func _sheets() -> void:
	var clips: Array = []
	if Shot.args.has("clips"):
		clips = Array(String(Shot.arg("clips")).split(",", false))
	else:
		clips = TribeDefs.ANIMS_M6.map(func(c): return String(c))
	var phases := int(Shot.arg("phases", "6"))
	for clip in clips:
		for g in GROUPS.size():
			_clear()
			crowd.clock_running = false
			var group: Array = GROUPS[g]
			var once := crowd.clip_once(&"woman", StringName(clip))
			var dx := 1.75 if clip == "lie" else 1.45
			for r in group.size():
				var v: StringName = group[r]
				for c in phases:
					var h := _villager(v, c)
					var x := (c - (phases - 1) * 0.5) * dx - (0.6 if clip == "lie" else 0.0)
					var z := -r * 2.5
					crowd.set_xform(h, _upright(x, z, 0.0))
					crowd.set_load(h, 0)
					var ph := float(c) / float(phases - 1 if once else phases)
					crowd.play(h, StringName(clip), 1.0, ph)
			crowd.settle()
			var center := _surface(0.0, -5.0)
			crowd.view_origin = center + center.normalized() * 8.0
			_frame_grid(center, 13.5)
			await _frames(6)
			await _save("sheet_%s_%s.png" % [clip, "abc"[g]])


## Telephoto camera from the front and above, framing a grid around `center` (nearly orthographic).
func _frame_grid(center: Vector3, width: float) -> void:
	var up := center.normalized()
	var fwd := Vector3(0, 0, 1)
	fwd = (fwd - up * up.dot(fwd)).normalized()  # toward the camera, along the surface
	var elev := deg_to_rad(26.0)
	_cam.fov = 5.0
	var dist := width * 0.5 / tan(deg_to_rad(_cam.fov * 0.5)) * 0.5625 * 1.04
	var pos := center + (fwd * cos(elev) + up * sin(elev)) * dist + up * 0.8
	_cam.look_at_from_position(pos, center + up * 0.8, up)


func _fade() -> void:
	_clear()
	crowd.clock_running = true
	var names: Array[StringName] = [&"woman", &"elder_man", &"girl"]
	var hs: Array[int] = []
	for i in names.size():
		var h := _villager(names[i], 100)
		crowd.set_xform(h, _upright((i - 1) * 2.2 - 0.5, 0.0, 0.0))
		crowd.play(h, &"idle", 1.0, 0.2)
		hs.append(h)
	var center := _surface(0.0, -0.2)
	var up := center.normalized()
	crowd.view_origin = center + up * 6.0
	_cam.fov = 30.0
	_cam.look_at_from_position(center + Vector3(0, 0, 1) * 9.5 + up * 3.4, center + up * 0.45, up)
	await _frames(3)
	var t0 := crowd.time
	var done := [0]
	crowd.faded_away.connect(func(_h): done[0] += 1)
	for h in hs:
		print("villagers_v3_test: fade_away takes %.1f s" % crowd.fade_away(h))
	var i := 0
	for t in FADE_TIMES:
		while crowd.time - t0 < t:
			await get_tree().process_frame
		await _save("fade_%02d.png" % i)
		i += 1
	while done[0] < hs.size() and crowd.time - t0 < 14.0:
		await get_tree().process_frame
	print("villagers_v3_test: faded_away emitted %d of %d, shown %s" % [done[0], hs.size(), hs.map(func(h): return crowd.is_shown(h))])
	# weariness: the same villager at 0, 1/3, 2/3 and 1
	_clear()
	for k in 4:
		var h := _villager(&"man", 200 + k)
		crowd.set_xform(h, _upright((k - 1.5) * 1.3, 0.0, 0.0))
		crowd.play(h, &"weary" if k > 0 else &"idle", 1.0, 0.1)
		crowd.set_weary(h, k / 3.0)
		var h2 := _villager(&"woman", 200 + k)
		crowd.set_xform(h2, _upright((k - 1.5) * 1.3, -1.6, 0.0))
		crowd.play(h2, &"idle", 1.0, 0.3)
		crowd.set_weary(h2, k / 3.0)
	_cam.fov = 26.0
	_cam.look_at_from_position(center + Vector3(0, 0, 1) * 7.5 + up * 2.6, center + Vector3(0, 0, -0.6) + up * 0.6, up)
	await _frames(8)
	await _save("weary.png")
	# an arrival: appear() with a shimmer
	_clear()
	var arr: Array[int] = []
	for k in 3:
		var v: StringName = [&"gatherer", &"toddler", &"mother"][k]
		var h := _villager(v, 300)
		crowd.set_xform(h, _upright((k - 1) * 1.4, 0.0, 0.0))
		crowd.set_shown(h, false)
		arr.append(h)
	_cam.look_at_from_position(center + Vector3(0, 0, 1) * 6.5 + up * 2.2, center + up * 0.7, up)
	await _frames(2)
	var t1 := crowd.time
	for h in arr:
		crowd.appear(h, &"idle")
		crowd.appear_glow(h)
	var n := 0
	for t in [0.3, 0.6, 1.0, 1.6]:
		while crowd.time - t1 < t:
			await get_tree().process_frame
		await _save("arrive_%02d.png" % n)
		n += 1


# --- In-game check -----------------------------------------------------------------------------------

func _plaza() -> void:
	Shot.hold()
	main = (load("res://scenes/main.tscn") as PackedScene).instantiate()
	add_child(main)
	var tr: Node = null
	var cr: Crowd = null
	while cr == null:
		await get_tree().process_frame
		tr = main.get("tribe")
		if tr and tr.get("crowd"):
			cr = tr.get("crowd")
	for i in 8:
		await get_tree().process_frame
	var cam := get_viewport().get_camera_3d()
	var picks := []
	for a in tr.get("_agents"):
		var h: int = a.h
		if not cr.is_shown(h):
			continue
		var pos: Vector3 = cr._insts[h].xform.origin
		if cam.is_position_in_frustum(pos) and int(a.state) == 1:
			picks.append([cam.global_position.distance_to(pos), h])
	picks.sort_custom(func(x, y): return x[0] < y[0])
	print("villagers_v3_test: %d resting villagers in view" % picks.size())
	var hs: Array = picks.map(func(x): return x[1])
	if hs.size() > 0:
		print("villagers_v3_test: fade_away takes %.1f s" % cr.fade_away(hs[0]))
	for k in range(1, mini(4, hs.size())):
		cr.set_weary(hs[k], 1.0)
		cr.play(hs[k], &"weary")
	for k in range(4, mini(8, hs.size())):
		cr.play(hs[k], &"cheer")
	if hs.size() > 8:
		cr.play(hs[8], &"look_up")
	if hs.size() > 9:
		cr.play(hs[9], &"build")
	if hs.size() > 10:
		cr.appear_glow(hs[10])
	var t0 := cr.time
	var wait := float(Shot.arg("demo-wait", "5.5"))
	while cr.time - t0 < wait:
		await get_tree().process_frame
	print("villagers_v3_test: shooting at %.1f s" % (cr.time - t0))
	Shot.release()
