extends Node
## Sacred site harness. Starts the real planet through main.tscn, builds a SacredSite on a gentle
## hilltop 90-160 m from the first oasis and frames it.
##
## Run from game/ (pass --fixed-fps 4 before `--` for anything animated, so each frame is 0.25 s):
##   godot --rendering-driver vulkan --fixed-fps 4 res://scenes/dev/site_test.tscn -- \
##       --shot=the working notes --shot-size=1280x720 \
##       [--state=dormant|awakening|awake] [--t=2.5,5,7] [--hour=H] [--view=close|mid|far|orbit|ground|head]
##       [--frames=N] [--clouds=0] [--orbit-alt=M] [--plan=STATE/VIEW/HOUR,...]
## dormant / awake save <shot>; awakening saves <shot>_t<seconds>.jpg for every --t (one planet load).
## --plan captures several states, views and hours in one planet load: <shot>_<state>_<view>_<hour>.jpg.
## Without --shot it runs interactively (the awakening starts after 2 s with --state=awakening).

const VIEWS := {
	# camera position and look target in the site frame (Y up, +Z toward the oasis, head at -Z)
	"close": [Vector3(21.0, 13.0, 28.0), Vector3(-6.0, 9.0, -8.0)],
	"wide": [Vector3(-17.0, 15.0, 33.0), Vector3(2.5, 4.5, -11.0)],
	"front": [Vector3(13.0, 8.5, 25.0), Vector3(-1.0, 6.0, -14.0)],
	"ground": [Vector3(6.0, 1.8, 14.0), Vector3(-2.0, 7.0, -24.0)],
	"head": [Vector3(-12.0, 16.0, -2.0), Vector3(1.0, 9.0, -22.0)],
	"mid": [Vector3(45.0, 38.0, 66.0), Vector3(0.0, 6.0, -10.0)],
	"far": [Vector3(95.0, 85.0, 165.0), Vector3(0.0, 20.0, -10.0)],
}

var main: Node3D
var data: PlanetData
var site: SacredSite
var cam: Camera3D


func _ready() -> void:
	if Shot.active():
		Shot.hold()  # never released: this script captures its own frames and quits
	for kv in [["view", "mid"], ["clouds", "1"]]:
		if not Shot.args.has(kv[0]):
			Shot.args[kv[0]] = kv[1]
	main = (load("res://scenes/main.tscn") as PackedScene).instantiate()
	add_child(main)
	main.data.generated.connect(_on_generated, CONNECT_DEFERRED)


func _on_generated() -> void:
	data = main.data
	var scatter: Scatter = main.get_node("Scatter")
	var spot := pick_spot(data)
	site = SacredSite.new()
	site.name = "SacredSite"
	main.add_child(site)
	var t0 := Time.get_ticks_msec()
	site.build(data, spot, scatter)
	# excluded plants go over scatter time (trees hold on 12 s, then wither for 8): let them go
	for i in 8:
		scatter.time += 4.0
		scatter.update(INF)
	print("site_test: built in %d ms at height %.1f m" % [Time.get_ticks_msec() - t0, data.height_at(spot)])
	main.sky.paused = true
	main.sky.set_local_hour(spot, float(Shot.arg("hour", "16.5")))
	_frame(String(Shot.arg("view", "mid")))
	if not Shot.active():
		site.shake.connect(main.camera.shake)
		if Shot.arg("state", "dormant") == "awakening":
			await get_tree().create_timer(2.0).timeout
			site.awaken()
		else:
			site.set_state(StringName(Shot.arg("state", "dormant")))
		return
	await _run()
	get_tree().quit()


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
	var v: Array = VIEWS.get(view, VIEWS["mid"])
	var pos := site.to_global(v[0])
	var target := site.to_global(v[1])
	# the planet camera keeps the atmosphere, clouds and exposure in step with where we look
	main.camera.look_from(site.center, maxf((pos - target).length(), 20.0), 0.0)
	main.camera.snap()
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
			site.set_state(StringName(parts[0]))
			var view := parts[1] if parts.size() > 1 else "mid"
			var hour := float(parts[2]) if parts.size() > 2 else 16.5
			main.sky.set_local_hour(site.center, hour)
			_frame(view)
			await _capture("%s_%s_%s_%04.1f.jpg" % [base, parts[0], view, hour], int(Shot.arg("frames", "10")))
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
	for i in frames:
		await get_tree().process_frame
	await RenderingServer.frame_post_draw
	var img: Image = Shot._vp.get_texture().get_image()
	var abs_path := ProjectSettings.globalize_path("res://").path_join("..").path_join(path).simplify_path()
	DirAccess.make_dir_recursive_absolute(abs_path.get_base_dir())
	img.save_jpg(abs_path, 0.92)
	print("site_test: saved ", abs_path)
