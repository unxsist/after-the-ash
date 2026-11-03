extends Node
## Dev (`--perf-views=SPEC`, Milestone 7 light): several screenshots from one run of main.tscn, so the
## planet loads once instead of once per picture (a load takes minutes on lavapipe).
##   SPEC         comma-separated shots: `view@hour[:quality][:frames]`, for example
##                `village@6.4:2,village@22.5:2,village-far@17.6:3:20` (quality -1 or left out = unchanged)
##   --views-out=DIR     where the PNGs go (relative paths: the repo root), as <prefix>_<view>_<hour>_q<q>.png
##   --views-prefix=P    file name prefix (default "view")
## Needs --shot=ANY (it only makes the offscreen viewport; this script saves the pictures and quits) and
## --timescale=0 (the hour holds still while the frames render). It kills itself after --views-timeout
## seconds (default 1800) whatever happens.

const VIEWS := {
	"orbit": [1900.0, 0.0],
	"high": [520.0, 0.0],
	"mid": [170.0, 0.0],
	"low": [55.0, 6.0],
	"ground": [14.0, 10.0],
	"village": [42.0, -22.0],
	"plaza": [16.0, -42.0],
	"site": [30.0, -14.0],
	"village-far": [95.0, -14.0],
}

var main: Node


func _ready() -> void:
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
	var vp := Shot.ui_parent() as SubViewport
	var out := String(Shot.arg("views-out", "build/views"))
	if not out.is_absolute_path():
		out = ProjectSettings.globalize_path("res://").path_join("..").path_join(out).simplify_path()
	DirAccess.make_dir_recursive_absolute(out)
	var prefix := String(Shot.arg("views-prefix", "view"))
	var camera: PlanetCamera = main.get("camera")
	var sky: TimeOfDay = main.get("sky")
	for spec in String(Shot.arg("perf-views", "village@8.5")).split(",", false):
		var parts := spec.split(":")
		var vh := parts[0].split("@")
		var view := vh[0]
		var hour := float(vh[1]) if vh.size() > 1 else 8.5
		var q := int(parts[1]) if parts.size() > 1 else -1
		var frames := int(parts[2]) if parts.size() > 2 else int(Shot.arg("shot-frames", "18"))
		if q >= 0:
			GameSettings.set_quality(q)
			GameSettings.apply()
		var preset: Array = VIEWS.get(view, [42.0, -22.0])
		var focus: Vector3 = main.get("oasis_dir")
		var village: Node3D = main.get("village")
		if view in ["village", "village-far", "plaza"] and village:
			focus = (village.get("center") as Vector3).normalized()
		elif view == "site" and main.get("site"):
			focus = main.get("site_dir")
		camera.look_from(focus, preset[0], deg_to_rad(float(Shot.arg("heading", "25"))), preset[1])
		camera.snap()
		sky.set_local_hour(focus, hour)
		var t0 := Time.get_ticks_msec()
		await _frames(frames)
		await RenderingServer.frame_post_draw
		var path := out.path_join("%s_%s_%s_q%d.png" % [prefix, view, String.num(hour, 1), q])
		vp.get_texture().get_image().save_png(path)
		print("perf-views: saved %s (%d frames, %.1f s)" % [path, frames, (Time.get_ticks_msec() - t0) / 1000.0])
	# Exit hard, like Shot: a clean quit of the planet on lavapipe can hold the heavy-job lock for minutes.
	OS.kill(OS.get_process_id())


func _frames(n: int) -> void:
	for i in n:
		await get_tree().process_frame
