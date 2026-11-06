extends Node
## Dev (`--intro-rec=PREFIX`, with --intro and --shot=ANY): watches the opening in real time. The opening's clock runs
## as in the game, and every --intro-rec-every seconds (default 2) a JPG of the view with its UI is saved as
## PREFIX_<clock>.jpg, with the frame times of that stretch in the log. `--intro-from=T` starts the clock at T (for
## working on one shot). `--intro=continue --intro-rec-after=S` goes on recording S seconds into the game.
## Exits by itself: at the opening's end (or S seconds after it), or after --intro-rec-timeout seconds at the latest.

var opening: Opening
var _next := 0.0
var _every := 2.0
var _frames: PackedFloat32Array = []
var _after := 0.0
var _after_next := 0.0
var _vp: SubViewport


func _ready() -> void:
	process_mode = Node.PROCESS_MODE_ALWAYS
	process_priority = 100000
	Shot.hold()  # never released: this script saves the pictures and quits
	_every = float(Shot.arg("intro-rec-every", "2"))
	_vp = Shot.ui_parent() as SubViewport
	_next = opening.t
	get_tree().create_timer(float(Shot.arg("intro-rec-timeout", "400")), true, false, true).timeout.connect(_quit)
	RenderingServer.viewport_set_measure_render_time(_vp.get_viewport_rid(), true)


func _process(delta: float) -> void:
	_frames.append(delta * 1000.0)
	if is_instance_valid(opening) and opening.active:
		if opening.t >= _next:
			_next = opening.t + _every
			_save("%05.1f" % opening.t, Opening.shot_at(opening.t))
		return
	_after += delta
	var stay := float(Shot.arg("intro-rec-after", "0"))
	if _after >= _after_next and stay > 0.0:
		_after_next = _after + _every
		_save("game_%05.1f" % _after, &"game")
	if _after >= stay + 0.5:
		_quit()


func _save(label: String, shot: StringName) -> void:
	await RenderingServer.frame_post_draw
	var path := String(Shot.arg("intro-rec"))
	if not path.is_absolute_path():
		path = ProjectSettings.globalize_path("res://").path_join("..").path_join(path).simplify_path()
	path = "%s_%s.jpg" % [path, label]
	DirAccess.make_dir_recursive_absolute(path.get_base_dir())
	var img := _vp.get_texture().get_image()
	img.convert(Image.FORMAT_RGB8)
	img.save_jpg(path, 0.9)
	var sorted := _frames.duplicate()
	sorted.sort()
	var p50 := sorted[sorted.size() / 2] if not sorted.is_empty() else 0.0
	var worst := sorted[-1] if not sorted.is_empty() else 0.0
	print("[rec] %s %s: frames %d, p50 %.1f ms, worst %.0f ms, gpu %.1f ms" % [label, shot, sorted.size(), p50, worst,
		RenderingServer.viewport_get_measured_render_time_gpu(_vp.get_viewport_rid())])
	_frames.clear()


func _quit() -> void:
	OS.kill(OS.get_process_id())
