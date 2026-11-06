class_name TitleScreen
extends Node
## The title screen over the live planet (see docs/progress and art/mockups/take_b.png): the painted
## logo and a vine menu on the left, the sun flaring on the planet's limb, embers and ash drifting.
## Every 2D piece is GPT-image art from art/inbox/title_* and menu_* (art/tools/title_assets.py and
## menu_assets.py). The menu is a MenuList, the settings the shared SettingsPanel.
##
## Signals the game when the player begins; Main flies the camera down to the oasis. When the loading
## screen is still covering the world, the title waits for it to fade before the logo and menu rise.

signal begin_requested

const UI := "res://assets/ui/title/"
const FX := "res://assets/ui/fx/"
const CAPS := preload("res://assets/fonts/Cinzel.ttf")
const SERIF := preload("res://assets/fonts/CormorantGaramond.ttf")
const SERIF_ITALIC := preload("res://assets/fonts/CormorantGaramond-Italic.ttf")

const STONE := Color(0.93, 0.9, 0.84)
const GOLD := Color(1.0, 0.84, 0.52)

## Where the sun sits around the planet on screen (degrees, 0 = left, 90 = up); matches Main.
var sun_screen_deg := 38.0
var planet_radius := 400.0
## Seconds after Begin before the controls ribbon shows; < 0: Main shows it (show_hint) after the opening (M8).
var hint_after := 7.0

var _fx: CanvasLayer
var _ui: CanvasLayer
var _flare: TextureRect
var _flare_glow: TextureRect
var _left: Control
var _menu: MenuList
var _settings: SettingsPanel
var _settings_veil: ColorRect
var _fade: ColorRect
var _hint: Control
var _version: Label
var _credits: Label
var _active := true
var _confirm: Control


func _ready() -> void:
	GameSettings.load_settings()
	var parent := Shot.ui_parent()
	_fx = CanvasLayer.new()
	_fx.layer = 5
	parent.add_child.call_deferred(_fx)
	_ui = CanvasLayer.new()
	_ui.layer = 10
	parent.add_child.call_deferred(_ui)
	_build_fx()
	_build_ui()
	_set_cursor()
	_intro()
	# The layers live on the UI root, not under this node: they go when the title does.
	tree_exiting.connect(func() -> void:
		for l in [_fx, _ui]:
			if is_instance_valid(l):
				l.queue_free())


## True when a saved journey is loaded behind the title (SaveGame restores it at startup): the menu then
## offers Continue and New Journey instead of Begin.
static func has_progress() -> bool:
	return SaveGame.has_save() and SaveGame.continuing


## Begins at once (Main, after New Journey reloaded the world).
func begin_now() -> void:
	_on_begin()


# --- Building --------------------------------------------------------------------------------------

func _tex(path: String) -> Texture2D:
	return load(path) if ResourceLoader.exists(path) else null


func _additive() -> CanvasItemMaterial:
	var m := CanvasItemMaterial.new()
	m.blend_mode = CanvasItemMaterial.BLEND_MODE_ADD
	return m


func _build_fx() -> void:
	var root := Control.new()
	root.set_anchors_preset(Control.PRESET_FULL_RECT)
	root.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_fx.add_child(root)

	# A soft darkening toward the left edge keeps the logo and menu legible over bright space.
	var shade := ColorRect.new()
	shade.set_anchors_preset(Control.PRESET_FULL_RECT)
	shade.mouse_filter = Control.MOUSE_FILTER_IGNORE
	var sm := ShaderMaterial.new()
	var sh := Shader.new()
	sh.code = """shader_type canvas_item;
void fragment() {
	float left = 1.0 - smoothstep(0.0, 0.55, UV.x);
	vec2 c = UV - vec2(0.5);
	float vig = smoothstep(0.45, 0.95, length(c * vec2(1.0, 1.25)));
	COLOR = vec4(0.0, 0.0, 0.02, clamp(left * 0.45 + vig * 0.55, 0.0, 0.85));
}"""
	sm.shader = sh
	shade.material = sm
	root.add_child(shade)

	_flare_glow = TextureRect.new()
	_flare_glow.texture = _tex(FX + "soft_glow.png")
	_flare_glow.material = _additive()
	_flare_glow.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_flare_glow.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	_flare_glow.size = Vector2(900, 900)
	_flare_glow.modulate = Color(1.0, 0.72, 0.42, 0.35)
	root.add_child(_flare_glow)
	_flare = TextureRect.new()
	_flare.texture = _tex(FX + "sun_flare.png")
	_flare.material = _additive()
	_flare.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_flare.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	_flare.size = Vector2(700, 700)
	_flare.modulate = Color(1, 1, 1, 0.85)
	_flare.pivot_offset = _flare.size * 0.5
	root.add_child(_flare)

	# Embers rising from the logo's flame, and ash drifting across the screen.
	var embers := MenuStyle.particles(FX + "embers.png", 18, 7.0, true)
	# The ember on the logo's "A" (logo at x 110, y 250, 720 wide).
	embers.position = Vector2(110 + 720 * 0.81, 250 + 40)
	var em := embers.process_material as ParticleProcessMaterial
	em.emission_shape = ParticleProcessMaterial.EMISSION_SHAPE_SPHERE
	em.emission_sphere_radius = 14.0
	em.direction = Vector3(0.3, -1, 0)
	em.spread = 35.0
	em.initial_velocity_min = 12.0
	em.initial_velocity_max = 34.0
	em.gravity = Vector3(4, -6, 0)
	em.scale_min = 0.07
	em.scale_max = 0.15
	em.turbulence_enabled = true
	em.turbulence_noise_strength = 3.0
	em.turbulence_noise_scale = 2.0
	root.add_child(embers)
	var ash := MenuStyle.particles(FX + "ash_flakes.png", 40, 26.0, false)
	ash.position = Vector2(-60, 540)
	var am := ash.process_material as ParticleProcessMaterial
	am.emission_shape = ParticleProcessMaterial.EMISSION_SHAPE_BOX
	am.emission_box_extents = Vector3(40, 620, 0)
	am.direction = Vector3(1, 0.15, 0)
	am.spread = 12.0
	am.initial_velocity_min = 28.0
	am.initial_velocity_max = 70.0
	am.gravity = Vector3(0, 3, 0)
	am.angular_velocity_min = -40.0
	am.angular_velocity_max = 40.0
	am.scale_min = 0.07
	am.scale_max = 0.14
	am.turbulence_enabled = true
	am.turbulence_noise_strength = 6.0
	ash.preprocess = 26.0
	ash.modulate = Color(1, 1, 1, 0.55)
	root.add_child(ash)


func _build_ui() -> void:
	var root := Control.new()
	root.set_anchors_preset(Control.PRESET_FULL_RECT)
	root.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_ui.add_child(root)

	_left = Control.new()
	_left.set_anchors_preset(Control.PRESET_LEFT_WIDE)
	_left.offset_left = 110
	_left.offset_right = 900
	_left.mouse_filter = Control.MOUSE_FILTER_IGNORE
	root.add_child(_left)

	var logo := TextureRect.new()
	logo.texture = _tex("res://assets/ui/logo.png")
	logo.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	logo.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT
	logo.position = Vector2(0, 250)
	logo.size = Vector2(720, 720.0 * _aspect(logo.texture))
	logo.mouse_filter = Control.MOUSE_FILTER_IGNORE
	logo.material = MenuStyle.sheen_material()
	logo.name = "Logo"
	_left.add_child(logo)

	_menu = MenuList.new()
	_menu.layout = MenuList.Layout.LEFT
	_menu.position = Vector2(40, 250 + logo.size.y + 70)
	_menu.name = "Menu"
	var entries := [[&"begin", "Begin"], [&"settings", "Settings"], [&"quit", "Quit"]]
	if has_progress():
		entries = [[&"continue", "Continue"], [&"new", "New Journey"], [&"settings", "Settings"], [&"quit", "Quit"]]
	_menu.setup(entries)
	_menu.chosen.connect(_on_chosen)
	for b in _menu.get_children():
		if b is Button:
			(b as Button).modulate.a = 0.0
	_left.add_child(_menu)

	var version := Label.new()
	var v := String(ProjectSettings.get_setting("application/config/version", ""))
	version.text = ("Version " + v if v != "" else "Milestone 7") + "  ·  the land answers"
	version.add_theme_font_override("font", SERIF_ITALIC)
	version.add_theme_font_size_override("font_size", 22)
	version.add_theme_color_override("font_color", Color(STONE, 0.55))
	version.set_anchors_preset(Control.PRESET_BOTTOM_RIGHT)
	version.grow_horizontal = Control.GROW_DIRECTION_BEGIN
	version.grow_vertical = Control.GROW_DIRECTION_BEGIN
	version.offset_right = -40
	version.offset_bottom = -26
	version.mouse_filter = Control.MOUSE_FILTER_IGNORE
	root.add_child(version)
	_version = version

	_credits = Label.new()
	_credits.text = "A game by unxsist, built with Claude  ·  Godot Engine  ·  Cinzel & Cormorant type  ·  sound by ElevenLabs"
	_credits.add_theme_font_override("font", SERIF_ITALIC)
	_credits.add_theme_font_size_override("font_size", 20)
	_credits.add_theme_color_override("font_color", Color(STONE, 0.4))
	_credits.set_anchors_preset(Control.PRESET_BOTTOM_LEFT)
	_credits.grow_vertical = Control.GROW_DIRECTION_BEGIN
	_credits.offset_left = 40
	_credits.offset_bottom = -26
	_credits.mouse_filter = Control.MOUSE_FILTER_IGNORE
	root.add_child(_credits)

	_settings_veil = MenuStyle.blur_backdrop(0.3, 1.6)
	_settings_veil.visible = false
	root.add_child(_settings_veil)
	_settings = SettingsPanel.new()
	_settings.closed.connect(_close_settings)
	root.add_child(_settings)

	_fade = ColorRect.new()
	_fade.color = Color.BLACK
	_fade.set_anchors_preset(Control.PRESET_FULL_RECT)
	_fade.mouse_filter = Control.MOUSE_FILTER_IGNORE
	root.add_child(_fade)


static func _aspect(t: Texture2D) -> float:
	return t.get_height() / float(t.get_width()) if t else 0.25


func _set_cursor() -> void:
	var c := _tex(UI + "cursor.png")
	if c and not Shot.active():
		Input.set_custom_mouse_cursor(c, Input.CURSOR_ARROW, Vector2(4, 4))


# --- Behaviour -------------------------------------------------------------------------------------

func _intro() -> void:
	var quick := Shot.active()
	var logo := _left.get_node("Logo") as Control
	logo.modulate.a = 0.0
	# Coming out of the loading screen, the world is already there: no fade from black, and the logo
	# rises as the loading screen's painting dissolves.
	var after_loading := LoadingScreen.is_covering() and not quick
	var wait := 0.0
	for l in [_version, _credits]:
		l.modulate.a = 0.0
	if after_loading:
		_fade.modulate.a = 0.0
		_menu.hide_entries()
		await LoadingScreen.fading
		wait = 0.3
	else:
		var t := create_tween()
		t.tween_property(_fade, "modulate:a", 0.0, 0.01 if quick else 2.6).set_trans(Tween.TRANS_SINE)
	var lt := create_tween()
	lt.tween_interval(0.0 if quick else wait + (0.6 if after_loading else 1.4))
	lt.tween_property(logo, "modulate:a", 1.0, 0.01 if quick else 2.2).set_trans(Tween.TRANS_SINE)
	for l in [_version, _credits]:
		var ft := create_tween()
		ft.tween_interval(0.0 if quick else wait + 3.4)
		ft.tween_property(l, "modulate:a", 1.0, 0.01 if quick else 2.0)
	if quick:
		_menu.reveal(0.0, 0.0, 0.01)
		_menu.focus_first()
		if Shot.args.has("title-settings"):
			_open_settings.call_deferred(StringName(Shot.arg("title-settings", "")))
		if Shot.args.has("title-begin"):
			_on_chosen.call_deferred(&"begin")
		if Shot.args.has("title-hint"):
			_show_hint.call_deferred()
	else:
		var start := wait + (2.2 if after_loading else 2.8)
		_menu.reveal(start, 0.25, 1.2)
		get_tree().create_timer(start + 0.4).timeout.connect(func() -> void:
			if _active and not _settings.is_open():
				_menu.focus_first())


func _on_chosen(id: StringName) -> void:
	match id:
		&"begin", &"continue":
			_on_begin()
		&"new":
			_confirm_new()
		&"new_yes":
			_active = false
			MenuStyle.sfx(&"begin", -3.0)
			SaveGame.start_new_journey()
		&"new_no":
			_close_confirm()
		&"settings":
			_open_settings()
		&"quit":
			_on_quit()


func _on_begin() -> void:
	if not _active:
		return
	_active = false
	MenuStyle.sfx(&"begin", -3.0)
	var t := create_tween().set_parallel(true)
	t.tween_property(_left, "modulate:a", 0.0, 1.6).set_trans(Tween.TRANS_SINE)
	t.tween_property(_version, "modulate:a", 0.0, 1.6)
	t.tween_property(_credits, "modulate:a", 0.0, 1.6)
	t.tween_property(_fx.get_child(0), "modulate:a", 0.0, 3.0).set_trans(Tween.TRANS_SINE)
	begin_requested.emit()
	if hint_after >= 0.0:
		get_tree().create_timer(hint_after).timeout.connect(_show_hint)


## New Journey replaces the saved world: ask first, in the menu's place.
func _confirm_new() -> void:
	_menu.visible = false
	_confirm = Control.new()
	_confirm.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_confirm.position = _menu.position
	var note := MenuStyle.label("A new journey begins on fresh ash.\nThe world you have healed will be lost.", SERIF_ITALIC, 30, STONE)
	note.position = Vector2(0, -12)
	note.size = Vector2(700, 90)
	_confirm.add_child(note)
	var list := MenuList.new()
	list.layout = MenuList.Layout.LEFT
	list.position = Vector2(0, 110)
	list.setup([[&"new_yes", "Begin Anew"], [&"new_no", "Go Back"]])
	list.chosen.connect(_on_chosen)
	_confirm.add_child(list)
	_left.add_child(_confirm)
	list.reveal(0.0, 0.08, 0.35)
	list.focus(&"new_no")


func _close_confirm() -> void:
	if _confirm:
		_confirm.queue_free()
		_confirm = null
	_menu.visible = true
	_menu.unlock()
	_menu.focus(&"new")


func _open_settings(tab := &"") -> void:
	_settings_veil.visible = true
	var mat := _settings_veil.material as ShaderMaterial
	mat.set_shader_parameter("amount", 0.0)
	create_tween().tween_method(func(v: float) -> void: mat.set_shader_parameter("amount", v), 0.0, 1.0, 0.35)
	_settings.open(tab)
	create_tween().tween_property(_left, "modulate:a", 0.0, 0.3)
	if Shot.active():
		mat.set_shader_parameter("amount", 1.0)
		_left.modulate.a = 0.0
		_settings.modulate.a = 1.0
		_settings.scale = Vector2.ONE


func _close_settings() -> void:
	var mat := _settings_veil.material as ShaderMaterial
	var t := create_tween()
	t.tween_method(func(v: float) -> void: mat.set_shader_parameter("amount", v), 1.0, 0.0, 0.3)
	t.tween_callback(func() -> void: _settings_veil.visible = false)
	create_tween().tween_property(_left, "modulate:a", 1.0, 0.35)
	_menu.unlock()
	_menu.focus(&"settings")


func _on_quit() -> void:
	var black := ColorRect.new()
	black.color = Color.BLACK
	black.set_anchors_preset(Control.PRESET_FULL_RECT)
	black.modulate.a = 0.0
	_ui.get_child(0).add_child(black)
	var t := create_tween()
	t.tween_property(black, "modulate:a", 1.0, 0.45).set_trans(Tween.TRANS_SINE)
	t.tween_callback(get_tree().quit)


func _unhandled_input(event: InputEvent) -> void:
	if event is InputEventKey and event.pressed and (event as InputEventKey).physical_keycode == KEY_H and not _active:
		_show_hint()


## The controls ribbon (Main calls it after the opening).
func show_hint() -> void:
	_show_hint()


func _show_hint() -> void:
	if _hint == null:
		_hint = _build_hint()
		_ui.get_child(0).add_child(_hint)
	_hint.modulate.a = 0.0
	var t := create_tween()
	t.tween_property(_hint, "modulate:a", 1.0, 1.2)
	t.tween_interval(12.0)
	t.tween_property(_hint, "modulate:a", 0.0, 2.5)


func _build_hint() -> Control:
	var ribbon := NinePatchRect.new()
	ribbon.texture = _tex(UI + "hint_ribbon.png")
	var th: int = ribbon.texture.get_height() if ribbon.texture else 40
	ribbon.patch_margin_left = 120
	ribbon.patch_margin_right = 120
	ribbon.patch_margin_top = th / 3
	ribbon.patch_margin_bottom = th / 3
	ribbon.anchor_left = 0.5
	ribbon.anchor_right = 0.5
	ribbon.anchor_top = 0.0
	ribbon.anchor_bottom = 0.0
	ribbon.offset_left = -820
	ribbon.offset_right = 820
	ribbon.offset_top = 36
	ribbon.offset_bottom = 120
	ribbon.mouse_filter = Control.MOUSE_FILTER_IGNORE
	ribbon.add_to_group(&"hud")
	var l := MenuStyle.label("Click the land to walk Liora   ·   1 – 5 choose a spell, click to cast   ·   Drag to move   ·   Scroll to descend   ·   Esc menu and controls",
		SERIF, 26, STONE)
	l.set_anchors_preset(Control.PRESET_FULL_RECT)
	l.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	l.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	ribbon.add_child(l)
	return ribbon


func _process(_delta: float) -> void:
	_place_flare()


## Pins the sun flare to the planet's limb on the sun's side of the screen.
func _place_flare() -> void:
	var cam := Shot.view_camera()
	if cam == null or _flare == null or cam.global_position.length() < planet_radius:
		return
	var vp_size := cam.get_viewport().get_visible_rect().size
	var ui_size: Vector2 = _fx.get_child(0).size if _fx.get_child_count() > 0 else vp_size
	var c := cam.unproject_position(Vector3.ZERO)
	# The limb as seen from the camera: a point on the planet's silhouette, toward the screen's up.
	var to_cam := cam.global_position.normalized()
	var up := cam.global_basis.y
	var side := (up - to_cam * to_cam.dot(up)).normalized()
	var d := cam.global_position.length()
	var limb_r := planet_radius * 1.03
	var limb := to_cam * (limb_r * limb_r / d) + side * limb_r * sqrt(maxf(1.0 - pow(limb_r / d, 2.0), 0.0))
	var r_px := (cam.unproject_position(limb) - c).length()
	var a := deg_to_rad(sun_screen_deg)
	var dir := Vector2(-cos(a), -sin(a))
	var p := (c + dir * r_px) / vp_size * ui_size
	_flare.position = p - _flare.size * 0.5
	_flare_glow.position = p - _flare_glow.size * 0.5
	_flare.rotation = sin(Time.get_ticks_msec() / 9000.0) * 0.04
