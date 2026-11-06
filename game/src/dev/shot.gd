extends Node
## Offscreen screenshots (autoload `Shot`). The dev VM's window is tiled to an arbitrary size by
## Hyprland, so screenshots render into a fixed-size SubViewport that shares the main 3D world.
## User args go after `--`:
##   --shot=PATH          save a PNG of the 3D view, then quit (relative paths: repo root)
##   --shot-size=WxH      default 1920x1080
##   --shot-frames=N      frames to render before saving (default 24)
## Scenes that need time to set up call `Shot.hold()` and `Shot.release()` around it.

var args := {}
var _vp: SubViewport
var _cam: Camera3D
var _frames := 0
var _holds := 0


func _ready() -> void:
	process_mode = Node.PROCESS_MODE_ALWAYS
	for a in OS.get_cmdline_user_args():
		if a.begins_with("--"):
			var kv := a.substr(2).split("=", true, 1)
			args[kv[0]] = kv[1] if kv.size() > 1 else ""
	set_process(active())
	if active():
		_make_viewport()


func active() -> bool:
	return args.has("shot")


## Shooting while the game runs at its real pace on a real GPU (--realtime, --intro-rec): particles, toasts and the sim
## behave as they do for a player. Otherwise, shots are slow frames, and effects are driven by hand.
func slow_frames() -> bool:
	return active() and not args.has("realtime") and not args.has("intro-rec")


func arg(key: String, default: Variant = null) -> Variant:
	return args.get(key, default)


## The camera that renders what the player (or the screenshot) sees, for projecting 3D points to UI.
func view_camera() -> Camera3D:
	return _cam if _cam else get_viewport().get_camera_3d()


## Where UI should live so screenshots include it: the shot viewport while shooting, else the root.
func ui_parent() -> Node:
	return _vp if _vp else get_tree().root


func hold() -> void:
	_holds += 1


func release() -> void:
	_holds = maxi(_holds - 1, 0)


func _process(_delta: float) -> void:
	var src := get_viewport().get_camera_3d()
	if src == null:
		return
	if _cam == null:
		_setup(src)
	_cam.global_transform = src.global_transform
	_cam.fov = src.fov
	_cam.near = src.near
	_cam.far = src.far
	if _holds > 0:
		return
	_frames += 1
	if _frames < int(arg("shot-frames", "24")):
		return
	await RenderingServer.frame_post_draw
	var img := _vp.get_texture().get_image()
	var path := String(arg("shot"))
	if not path.is_absolute_path():
		path = ProjectSettings.globalize_path("res://").path_join("..").path_join(path).simplify_path()
	DirAccess.make_dir_recursive_absolute(path.get_base_dir())
	img.save_png(path)
	print("Saved screenshot to ", path)
	set_process(false)
	# Exit hard: a normal quit of a 5 GB planet scene on lavapipe can loop on texture errors for a long
	# time while holding memory (and the heavy-job lock). The screenshot is already on disk.
	if not args.has("clean-quit"):
		OS.kill(OS.get_process_id())
	get_tree().quit()


func _make_viewport() -> void:
	var size := String(arg("shot-size", "1920x1080")).split("x")
	_vp = SubViewport.new()
	_vp.size = Vector2i(int(size[0]), int(size[1]))
	_vp.world_3d = get_tree().root.world_3d
	_vp.render_target_update_mode = SubViewport.UPDATE_ALWAYS
	_vp.use_taa = ProjectSettings.get_setting("rendering/anti_aliasing/quality/use_taa")
	_vp.use_debanding = ProjectSettings.get_setting("rendering/anti_aliasing/quality/use_debanding")  # as the game window has it
	_vp.positional_shadow_atlas_size = 4096
	# Lay UI out at the game's base resolution, like the window's canvas_items stretch does.
	_vp.size_2d_override = Vector2i(roundi(1080.0 * _vp.size.x / _vp.size.y), 1080)
	_vp.size_2d_override_stretch = true
	add_child(_vp)


func _setup(src: Camera3D) -> void:
	_cam = Camera3D.new()
	_cam.attributes = src.attributes
	_cam.compositor = src.compositor
	_vp.add_child(_cam)
	_cam.current = true
	# The window's own render is wasted work on a software GPU.
	get_viewport().disable_3d = true
