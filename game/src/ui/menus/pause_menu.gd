extends CanvasLayer
## PauseMenu (autoload): Esc during play opens it (art/mockups/menu5_pause.png). The world pauses, dims and
## blurs behind a tall painted panel: Resume, Settings, Controls, Quit to Title, Quit. Esc again resumes
## (or steps back out of Settings). The spell bar and Caster see Esc first and use it to put a chosen
## spell away; only an Esc nobody used reaches this menu, so the first Esc clears a spell, the next pauses.
##
## API: enabled (Main sets it true after the descent), open(), close(), is_open(), quit_to_title().
## Dev flags for shots: --pause[=settings|controls|audio|game] opens it once the world has loaded;
## --complete-screen shows the mission complete screen then (with sample lines). Give main.tscn shots
## --shot-frames=40 or more so the menu is up before the picture is taken.

## Main sets this false on the title screen (the title has its own menu).
var enabled := false

const M := preload("res://src/ui/menus/menu_style.gd")
const PANEL := Vector2(573, 860)  # panel_tall.png (1024x1536) at 0.56
const MUFFLE_BUSES: Array[StringName] = [&"Music", &"Ambience", &"SFX", &"Voices"]

var _layer: CanvasLayer
var _root: Control
var _backdrop: ColorRect
var _panel: Control
var _menu: MenuList
var _hint: Label
var _settings: SettingsPanel
var _black: ColorRect
var _open := false
var _leaving := false
var _muffles := {}
var _sub_from := &"settings"


func _ready() -> void:
	layer = 60
	process_mode = Node.PROCESS_MODE_ALWAYS
	_layer = M.host(self)
	_build()
	if Shot.args.has("pause"):
		enabled = true
		_open_for_shot.call_deferred(StringName(Shot.arg("pause", "")))
	if Shot.args.has("complete-screen"):
		_complete_for_shot.call_deferred()
	if Shot.args.has("quit-test"):
		_quit_test.call_deferred()


func is_open() -> bool:
	return _open


func open() -> void:
	if _open or _leaving:
		return
	_open = true
	get_tree().paused = true
	Input.mouse_mode = Input.MOUSE_MODE_VISIBLE
	_root.visible = true
	_panel.visible = true
	_panel.modulate.a = 0.0
	_panel.scale = Vector2.ONE * 0.96
	_hint.modulate.a = 0.0
	_settings.visible = false
	var mat := _backdrop.material as ShaderMaterial
	mat.set_shader_parameter("amount", 0.0)
	var t := create_tween().set_parallel(true).set_trans(Tween.TRANS_SINE).set_ease(Tween.EASE_OUT)
	t.tween_method(func(v: float) -> void: mat.set_shader_parameter("amount", v), 0.0, 1.0, 0.35)
	t.tween_property(_panel, "modulate:a", 1.0, 0.3).set_delay(0.05)
	t.tween_property(_panel, "scale", Vector2.ONE, 0.4).set_delay(0.05).set_trans(Tween.TRANS_BACK)
	t.tween_property(_hint, "modulate:a", 1.0, 0.6).set_delay(0.3)
	_menu.unlock()
	_menu.focus(&"resume")
	_muffle(true)
	M.sound(&"menu_open", -2.0)


func close() -> void:
	if not _open or _leaving:
		return
	_open = false
	if _settings.is_open():
		_settings.visible = false
	var mat := _backdrop.material as ShaderMaterial
	var t := create_tween().set_parallel(true).set_trans(Tween.TRANS_SINE)
	t.tween_method(func(v: float) -> void: mat.set_shader_parameter("amount", v), 1.0, 0.0, 0.25)
	t.tween_property(_panel, "modulate:a", 0.0, 0.18)
	t.tween_property(_hint, "modulate:a", 0.0, 0.18)
	t.chain().tween_callback(func() -> void:
		if not _open:
			_root.visible = false)
	get_tree().paused = false
	_muffle(false)
	M.sound(&"menu_close", -3.0)


## Leaves play for the title: the loading screen comes over the world, then the main scene reloads.
func quit_to_title() -> void:
	if _leaving:
		return
	_leaving = true
	if GameUI.has_method("hide_say"):
		GameUI.hide_say()
	if GameUI.has_method("clear_objectives"):
		GameUI.clear_objectives()
	await LoadingScreen.cover("Returning to the title")
	_open = false
	enabled = false
	_root.visible = false
	get_tree().paused = false
	_muffle(false)
	# What Main put on the root (the spell bar's layer, the title's layers) goes with the scene.
	var tree := get_tree()
	for c in tree.root.get_children():
		if c == tree.current_scene or ProjectSettings.has_setting("autoload/" + String(c.name)):
			continue
		if c.name == &"SfxPool" or c is AudioStreamPlayer:
			continue  # sounds may still be finishing
		if c.is_in_group(&"persistent_ui"):
			continue  # autoload UI (GameUI's layers) lives on the root on purpose
		c.queue_free()
	_leaving = false
	tree.reload_current_scene()


func quit_game() -> void:
	_leaving = true
	_black.visible = true
	_black.modulate.a = 0.0
	var t := create_tween()
	t.tween_property(_black, "modulate:a", 1.0, 0.45).set_trans(Tween.TRANS_SINE)
	t.tween_callback(get_tree().quit)


func _unhandled_input(event: InputEvent) -> void:
	if not event.is_action_pressed(&"ui_cancel") or event.is_echo():
		return
	if _open:
		# The settings panel steps back by itself (it sees Esc first, being deeper in the tree).
		if not _settings.is_open():
			close()
			get_viewport().set_input_as_handled()
	elif enabled and not _leaving:
		open()
		get_viewport().set_input_as_handled()


# --- Building --------------------------------------------------------------------------------------

func _build() -> void:
	_root = M.full_rect()
	_root.visible = false
	_layer.add_child(_root)
	_backdrop = M.blur_backdrop(0.42, 2.4)
	_root.add_child(_backdrop)

	_panel = Control.new()
	_panel.mouse_filter = Control.MOUSE_FILTER_IGNORE
	M.center(_panel, PANEL, Vector2(0, -6))
	_panel.pivot_offset = PANEL * 0.5
	_root.add_child(_panel)
	var art := M.image(M.MENUS + "panel_tall.png", PANEL)
	art.stretch_mode = TextureRect.STRETCH_SCALE
	_panel.add_child(art)
	# The glass inside the frame runs from about x 106 to 467 and y 109 to 792 (at this size).
	var heading := M.label("Paused", M.caps_spaced(), 34, M.GOLD)
	heading.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	heading.position = Vector2(0, 160)
	heading.size = Vector2(PANEL.x, 46)
	_panel.add_child(heading)
	var rule := M.image(M.TITLE + "divider.png", Vector2(300, 34), Vector2(PANEL.x * 0.5 - 150.0, 208))
	rule.stretch_mode = TextureRect.STRETCH_SCALE
	rule.modulate.a = 0.8
	_panel.add_child(rule)

	_menu = MenuList.new()
	_menu.layout = MenuList.Layout.CENTER
	_menu.vine = false
	_menu.dividers = true
	_menu.font_size = 34
	_menu.spacing = 88.0
	_menu.entry_height = 60.0
	_menu.entry_width = 330.0
	_menu.setup([
		[&"resume", "Resume"], [&"settings", "Settings"], [&"controls", "Controls"],
		[&"title", "Quit to Title"], [&"quit", "Quit"],
	])
	_menu.position = Vector2((PANEL.x - _menu.entry_width) * 0.5, 272)
	_menu.chosen.connect(_on_chosen)
	_panel.add_child(_menu)

	_hint = M.label("Esc  ·  return to the world", M.SERIF_ITALIC, 27, Color(0.93, 0.9, 0.84, 0.78))
	_hint.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_hint.anchor_left = 0.5
	_hint.anchor_right = 0.5
	_hint.anchor_top = 0.5
	_hint.anchor_bottom = 0.5
	_hint.offset_left = -300
	_hint.offset_right = 300
	_hint.offset_top = PANEL.y * 0.5 + 6.0
	_hint.offset_bottom = PANEL.y * 0.5 + 40.0
	_root.add_child(_hint)

	_settings = SettingsPanel.new()
	_settings.closed.connect(_on_settings_closed)
	_root.add_child(_settings)

	_black = ColorRect.new()
	_black.color = Color.BLACK
	_black.set_anchors_preset(Control.PRESET_FULL_RECT)
	_black.mouse_filter = Control.MOUSE_FILTER_STOP
	_black.visible = false
	_layer.add_child(_black)


func _on_chosen(id: StringName) -> void:
	match id:
		&"resume":
			close()
		&"settings", &"controls":
			_show_settings(&"controls" if id == &"controls" else &"display")
		&"title":
			quit_to_title()
		&"quit":
			quit_game()


func _show_settings(tab: StringName) -> void:
	_sub_from = &"controls" if tab == &"controls" else &"settings"
	var t := create_tween().set_parallel(true).set_trans(Tween.TRANS_SINE)
	t.tween_property(_panel, "modulate:a", 0.0, 0.2)
	t.tween_property(_hint, "modulate:a", 0.0, 0.2)
	t.chain().tween_callback(func() -> void: _panel.visible = false)
	_settings.open(tab)


func _on_settings_closed() -> void:
	if not _open:
		return
	_panel.visible = true
	var t := create_tween().set_parallel(true).set_trans(Tween.TRANS_SINE)
	t.tween_property(_panel, "modulate:a", 1.0, 0.25)
	t.tween_property(_hint, "modulate:a", 1.0, 0.4)
	_menu.unlock()
	_menu.focus(_sub_from)


## Sound under the menu goes soft and far away (a low-pass on the game's buses while paused).
func _muffle(on: bool) -> void:
	for bus in MUFFLE_BUSES:
		var i := AudioServer.get_bus_index(bus)
		if i < 0:
			continue
		if on and not _muffles.has(bus):
			var fx := AudioEffectLowPassFilter.new()
			fx.cutoff_hz = 20000.0
			AudioServer.add_bus_effect(i, fx)
			_muffles[bus] = fx
			create_tween().tween_property(fx, "cutoff_hz", 900.0, 0.4).set_trans(Tween.TRANS_SINE)
		elif not on and _muffles.has(bus):
			var fx: AudioEffect = _muffles[bus]
			_muffles.erase(bus)
			for k in AudioServer.get_bus_effect_count(i):
				if AudioServer.get_bus_effect(i, k) == fx:
					AudioServer.remove_bus_effect(i, k)
					break


## Waits until the loading screen has gone and the world has run a few frames.
func _after_loading() -> void:
	if LoadingScreen.is_covering():
		await LoadingScreen.fading
	for i in 6:
		await get_tree().process_frame


## Dev (--quit-test): once the world has loaded, quit to the title once and report memory on both sides.
func _quit_test() -> void:
	await _after_loading()
	var vram := RenderingServer.get_rendering_info(RenderingServer.RENDERING_INFO_VIDEO_MEM_USED) / 1048576.0
	var ram := OS.get_static_memory_usage() / 1048576.0
	if Engine.has_meta(&"quit_test"):
		print("quit-test: after the reload: %.0f MB static, %.0f MB video (before: %s)" % [ram, vram, Engine.get_meta(&"quit_test")])
		return
	Engine.set_meta(&"quit_test", "%.0f MB static, %.0f MB video" % [ram, vram])
	print("quit-test: loaded: %.0f MB static, %.0f MB video; quitting to the title" % [ram, vram])
	Shot.hold()  # the picture is of the reloaded world
	enabled = true
	open()
	await get_tree().process_frame
	await quit_to_title()
	Shot.release()  # the reloaded Main holds the shot again until its world is ready
	_quit_test.call_deferred()


func _complete_for_shot() -> void:
	await _after_loading()
	MissionCompleteScreen.open("The First Rain", ["Time: 14 min", "Life restored: 23%", "People: 140"],
		"Liora woke the hill of the fallen god.")


func _open_for_shot(sub: StringName) -> void:
	await _after_loading()
	enabled = true
	open()
	_panel.modulate.a = 1.0
	_panel.scale = Vector2.ONE
	_hint.modulate.a = 1.0
	(_backdrop.material as ShaderMaterial).set_shader_parameter("amount", 1.0)
	if sub in [&"settings", &"controls", &"display", &"audio", &"game"]:
		_panel.visible = false
		_hint.modulate.a = 0.0
		_settings.open(&"display" if sub == &"settings" else sub)
		_settings.modulate.a = 1.0
		_settings.scale = Vector2.ONE
