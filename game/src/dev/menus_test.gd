extends Node3D
## Menus test without the planet: the loading, pause, settings, mission complete and title screens over a
## painted stand-in for the world (a GPT-image mockup), so iterating on them doesn't need a 5 GB render.
## User args (after `--`):
##   --loading=T          hold the loading screen at T (0..1); --loading-art=ridge|planet,
##                        --loading-text="Raising the land"
##   --loading-run        play Main's startup: stages with stalled frames (like world generation), then
##                        finish() into the title (watch it in a window); add --loading-log to print the
##                        vine every frame and quit after the fade (runs headless)
##   --pause[=settings|controls|audio|game]   the pause menu (handled by PauseMenu itself)
##   --settings[=display|audio|game|controls] the settings panel as the title shows it
##   --complete           the mission complete screen
##   --title              the title menu (over the planet painting)
##   --bg=world|green|key|planet|dark   the stand-in world behind (default: world)
##   --selftest           Esc order with the real spell bar, pause and settings; prints PASS/FAIL, quits
##                        (headless is fine)
## Screenshots: godot --rendering-driver vulkan res://scenes/dev/menus_test.tscn -- --pause --shot=x.png

const BGS := {
	"world": "art/mockups/hud_b.png",
	"green": "art/inbox/village_v2_concept/village_v2_compound.png",
	"key": "docs/art/key_ground.jpg",
	"planet": "game/assets/ui/menus/loading_planet.jpg",
}

var _layer: CanvasLayer


func _ready() -> void:
	var cam := Camera3D.new()
	add_child(cam)
	cam.make_current()
	_layer = CanvasLayer.new()
	_layer.layer = -10
	Shot.ui_parent().add_child.call_deferred(_layer)
	var bg := String(Shot.arg("bg", "planet" if Shot.args.has("title") else "world"))
	if BGS.has(bg):
		_backdrop(BGS[bg])
	GameSettings.load_settings()
	if Shot.args.has("selftest"):
		_selftest.call_deferred()
		return
	if Shot.args.has("loading-run"):
		_loading_run()
		return
	if not Shot.args.has("loading"):
		LoadingScreen.finish()
	if Shot.args.has("settings"):
		var veil := MenuStyle.blur_backdrop(0.3, 1.6)
		_ui().add_child(veil)
		var s := SettingsPanel.new()
		_ui().add_child(s)
		s.open(StringName(Shot.arg("settings", "")))
		s.modulate.a = 1.0
		s.scale = Vector2.ONE
		s.closed.connect(get_tree().quit)
	if Shot.args.has("complete"):
		await get_tree().process_frame
		var c := MissionCompleteScreen.open("The First Rain",
			["Time: 14 min", "Life restored: 23%", "People: 140"],
			"Liora woke the hill of the fallen god.")
		c.continue_pressed.connect(func() -> void: print("menus_test: continue"))
	if Shot.args.has("title"):
		var t := TitleScreen.new()
		add_child(t)
	if not Shot.active() and not Shot.args.has("pause") and not Shot.args.has("title"):
		PauseMenu.enabled = true  # Esc to try it


func _ui() -> CanvasLayer:
	var l := CanvasLayer.new()
	l.layer = 20
	Shot.ui_parent().add_child(l)
	return l


func _backdrop(rel: String) -> void:
	var path := ProjectSettings.globalize_path("res://").path_join("..").path_join(rel).simplify_path()
	var img := Image.load_from_file(path)
	if img == null:
		return
	var r := TextureRect.new()
	r.texture = ImageTexture.create_from_image(img)
	r.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	r.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_COVERED
	r.set_anchors_preset(Control.PRESET_FULL_RECT)
	r.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_layer.add_child(r)


## Main's startup, with frames stalled the way world generation stalls them.
func _loading_run() -> void:
	Shot.hold()
	var stages := [[0.05, "Shaping the world", 2200], [0.4, "Raising the land", 1500],
		[0.65, "Waking the village", 1800], [0.9, "Lighting the hearths", 300]]
	for s in stages:
		LoadingScreen.set_progress(s[0], s[1])
		for i in 20:
			await get_tree().process_frame
		OS.delay_msec(s[2])  # a stalled frame
		await get_tree().process_frame
	LoadingScreen.finish()
	var t := TitleScreen.new()
	add_child(t)
	Shot.release()
	if Shot.args.has("loading-log"):
		await LoadingScreen.faded_out
		print("loading-log: faded out at %.2f s" % (Time.get_ticks_msec() / 1000.0))
		get_tree().quit()


func _process(_delta: float) -> void:
	if Shot.args.has("loading-log") and LoadingScreen.is_covering():
		print("loading-log: t=%.3f shown=%.3f target=%.2f stage=%s" % [Time.get_ticks_msec() / 1000.0,
			LoadingScreen.get("_shown"), LoadingScreen.get("_target"), LoadingScreen.get("_stage_text")])


## The Esc contract (the plan of milestone 5): a chosen spell is put away first, then Esc pauses, Esc in
## Settings steps back to the pause menu, and Esc resumes.
func _selftest() -> void:
	if Engine.has_meta(&"menus_selftest"):
		_selftest_after_reload()
		return
	LoadingScreen.finish()
	var layer := CanvasLayer.new()
	layer.name = "SpellBarLayer"
	layer.layer = 8
	get_tree().root.add_child(layer)  # where Caster puts the bar: on the root, after the autoloads
	var bar := SpellBar.new()
	layer.add_child(bar)
	await get_tree().process_frame
	PauseMenu.enabled = true
	var fails: Array[String] = []
	var check := func(ok: bool, what: String) -> void:
		print("selftest: %s %s" % ["ok  " if ok else "FAIL", what])
		if not ok:
			fails.append(what)
	bar.set_selected(&"rain")
	await _esc()
	check.call(bar.selected() == &"" and not PauseMenu.is_open(), "Esc with a spell chosen puts it away and does not pause")
	await _esc()
	check.call(PauseMenu.is_open() and get_tree().paused, "the next Esc pauses and opens the menu")
	PauseMenu.call("_on_chosen", &"settings")
	await get_tree().process_frame
	var settings: SettingsPanel = PauseMenu.get("_settings")
	check.call(settings.is_open(), "Settings opens from the pause menu")
	await _esc()
	check.call(not settings.is_open() and PauseMenu.is_open(), "Esc in Settings steps back to the pause menu")
	await _esc()
	check.call(not PauseMenu.is_open() and not get_tree().paused, "Esc resumes")
	PauseMenu.enabled = false
	await _esc()
	check.call(not PauseMenu.is_open(), "no pause menu while disabled (the title)")
	bar.set_selected(&"seed")
	PauseMenu.enabled = true
	await _esc()
	await _esc()
	check.call(PauseMenu.is_open() and bar.selected() == &"", "spell first, then pause, again")
	# Quit to title: the loading screen comes over, the scene reloads (checked on the other side).
	Engine.set_meta(&"menus_selftest", fails.size())
	PauseMenu.quit_to_title()


func _selftest_after_reload() -> void:
	var fails: int = Engine.get_meta(&"menus_selftest")
	var check := func(ok: bool, what: String) -> void:
		print("selftest: %s %s" % ["ok  " if ok else "FAIL", what])
		if not ok:
			fails += 1
	check.call(LoadingScreen.is_covering(), "quit to title: the loading screen covers the reload")
	check.call(not get_tree().paused and not PauseMenu.enabled and not PauseMenu.is_open(), "quit to title: unpaused, menu off")
	await get_tree().process_frame
	check.call(get_tree().root.get_node_or_null("SpellBarLayer") == null, "quit to title: Main's leftovers on the root are gone")
	LoadingScreen.finish()
	await LoadingScreen.faded_out
	check.call(not LoadingScreen.is_covering(), "the loading screen fades out again")
	print("selftest: %s" % ("PASS" if fails == 0 else "FAIL (%d)" % fails))
	get_tree().quit(0 if fails == 0 else 1)


func _esc() -> void:
	for pressed in [true, false]:
		var k := InputEventKey.new()
		k.keycode = KEY_ESCAPE
		k.physical_keycode = KEY_ESCAPE
		k.pressed = pressed
		Input.parse_input_event(k)
		await get_tree().process_frame
	await get_tree().process_frame
