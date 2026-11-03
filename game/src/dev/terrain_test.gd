extends Node
## Terrain & coasts harness: runs main.tscn once and takes several screenshots from the player's camera
## presets, so a whole before/after set costs one world load instead of one per shot. It also finds
## spots worth judging terrain at (a golden beach, a dead ash shore, a cliff, an ash plain, a riverbank).
##
##   godot --rendering-driver vulkan res://scenes/dev/terrain_test.tscn -- --shot=x --shot-size=1280x720 \
##       --view=mid --tt=coast/low/10,ash/mid/17 --tt-out=the working notes
##
## --tt=SPOT/VIEW/HOUR[/HEADING[/TIER]],...  shots. SPOT: oasis, village, coast, deadcoast (lake or sea shores),
##                                     shore, deadshore, rockshore (open sea), cliff, ash, river, or a
##                                     direction "x:y:z". VIEW: a main.gd preset (low, mid, high, orbit,
##                                     village, village-far, ...). HEADING in degrees (default: the spot's own,
##                                     which faces the sea for coasts, or main's 25). TIER (M7 ground):
##                                     q0..q3 = the ground shaders' quality tier, m6 = the M6 terrain shader
##                                     (res://shaders/terrain/_m6_ref.gdshader, a local copy) for before/after
##                                     (restore it first with `git show 2230202:game/shaders/terrain/_m6_ref.gdshader`:
##                                     the game doesn't keep it, so builds don't carry it);
##                                     a "+rain" suffix (q2+rain) rains on the view for the shaders only.
## --tt-out=DIR       where the JPGs go (relative to the repo root)
## --tt-frames=N      frames per shot (default 14); --tt-warm=N extra frames before the first (default 10)
## --tt-no-veg        hide the vegetation (fast terrain iteration)
## --tt-spots         print the spots found and quit
## --tt-bench         measure the render time of each view instead of saving it (use with --tt-no-veg);
##                    --tt-bench=save measures and saves (M7 ground)
## SPOT demo-ID (M7 ground): where main's --demo casts spell ID (e.g. demo-spring with --demo=rain,spring)
## Pass main's own flags too (--view=mid so main skips the title, --no-settlement, --clouds=0, --season=X).

const MAIN := "res://scenes/main.tscn"

var main: Node
var _spots := {}
var _spot_heading := {}


func _ready() -> void:
	Shot.hold()  # we take the screenshots ourselves; Shot only provides the offscreen viewport
	main = load(MAIN).instantiate()
	add_child(main)
	_run.call_deferred()


func _run() -> void:
	# Main holds Shot while the world generates and the settlement builds; wait until only our hold remains.
	while main.get("terrain") == null or Shot._holds > 1:
		await get_tree().process_frame
	_find_spots()
	if Shot.args.has("tt-spots"):
		_quit()
		return
	if Shot.args.has("tt-no-veg"):
		var sc: Node3D = main.get("_scatter")
		if sc:
			sc.visible = false
	var out := String(Shot.arg("tt-out", "the working notes"))
	if not out.is_absolute_path():
		out = ProjectSettings.globalize_path("res://").path_join("..").path_join(out).simplify_path()
	DirAccess.make_dir_recursive_absolute(out)
	var frames := int(Shot.arg("tt-frames", "14"))
	# Let the scatter and the village finish building before the first shot.
	var sc2: Node = main.get("_scatter")
	var warm := 0
	while warm < 900 and sc2 and sc2.has_method("is_idle") and not sc2.call("is_idle"):
		warm += 1
		await get_tree().process_frame
	for i in int(Shot.arg("tt-warm", "10")):
		await get_tree().process_frame
	for spec in String(Shot.arg("tt", "oasis/mid/10")).split(",", false):
		var parts := spec.split("/")
		var spot := parts[0]
		var view := parts[1] if parts.size() > 1 else "mid"
		var hour := float(parts[2]) if parts.size() > 2 else 10.0
		var t0 := Time.get_ticks_msec()
		_aim(spot, view, hour, parts[3] if parts.size() > 3 else "")
		var tier := parts[4] if parts.size() > 4 else ""
		_set_tier(tier)  # M7 ground
		for i in frames:
			await get_tree().process_frame
		if Shot.args.has("tt-bench"):
			await _bench(spec)
			if Shot.arg("tt-bench") != "save":
				continue
		await RenderingServer.frame_post_draw
		var img: Image = Shot._vp.get_texture().get_image()
		var name := "%s_%s_%s%s.jpg" % [spot.replace(":", "_"), view, str(hour).replace(".", "h"), ("_" + tier) if tier != "" else ""]
		img.save_jpg(out.path_join(name), 0.9)
		print("[terrain_test] %s (%.0f s)" % [out.path_join(name), (Time.get_ticks_msec() - t0) / 1000.0])
	_quit()


## Render time of the shot viewport (GPU time; on lavapipe that is the software rasterizer's time).
func _bench(spec: String) -> void:
	var rid: RID = Shot._vp.get_viewport_rid()
	RenderingServer.viewport_set_measure_render_time(rid, true)
	for i in 3:
		await RenderingServer.frame_post_draw
	var total := 0.0
	var n := 6
	for i in n:
		await RenderingServer.frame_post_draw
		total += RenderingServer.viewport_get_measured_render_time_gpu(rid)
	print("[terrain_test] bench %s: %.1f ms per frame (GPU)" % [spec, total / n])


func _aim(spot: String, view: String, hour: float, heading_arg: String) -> void:
	var views: Dictionary = main.VIEWS
	var preset: Array = views.get(view, [170.0, 0.0])
	var focus: Vector3 = _spot_dir(spot)
	var heading := deg_to_rad(25.0)
	if _spot_heading.has(spot):
		heading = _spot_heading[spot]
	if heading_arg != "":
		heading = deg_to_rad(float(heading_arg))
	var village_view: bool = view in ["village", "village-far", "plaza", "site"]
	# Like main: look at the oasis from a little to the side.
	var off := Vector3.ZERO
	if spot == "oasis" and preset[0] < 300.0 and not village_view:
		off = focus.cross(Vector3.UP).normalized() * 0.05
	var cam: PlanetCamera = main.get("camera")
	cam.look_from((focus + off).normalized(), preset[0], heading, preset[1])
	cam.snap()
	var sky: TimeOfDay = main.get("sky")
	sky.set_local_hour(focus, hour)


func _spot_dir(spot: String) -> Vector3:
	if spot.contains(":"):
		var c := spot.split(":")
		return Vector3(float(c[0]), float(c[1]), float(c[2])).normalized()
	if spot.begins_with("demo-") and main.has_method("_demo_spot"):
		return (main.call("_demo_spot", StringName(spot.substr(5))) as Vector3).normalized()
	if spot == "village":
		var v: Node3D = main.get("village")
		if v:
			return (v.get("center") as Vector3).normalized()
	if _spots.has(spot):
		return _spots[spot]
	return main.get("oasis_dir")


## Searches the planet for typical places, preferring ones near the oasis (where the player is).
func _find_spots() -> void:
	var data: PlanetData = main.get("data")
	var oasis: Vector3 = main.get("oasis_dir")
	var r := data.radius
	var best := {}
	var n := 24000
	var golden := PI * (3.0 - sqrt(5.0))
	for i in n:
		var y := 1.0 - (float(i) + 0.5) / n * 2.0
		var rad := sqrt(1.0 - y * y)
		var d := Vector3(cos(golden * i) * rad, y, sin(golden * i) * rad)
		var dist := d.angle_to(oasis) * r
		if dist > 520.0:
			continue
		var h := data.height_at(d)
		if h < -0.5 or h > 40.0:
			continue
		var t := d.cross(Vector3.UP if absf(d.y) < 0.95 else Vector3.RIGHT).normalized()
		var b := d.cross(t)
		var e := 3.0 / r
		var hx := data.height_at((d + t * e).normalized()) - data.height_at((d - t * e).normalized())
		var hy := data.height_at((d + b * e).normalized()) - data.height_at((d - b * e).normalized())
		var grad := Vector2(hx, hy) / 6.0  # rise per meter
		var slope := grad.length()
		var s := data.surface_at(d)
		var ash := s.r
		var life := s.g
		var moist := s.b
		var near := 1.0 - dist / 600.0
		# Where the sea is: the lowest of 8 points 18 m away.
		var sea_dir := Vector3.ZERO
		var sea_h := 1e9
		for k in 8:
			var a := TAU * k / 8.0
			var q := (d + (t * cos(a) + b * sin(a)) * (18.0 / r)).normalized()
			var qh := data.height_at(q)
			if qh < sea_h:
				sea_h = qh
				sea_dir = t * cos(a) + b * sin(a)
		# Open sea: deep water 40 m away in that direction (not a lake or an inlet).
		var far_sea := data.height_at((d + sea_dir * (40.0 / r)).normalized())
		var inland := data.height_at((d - sea_dir * (25.0 / r)).normalized())
		var scores := {}
		if h > 0.2 and h < 1.5 and sea_h < -1.0 and far_sea < -4.0 and inland > h + 1.0 and dist > 50.0:
			scores["shore"] = near + (1.0 - ash) * 0.8 + life * 0.5 - absf(slope - 0.3) * 0.5
			scores["deadshore"] = near + ash * 0.6 - life * 0.5 - absf(slope - 0.3) * 0.5
		if h > 0.3 and h < 3.0 and slope > 0.7 and far_sea < -4.0 and dist > 50.0:
			scores["rockshore"] = near + minf(slope, 1.5) * 0.3
		if h > 0.1 and h < 1.2 and sea_h < -1.5 and slope < 0.18:
			scores["coast"] = near + (1.0 - ash) * 0.6 + life * 0.3
			scores["deadcoast"] = near + ash * 1.0 - life * 0.5
		if slope > 0.6 and h > 6.0:
			scores["cliff"] = near + minf(slope, 1.5) * 0.4
		if ash > 0.7 and life < 0.05 and slope < 0.15 and h > 4.0 and h < 25.0:
			scores["ash"] = near + ash * 0.3 + (0.15 - slope)
		if moist > 0.8 and h > 1.0 and h < 20.0 and slope < 0.3:
			scores["river"] = near + moist * 0.4 + life * 0.3
		for key in scores:
			if not best.has(key) or scores[key] > best[key][0]:
				best[key] = [scores[key], d, sea_dir]
	for key in best:
		var d: Vector3 = best[key][1]
		_spots[key] = d
		var north := (Vector3.UP - d * d.y).normalized()
		var look: Vector3 = best[key][2]
		if key in ["coast", "deadcoast"] and look != Vector3.ZERO:
			# Stand on the land and look out over the beach to the sea.
			_spot_heading[key] = north.signed_angle_to(look, d)
		if key in ["shore", "deadshore", "rockshore"] and look != Vector3.ZERO:
			# Look out to sea at an angle, so the coastline runs across the view.
			_spot_heading[key] = north.signed_angle_to(look, d) + deg_to_rad(50.0)
		print("[terrain_test] spot %s: %s (score %.2f, %.0f m from the oasis, h %.1f)" % [
			key, str(d), best[key][0], d.angle_to(oasis) * r, data.height_at(d)])


## M7 ground: switches the ground shaders' quality tier (q0..q3) or the terrain to the M6 shader (m6).
var _new_shader: Shader


func _set_tier(tier: String) -> void:
	var t: Node = main.get("terrain")
	if t == null or not t.has_method("set_quality_override"):
		return
	t.set("dev_rain", 0.8 if tier.ends_with("+rain") else -1.0)
	tier = tier.trim_suffix("+rain")
	var mat: ShaderMaterial = t.get("material")
	if _new_shader == null:
		_new_shader = mat.shader
	if tier == "m6" and ResourceLoader.exists("res://shaders/terrain/_m6_ref.gdshader"):
		mat.shader = load("res://shaders/terrain/_m6_ref.gdshader")
	else:
		mat.shader = _new_shader
	t.call("set_quality_override", int(tier.substr(1)) if tier.begins_with("q") else -1)


func _quit() -> void:
	# Exit hard like Shot does: a clean quit of the planet scene on lavapipe can hang on texture errors.
	OS.kill(OS.get_process_id())
