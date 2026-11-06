extends Node
## Sacred site harness. Starts the real game through main.tscn (which builds the site) and frames it.
##
## Run from game/ (pass --fixed-fps 4 before `--` for anything animated, so each frame is 0.25 s):
##   godot_console --rendering-driver vulkan --fixed-fps 4 res://scenes/dev/site_test.tscn -- \
##       --shot=build/x/site.jpg --shot-size=2560x1440 --no-mission \
##       [--state=dormant|awakening|awake] [--t=2.5,5,7] [--hour=H] [--view=close|mid|far|orbit|ground|head|face]
##       [--frames=N] [--clouds=0] [--orbit-alt=M] [--plan=STATE/VIEW/HOUR,...] [--green[=FRAMES]]
## --green: the hill as players see it after the awakening: Main's life and rain, fast-forwarded (40 steps a frame).
## Views besides the site's own: awakening (the First Rain's frame), from-village, site, site-far, birds (beside a bird).
## dormant / awake save <shot>; awakening saves <shot>_t<seconds>.jpg for every --t (one planet load).
## --plan captures several states, views and hours in one planet load: <shot>_<state>_<view>_<hour>.jpg.
## Plan entries with the state "awakening@T" jump the timeline to T seconds.
## Without --shot it runs interactively (the awakening starts after 2 s with --state=awakening).
## --site-measure prints the GPU time of each plan entry instead of saving it.
## Quits by itself: a watchdog kills the run after --site-timeout seconds (default 900).

const VIEWS := {
	# camera position and look target in the site frame (Y up, +Z toward the oasis, head at -Z)
	"close": [Vector3(21.0, 13.0, 28.0), Vector3(-6.0, 9.0, -8.0)],
	"wide": [Vector3(-17.0, 15.0, 33.0), Vector3(2.5, 4.5, -11.0)],
	"front": [Vector3(13.0, 8.5, 25.0), Vector3(-1.0, 6.0, -14.0)],
	"ground": [Vector3(6.0, 1.8, 14.0), Vector3(-2.0, 7.0, -24.0)],
	"head": [Vector3(-12.0, 16.0, -2.0), Vector3(1.0, 9.0, -22.0)],
	# straight at the sleeping face, from where it gazes
	"face": [Vector3(3.5, 17.0, -6.0), Vector3(0.0, 8.5, -20.0)],
	"mid": [Vector3(45.0, 38.0, 66.0), Vector3(0.0, 6.0, -10.0)],
	"far": [Vector3(95.0, 85.0, 165.0), Vector3(0.0, 20.0, -10.0)],
}
## The game camera's own presets (main.gd VIEWS): altitude, tilt.
const GAME_VIEWS := {"site": [30.0, -14.0], "site-far": [95.0, -14.0]}

var main: Node3D
var data: PlanetData
var site: SacredSite
var cam: Camera3D


func _ready() -> void:
	if Shot.active():
		Shot.hold()  # never released: this script captures its own frames and quits
		get_tree().create_timer(float(Shot.arg("site-timeout", "900")), true, false, true).timeout.connect(func() -> void:
			push_error("site_test: timed out")
			OS.kill(OS.get_process_id()))
	for kv in [["view", "mid"], ["clouds", "1"]]:
		if not Shot.args.has(kv[0]):
			Shot.args[kv[0]] = kv[1]
	main = (load("res://scenes/main.tscn") as PackedScene).instantiate()
	add_child(main)
	_start()


func _start() -> void:
	# Main builds the site with the settlement (and picks its spot); wait for it and for the world's first start.
	while main.get("site") == null or main.get("caster") == null or main.get("camera") == null:
		await get_tree().process_frame
	var tribe: Node = main.get("tribe")
	while tribe != null and tribe.get("crowd") == null:
		await get_tree().process_frame
	for i in 4:
		await get_tree().process_frame
	data = main.data
	site = main.get("site")
	var scatter: Scatter = main.get_node("Scatter")
	# excluded plants go over scatter time (trees hold on 12 s, then wither for 8): let them go
	for i in 8:
		scatter.time += 4.0
		scatter.update(INF)
	if Shot.args.has("site-ground"):
		# The land under the site, site-local Y on a 5 m grid (rows: Z from the head's side to the oasis side).
		print("site_test: plaza height %.2f, head at %s" % [data.height_at(site.center), str(site.get_node("Head").position)])
		for z in range(-50, 41, 5):
			var row := "z %4d:" % z
			for x in range(-40, 41, 5):
				row += " %5.1f" % site._ground_y(Vector3(x, 0.0, z))
			print(row)
		OS.kill(OS.get_process_id())
	main.sky.paused = true
	main.sky.set_local_hour(site.center, float(Shot.arg("hour", "16.5")))
	if Shot.args.has("no-glow"):  # to tell what the renderer's bloom adds from what the shaders do
		main.environment.glow_enabled = false
	if Shot.args.has("green"):
		main._on_site_awakened()
		main.world.fixed_steps_per_frame = 40
		var n := int(Shot.arg("green")) if String(Shot.arg("green")).is_valid_int() else 240
		for i in n:
			await get_tree().process_frame
		main.world.fixed_steps_per_frame = 0
		for i in 8:
			scatter.time += 4.0
			scatter.update(INF)
	_frame(String(Shot.arg("view", "mid")))
	if not Shot.active():
		if Shot.arg("state", "dormant") == "awakening":
			await get_tree().create_timer(2.0).timeout
			site.awaken()
		else:
			site.set_state(StringName(Shot.arg("state", "dormant")))
		return
	await _run()
	OS.kill(OS.get_process_id())


func _frame(view: String) -> void:
	var up := site.global_basis.y
	if cam:
		cam.queue_free()
		cam = null
	if view == "orbit":
		# look at a point beside the site, so the site sits near the limb and its column stands out
		# against space instead of pointing at the camera
		var focus := site.center.rotated(site.global_basis.z.normalized(), deg_to_rad(float(Shot.arg("limb", "48"))))
		main.camera.look_from(focus, float(Shot.arg("orbit-alt", "1100")), deg_to_rad(float(Shot.arg("heading", "0"))))
		main.camera.snap()
		return
	if GAME_VIEWS.has(view):
		var pv: Array = GAME_VIEWS[view]
		main.camera.look_from(site.center, pv[0], deg_to_rad(float(Shot.arg("heading", "25"))), pv[1])
		main.camera.snap()
		return
	if view.begins_with("story"):
		# in front of a standing stone, to read what is carved on it
		var st: Dictionary = site.get("_stones")[int(view.substr(5))]
		var sp: Vector3 = (st.node as Node3D).position
		var inward := -Vector3(sp.x, 0.0, sp.z).normalized()
		main.camera.look_from(site.center, 30.0, 0.0)
		main.camera.snap()
		_add_cam(site.to_global(sp + inward * 6.6 + Vector3(0.0, 3.2, 0.0)), site.to_global(sp + Vector3(0.0, 3.5, 0.0)), up)
		return
	if view == "birds":
		var vill2: Node3D = main.get("village")
		var at: Vector3 = (vill2.get("center") as Vector3).normalized() if vill2 else main.oasis_dir
		main.camera.look_from(at, 60.0, 0.0, -10.0)
		main.camera.snap()
		return
	if view == "awakening":
		# the First Rain's own framing of the moment (first_rain.gd, _awakening)
		var vill: Node3D = main.get("village")
		var c: Vector3 = (vill.get("center") as Vector3).normalized() if vill else main.oasis_dir
		# (kept in step with first_rain.gd, _awakening)
		c = c.rotated(site.center, deg_to_rad(float(Shot.arg("aw-side", "-38"))))
		var toward := (site.center - c).normalized()
		var focus2 := site.center.rotated(site.center.cross(toward).normalized(), float(Shot.arg("aw-near", "10")) / data.radius)
		main.camera.look_from(focus2, float(Shot.arg("aw-alt", "46")), MissionDirector.heading_toward(c, site.center), float(Shot.arg("aw-tilt", "2")))
		main.camera.snap()
		return
	if view == "from-village":
		# from over the plaza toward the hill, the way the village sees it
		var village: Node3D = main.get("village")
		var vc: Vector3 = (village.get("center") as Vector3).normalized() if village else main.oasis_dir
		var ground := data.radius + maxf(data.height_at(vc), 0.0)
		var p0: Vector3 = vc * (ground + 34.0)
		var target0: Vector3 = site.center * (data.radius + maxf(data.height_at(site.center), 0.0) + 8.0)
		main.camera.look_from(vc, 40.0, 0.0)
		main.camera.snap()
		_add_cam(p0 - (target0 - p0).normalized() * 40.0, target0, vc)
		return
	var v: Array = VIEWS.get(view, VIEWS["mid"])
	var pos := site.to_global(v[0])
	var target := site.to_global(v[1])
	# the planet camera keeps the atmosphere, clouds and exposure in step with where we look
	main.camera.look_from(site.center, maxf((pos - target).length(), 20.0), 0.0)
	main.camera.snap()
	_add_cam(pos, target, up)


## A camera a few metres from a bird of the first flock that has any.
func _follow_bird() -> void:
	var fauna: Node = main.get_node("Fauna")
	for fl: Dictionary in fauna.get("_flocks"):
		if fl.birds.is_empty() or float(fl.active) < 0.3 or (Shot.args.has("bird") and int(fl.get("species", -1)) != int(Shot.arg("bird"))):
			continue
		var xf: Transform3D = fl.birds[0].xform
		var up := xf.origin.normalized()
		var fwd := -xf.basis.z.normalized()
		_add_cam(xf.origin - fwd * 6.0 + up * 2.5 + xf.basis.x.normalized() * 4.0, xf.origin, up)
		return


func _add_cam(pos: Vector3, target: Vector3, up: Vector3) -> void:
	cam = Camera3D.new()
	cam.fov = float(Shot.arg("fov", "50"))
	cam.near = 0.25
	cam.far = 12000.0
	main.add_child(cam)
	cam.global_position = pos
	cam.look_at(target, up)
	cam.current = true


func _run() -> void:
	var base := String(Shot.arg("shot")).get_basename()
	if Shot.args.has("plan"):
		for entry in String(Shot.arg("plan")).split(",", false):
			var parts := entry.split("/")
			var view := parts[1] if parts.size() > 1 else "mid"
			var hour := float(parts[2]) if parts.size() > 2 else 16.5
			main.sky.set_local_hour(site.center, hour)
			_frame(view)
			if parts[0].begins_with("awakening@"):
				site.running = false
				site.state = &"dormant"
				site.seek(float(parts[0].get_slice("@", 1)))
			else:
				site.set_state(StringName(parts[0]))
			site._echo_speaking = Shot.args.has("echo-speak")  # the echo comes back over the head while it speaks
			if Shot.args.has("say"):  # a line of dialogue on screen (with --ui=1), to judge its portrait
				Dialogue.say(&"echo", String(Shot.arg("say")))
			if view == "birds":
				for i in int(Shot.arg("bird-wait", "150")):
					await get_tree().process_frame
				_follow_bird()
			await _capture("%s_%s_%s_%04.1f.jpg" % [base, parts[0].replace("@", "_t"), view, hour], 2 if view == "birds" else int(Shot.arg("frames", "10")))
		return
	var st := StringName(Shot.arg("state", "dormant"))
	if st != &"awakening":
		site.set_state(st)
		await _capture(base + ".jpg", int(Shot.arg("frames", "10")))
		return
	site.running = false
	site.awaken()
	var times := []
	for s in String(Shot.arg("t", "5")).split(",", false):
		times.append(float(s))
	times.sort()
	for t in times:
		while site.time < t - 0.001:
			site.advance(minf(0.25, t - site.time))
			await get_tree().process_frame
		await _capture("%s_t%04.1f.jpg" % [base, t], 2)


func _capture(path: String, frames: int) -> void:
	if main.caster and Shot.arg("ui", "0") == "0":
		main.caster.enabled = false
		GameUI.set_hud_visible(false)
	if Shot.args.has("site-measure"):
		await _measure(path.get_file().get_basename())
		return
	for i in frames:
		await get_tree().process_frame
	await RenderingServer.frame_post_draw
	var img: Image = Shot._vp.get_texture().get_image()
	var abs_path := ProjectSettings.globalize_path("res://").path_join("..").path_join(path).simplify_path()
	DirAccess.make_dir_recursive_absolute(abs_path.get_base_dir())
	img.save_jpg(abs_path, 0.92)
	print("site_test: saved ", abs_path)


## --site-measure[=FRAMES]: instead of saving a picture, prints the GPU time of this moment (ms: mean, p95, frames). It
## holds the timeline still, so a plan entry like awakening@7.2 is the awakening's peak, for as long as it takes.
func _measure(label: String) -> void:
	var vp: SubViewport = Shot._vp
	var rid := vp.get_viewport_rid()
	RenderingServer.viewport_set_measure_render_time(rid, true)
	for i in 40:
		await get_tree().process_frame
	var samples: Array[float] = []
	for i in int(Shot.arg("site-measure", "150")) if String(Shot.arg("site-measure")).is_valid_int() else 150:
		await get_tree().process_frame
		samples.append(RenderingServer.viewport_get_measured_render_time_gpu(rid))
	samples.sort()
	var total := 0.0
	for s in samples:
		total += s
	print("site_measure: %s gpu %.2f ms, p95 %.2f ms (%d frames)" % [label, total / samples.size(), samples[int(samples.size() * 0.95)], samples.size()])
