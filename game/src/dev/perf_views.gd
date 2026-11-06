extends Node
## Dev (`--perf-views=SPEC`, Milestone 7 light): several screenshots from one run of main.tscn, so the
## planet loads once instead of once per picture (a load takes minutes on lavapipe).
##   SPEC         comma-separated shots: `view@hour[:quality][:frames][:tag+tag]`, for example
##                `village@6.4:2,village@22.5:2,village-far@17.6:3:20,low@11:2:40:rain+winter`
##                (quality -1 or left out = unchanged). M8: tags are rain (a storm over the view), winter, spring
##                and autumn (the season; summer is the default), wide (heading +180).
##   --views-out=DIR     where the pictures go (relative paths: the repo root), as <prefix>_<view>_<hour>_q<q>.png
##   --views-prefix=P    file name prefix (default "view")
##   --views-clean       M8: hide the HUD and save 95% JPGs instead of PNGs (the before and after pairs)
## Needs --shot=ANY (it only makes the offscreen viewport; this script saves the pictures and quits) and
## --timescale=0 (the hour holds still while the frames render). It kills itself after --views-timeout
## seconds (default 1800) whatever happens.

const VIEWS := {
	"orbit": [1900.0, 0.0],
	"high": [520.0, 0.0],
	"mid": [170.0, 0.0],
	"low": [55.0, 6.0],
	"ground": [14.0, 10.0],
	"close": [5.0, 12.0],
	"eye": [2.6, 14.0],
	"ash-eye": [2.6, 10.0],
	"ash-close": [7.0, -25.0],
	"ash-low": [30.0, -8.0],
	"shore": [9.0, -12.0],
	"shore-low": [28.0, -16.0],
	"cliff": [24.0, 4.0],
	"village": [42.0, -22.0],
	"plaza": [16.0, -42.0],
	"site": [30.0, -14.0],
	"village-far": [95.0, -14.0],
}

var main: Node
var _rain: Array = []
var _no_aura := false


func _process(_d: float) -> void:
	# (Weather rewrites the natural storms every frame.)
	if main.get("atmosphere"):
		main.get("atmosphere").natural_storms = _rain
	var hero: Node3D = main.get("heroine")
	if hero and hero.get("_aura"):
		(hero.get("_aura") as Decal).visible = not _no_aura


func _ready() -> void:
	process_priority = 100000
	Shot.hold()
	# Watchdog: a harness that hangs holds the heavy-job lock for everyone (--views-timeout, seconds).
	get_tree().create_timer(float(Shot.arg("views-timeout", "1800")), true, false, true).timeout.connect(func() -> void:
		push_error("perf-views: timed out")
		OS.kill(OS.get_process_id()))
	_run()


func _run() -> void:
	while main.get("caster") == null or main.get("camera") == null:
		await get_tree().process_frame
	var tribe: Node = main.get("tribe")
	while tribe != null and tribe.get("crowd") == null:
		await get_tree().process_frame
	await _frames(4)
	var clean := Shot.args.has("views-clean")
	var vp := Shot.ui_parent() as SubViewport
	var out := String(Shot.arg("views-out", "build/views"))
	if not out.is_absolute_path():
		out = ProjectSettings.globalize_path("res://").path_join("..").path_join(out).simplify_path()
	DirAccess.make_dir_recursive_absolute(out)
	var prefix := String(Shot.arg("views-prefix", "view"))
	var camera: PlanetCamera = main.get("camera")
	var sky: TimeOfDay = main.get("sky")
	var atmo: AtmosphereEffect = main.get("atmosphere")
	var base_season: float = sky.season
	if clean and main.get("village"):
		var ids := {}
		for rec: Dictionary in main.get("village").get("buildings"):
			ids[rec.id] = int(ids.get(rec.id, 0)) + 1
		print("perf-views: buildings ", ids)
	for spec in String(Shot.arg("perf-views", "village@8.5")).split(",", false):
		var parts := spec.split(":")
		var vh := parts[0].split("@")
		var view := vh[0]
		var hour := float(vh[1]) if vh.size() > 1 else 8.5
		var q := int(parts[1]) if parts.size() > 1 else -1
		var frames := int(parts[2]) if parts.size() > 2 else int(Shot.arg("shot-frames", "18"))
		var tags: PackedStringArray = parts[3].split("+") if parts.size() > 3 else PackedStringArray()
		if q >= 0:
			GameSettings.set_quality(q)
			GameSettings.apply()
		var preset: Array = VIEWS.get(view, [42.0, -22.0])
		var focus: Vector3 = main.get("oasis_dir")
		var village: Node3D = main.get("village")
		if view.begins_with("b-") and village:
			# M8: a close-up of a village building or prop by kit id (b-ID, or b-ID-N for its Nth copy), 10 m away.
			var want := view.substr(2)
			var nth := 0
			if want.get_slice("-", want.get_slice_count("-") - 1).is_valid_int():
				nth = int(want.get_slice("-", want.get_slice_count("-") - 1))
				want = want.substr(0, want.rfind("-"))
			for rec: Dictionary in village.get("buildings"):
				if rec.id == want:
					if nth == 0:
						focus = rec.dir
						break
					nth -= 1
			preset = [10.0, -16.0]
		elif view in ["village", "village-far", "plaza"] and village:
			focus = (village.get("center") as Vector3).normalized()
		elif view == "site" and main.get("site"):
			focus = main.get("site_dir")
		elif view == "eye":
			focus = (main.get("heroine") as Node3D).global_position.normalized()
		elif view in ["ash-eye", "ash-close", "ash-low"]:
			focus = _ashiest(focus)
		elif view in ["shore", "shore-low"]:
			focus = _shore(focus)
		elif view.begins_with("beach"):
			focus = _beach(focus, int(view.trim_prefix("beach")) if view != "beach" else 0)
			preset = [11.0, -32.0]
		elif view == "cliff":
			focus = _steepest(focus)
		if "near" in tags:
			preset = [5.5, -24.0]
		var heading := float(Shot.arg("heading", "25")) + (180.0 if "wide" in tags else 0.0)
		camera.look_from(focus, preset[0], deg_to_rad(heading), preset[1])
		camera.snap()
		sky.season = base_season
		for s: String in tags:
			match s:
				"winter":
					sky.season = 0.8
				"spring":
					sky.season = 0.05
				"autumn":
					sky.season = 0.55
		sky.set_local_hour(focus, hour)
		_rain = [{dir = focus, radius = 0.22, intensity = 0.8, flash = 0.0}] if "rain" in tags else []
		_no_aura = "noaura" in tags  # (Liora's ground glow off, to see what makes a light)
		if clean:
			main.get("caster").set("enabled", false)
			for n in get_tree().get_nodes_in_group(&"hud"):
				(n as CanvasItem).visible = false
		var t0 := Time.get_ticks_msec()
		await _frames(frames)
		await RenderingServer.frame_post_draw
		var tag := ("_" + "+".join(tags)) if not tags.is_empty() else ""
		var path := out.path_join("%s_%s_%s_q%d%s.%s" % [prefix, view, String.num(hour, 1), q, tag, "jpg" if clean else "png"])
		var img := vp.get_texture().get_image()
		if clean:
			img.convert(Image.FORMAT_RGB8)
			img.save_jpg(path, 0.95)
		else:
			img.save_png(path)
		print("perf-views: saved %s (%d frames, %.1f s) storms %s" % [path, frames, (Time.get_ticks_msec() - t0) / 1000.0, str(atmo.natural_storms)])
	# Exit hard, like Shot: a clean quit of the planet on lavapipe can hold the heavy-job lock for minutes.
	OS.kill(OS.get_process_id())


func _frames(n: int) -> void:
	for i in n:
		await get_tree().process_frame


## Open ash on gentle ground, away from the village (as in perf_matrix.gd).
func _ashiest(c: Vector3) -> Vector3:
	var data: PlanetData = main.data
	var t := c.cross(Vector3.UP).normalized()
	var b := c.cross(t)
	var best := c
	var best_s := -INF
	for i in 400:
		var a := i * 2.399963
		var r: float = (70.0 + 130.0 * sqrt(float(i) / 400.0)) / data.radius
		var d := (c + (t * cos(a) + b * sin(a)) * r).normalized()
		var h := data.height_at(d)
		var su := data.surface_at(d)
		var flat := absf(data.height_at((d + t * 2.0 / data.radius).normalized()) - h)
		var s := su.r * 2.0 + su.a * 2.0 - su.g * 3.0 - flat
		if s > best_s and h > 3.0:
			best_s = s
			best = d
	return best


## A beach near the village.
func _shore(c: Vector3) -> Vector3:
	var data: PlanetData = main.data
	var t := c.cross(Vector3.UP).normalized()
	var b := c.cross(t)
	var best := c
	var best_s := INF
	for i in 400:
		var a := i * 2.399963
		var r: float = (40.0 + 90.0 * sqrt(float(i) / 400.0)) / data.radius
		var d := (c + (t * cos(a) + b * sin(a)) * r).normalized()
		var s := absf(data.height_at(d) - 0.6) + r
		if s < best_s:
			best_s = s
			best = d
	return best


## M8 world: a flat beach, the Nth best (`beach`, `beach1`, ...), on the waterline: the swash and foam up close.
func _beach(c: Vector3, nth: int) -> Vector3:
	var data: PlanetData = main.data
	var t := c.cross(Vector3.UP).normalized()
	var b := c.cross(t)
	var found: Array = []
	for i in 2600:
		var a := i * 2.399963
		var r: float = (20.0 + 520.0 * sqrt(float(i) / 2600.0)) / data.radius
		var d := (c + (t * cos(a) + b * sin(a)) * r).normalized()
		var h := data.height_at(d)
		if absf(h - 0.35) > 0.35:
			continue
		var g := 0.0
		for o: Vector3 in [t, -t, b, -b]:
			g = maxf(g, absf(data.height_at((d + o * 6.0 / data.radius).normalized()) - h))
		found.append([g, d])
	found.sort_custom(func(x: Array, y: Array) -> bool: return x[0] < y[0])
	var keep: Array[Vector3] = []
	for f: Array in found:
		var far := true
		for k in keep:
			far = far and k.angle_to(f[1]) > 40.0 / data.radius
		if far:
			keep.append(f[1])
		if keep.size() > nth:
			return keep[nth]
	return keep[-1] if not keep.is_empty() else c


## The steepest ground within about 150 m.
func _steepest(c: Vector3) -> Vector3:
	var data: PlanetData = main.data
	var t := c.cross(Vector3.UP).normalized()
	var b := c.cross(t)
	var best := c
	var best_s := -1.0
	for i in 500:
		var a := i * 2.399963
		var r: float = 150.0 * sqrt(float(i) / 500.0) / data.radius
		var d := (c + (t * cos(a) + b * sin(a)) * r).normalized()
		var dd := (d + t * 3.0 / data.radius).normalized()
		var ee := (d + b * 3.0 / data.radius).normalized()
		var s := absf(data.height_at(dd) - data.height_at(d)) + absf(data.height_at(ee) - data.height_at(d))
		if s > best_s and data.height_at(d) > 2.0:
			best_s = s
			best = d
	return best

