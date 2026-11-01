class_name TitleScreen
extends Node
## The title screen over the live planet (see docs/progress and art/mockups/take_b.png): the painted
## logo and a vine menu on the left, the sun flaring on the planet's limb, embers and ash drifting.
## Every 2D piece is GPT-image art from art/inbox/title_* (processed by art/tools/title_assets.py).
##
## Signals the game when the player begins; Main flies the camera down to the oasis.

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

var _fx: CanvasLayer
var _ui: CanvasLayer
var _flare: TextureRect
var _flare_glow: TextureRect
var _left: Control
var _menu_items: Array[Button] = []
var _bud: TextureRect
var _glow: TextureRect
var _settings: Control
var _fade: ColorRect
var _hint: Control
var _version: Label
var _active := true
var _sfx := {}
var _last_highlight := -1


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
	_load_sfx()
	_intro()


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
	var embers := _particles(FX + "embers.png", 18, 7.0, true)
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
	var ash := _particles(FX + "ash_flakes.png", 40, 26.0, false)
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


func _particles(path: String, amount: int, life: float, additive: bool) -> GPUParticles2D:
	var p := GPUParticles2D.new()
	p.amount = amount
	p.lifetime = life
	p.preprocess = life
	p.texture = _tex(path)
	var mat := CanvasItemMaterial.new()
	mat.particles_animation = true
	mat.particles_anim_h_frames = 2
	mat.particles_anim_v_frames = 2
	if additive:
		mat.blend_mode = CanvasItemMaterial.BLEND_MODE_ADD
	p.material = mat
	var pm := ParticleProcessMaterial.new()
	pm.anim_offset_max = 1.0
	var fade := Gradient.new()
	fade.set_color(0, Color(1, 1, 1, 0))
	fade.set_color(1, Color(1, 1, 1, 0))
	fade.add_point(0.15, Color(1, 1, 1, 1))
	fade.add_point(0.7, Color(1, 1, 1, 0.8))
	var ramp := GradientTexture1D.new()
	ramp.gradient = fade
	pm.color_ramp = ramp
	p.process_material = pm
	p.visibility_rect = Rect2(-2000, -2000, 4000, 4000)
	return p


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
	logo.material = _sheen_material()
	logo.name = "Logo"
	_left.add_child(logo)

	var menu := Control.new()
	menu.position = Vector2(40, 250 + logo.size.y + 70)
	menu.size = Vector2(600, 360)
	menu.mouse_filter = Control.MOUSE_FILTER_IGNORE
	menu.name = "Menu"
	_left.add_child(menu)

	var vine := TextureRect.new()
	vine.texture = _tex(UI + "menu_vine.png")
	vine.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	vine.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_CENTERED
	vine.size = Vector2(90, 330)
	vine.position = Vector2(-10, -30)
	vine.mouse_filter = Control.MOUSE_FILTER_IGNORE
	menu.add_child(vine)

	_glow = TextureRect.new()
	_glow.texture = _tex(UI + "menu_glow.png")
	_glow.material = _additive()
	_glow.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	_glow.size = Vector2(560, 92)
	_glow.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_glow.modulate = Color(1, 0.8, 0.5, 0.0)
	menu.add_child(_glow)

	_bud = TextureRect.new()
	_bud.texture = _tex(UI + "menu_bud.png")
	_bud.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	_bud.size = Vector2(74, 74)
	_bud.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_bud.modulate.a = 0.0
	menu.add_child(_bud)

	var entries := [["Begin", _on_begin], ["Settings", _on_settings], ["Quit", _on_quit]]
	for i in entries.size():
		var b := Button.new()
		b.text = entries[i][0]
		b.flat = true
		b.focus_mode = Control.FOCUS_ALL
		b.alignment = HORIZONTAL_ALIGNMENT_LEFT
		b.add_theme_font_override("font", CAPS)
		b.add_theme_font_size_override("font_size", 44)
		for state in ["font_color", "font_pressed_color"]:
			b.add_theme_color_override(state, STONE)
		for state in ["font_hover_color", "font_focus_color", "font_hover_pressed_color"]:
			b.add_theme_color_override(state, GOLD)
		b.add_theme_color_override("font_shadow_color", Color(0, 0, 0, 0.6))
		b.add_theme_constant_override("shadow_offset_y", 2)
		b.add_theme_constant_override("shadow_outline_size", 8)
		var empty := StyleBoxEmpty.new()
		for sb in ["normal", "hover", "pressed", "focus", "disabled"]:
			b.add_theme_stylebox_override(sb, empty)
		b.position = Vector2(80, i * 96)
		b.size = Vector2(420, 72)
		b.mouse_entered.connect(_highlight.bind(i))
		b.focus_entered.connect(_highlight.bind(i))
		b.pressed.connect(entries[i][1])
		b.modulate.a = 0.0
		menu.add_child(b)
		_menu_items.append(b)

	var version := Label.new()
	version.text = "Milestone 1  ·  a living tiny planet"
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

	_settings = _build_settings()
	_settings.visible = false
	root.add_child(_settings)

	_fade = ColorRect.new()
	_fade.color = Color.BLACK
	_fade.set_anchors_preset(Control.PRESET_FULL_RECT)
	_fade.mouse_filter = Control.MOUSE_FILTER_IGNORE
	root.add_child(_fade)


static func _aspect(t: Texture2D) -> float:
	return t.get_height() / float(t.get_width()) if t else 0.25


## A slow diagonal glint of light travelling across the gold of the logo every few seconds.
func _sheen_material() -> ShaderMaterial:
	var sh := Shader.new()
	sh.code = """shader_type canvas_item;
uniform float period = 7.0;
void fragment() {
	vec4 c = texture(TEXTURE, UV) * COLOR;
	float t = fract(TIME / period) * 2.4 - 0.7;
	float band = exp(-pow((UV.x + UV.y * 0.35 - t) / 0.06, 2.0));
	float lum = dot(c.rgb, vec3(0.3, 0.55, 0.15));
	c.rgb += vec3(1.0, 0.86, 0.6) * band * smoothstep(0.35, 0.9, lum) * 0.55;
	COLOR = c;
}"""
	var m := ShaderMaterial.new()
	m.shader = sh
	return m


func _build_settings() -> Control:
	var panel := NinePatchRect.new()
	panel.texture = _tex(UI + "panel.png")
	panel.patch_margin_left = 84
	panel.patch_margin_right = 84
	panel.patch_margin_top = 84
	panel.patch_margin_bottom = 84
	panel.size = Vector2(760, 620)
	panel.set_anchors_preset(Control.PRESET_CENTER)
	panel.position = Vector2(1920 * 0.5 - 380, 1080 * 0.5 - 310)
	panel.anchor_left = 0.5
	panel.anchor_right = 0.5
	panel.anchor_top = 0.5
	panel.anchor_bottom = 0.5
	panel.offset_left = -380
	panel.offset_right = 380
	panel.offset_top = -310
	panel.offset_bottom = 310

	var title := _caption("Settings", CAPS, 40, GOLD)
	title.position = Vector2(0, 48)
	title.size = Vector2(760, 50)
	title.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	panel.add_child(title)
	var divider := TextureRect.new()
	divider.texture = _tex(UI + "divider.png")
	divider.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	divider.size = Vector2(520, 60)
	divider.position = Vector2(120, 100)
	panel.add_child(divider)

	var y := 190.0
	_add_toggle(panel, "Fullscreen", y, GameSettings.fullscreen, func(on: bool) -> void:
		GameSettings.fullscreen = on
		_settings_changed())
	y += 90
	_add_slider(panel, "Music", y, GameSettings.music, func(v: float) -> void:
		GameSettings.music = v
		_settings_changed())
	y += 90
	_add_slider(panel, "Ambience", y, GameSettings.ambience, func(v: float) -> void:
		GameSettings.ambience = v
		_settings_changed())
	y += 90
	_add_slider(panel, "Cloud detail", y, GameSettings.cloud_quality / 2.0, func(v: float) -> void:
		GameSettings.cloud_quality = roundi(v * 2.0)
		_settings_changed(), 2)

	var back := Button.new()
	back.text = "Back"
	back.flat = true
	back.add_theme_font_override("font", CAPS)
	back.add_theme_font_size_override("font_size", 32)
	back.add_theme_color_override("font_color", STONE)
	back.add_theme_color_override("font_hover_color", GOLD)
	back.add_theme_color_override("font_focus_color", GOLD)
	var empty := StyleBoxEmpty.new()
	for sb in ["normal", "hover", "pressed", "focus"]:
		back.add_theme_stylebox_override(sb, empty)
	back.position = Vector2(300, 530)
	back.size = Vector2(160, 50)
	back.pressed.connect(_close_settings)
	panel.add_child(back)
	return panel


func _caption(text: String, font: Font, size: int, color: Color) -> Label:
	var l := Label.new()
	l.text = text
	l.add_theme_font_override("font", font)
	l.add_theme_font_size_override("font_size", size)
	l.add_theme_color_override("font_color", color)
	l.add_theme_color_override("font_shadow_color", Color(0, 0, 0, 0.5))
	l.add_theme_constant_override("shadow_offset_y", 2)
	return l


func _add_toggle(panel: Control, label: String, y: float, on: bool, changed: Callable) -> void:
	var l := _caption(label, SERIF, 34, STONE)
	l.position = Vector2(110, y)
	panel.add_child(l)
	var t := TextureButton.new()
	t.toggle_mode = true
	t.button_pressed = on
	t.texture_normal = _tex(UI + "toggle_off.png")
	t.texture_pressed = _tex(UI + "toggle_on.png")
	t.ignore_texture_size = true
	t.stretch_mode = TextureButton.STRETCH_KEEP_ASPECT_CENTERED
	t.size = Vector2(64, 64)
	t.position = Vector2(590, y - 6)
	t.toggled.connect(changed)
	panel.add_child(t)


func _add_slider(panel: Control, label: String, y: float, value: float, changed: Callable, steps := 0) -> void:
	var l := _caption(label, SERIF, 34, STONE)
	l.position = Vector2(110, y)
	panel.add_child(l)
	var s := HSlider.new()
	s.min_value = 0.0
	s.max_value = 1.0
	s.step = 1.0 / steps if steps > 0 else 0.01
	s.value = value
	s.position = Vector2(340, y + 6)
	s.size = Vector2(320, 40)
	var track := _slider_box(UI + "slider_track.png")
	var fill := _slider_box(UI + "slider_fill.png")
	s.add_theme_stylebox_override("slider", track)
	s.add_theme_stylebox_override("grabber_area", fill)
	s.add_theme_stylebox_override("grabber_area_highlight", fill)
	var knob := _tex(UI + "slider_knob.png")
	if knob:
		s.add_theme_icon_override("grabber", knob)
		s.add_theme_icon_override("grabber_highlight", knob)
	s.value_changed.connect(changed)
	panel.add_child(s)


func _slider_box(path: String) -> StyleBox:
	var t := _tex(path)
	if t == null:
		return StyleBoxEmpty.new()
	var sb := StyleBoxTexture.new()
	sb.texture = t
	sb.texture_margin_left = 24
	sb.texture_margin_right = 24
	sb.content_margin_top = 10
	sb.content_margin_bottom = 10
	return sb


func _load_sfx() -> void:
	if Shot.active() or OS.get_cmdline_user_args().has("--mute"):
		return
	for id in ["ui_hover", "ui_select", "begin"]:
		var path := "res://assets/audio/sfx/%s.ogg" % id
		if not ResourceLoader.exists(path):
			continue
		var p := AudioStreamPlayer.new()
		p.stream = load(path)
		p.bus = &"SFX" if AudioServer.get_bus_index(&"SFX") >= 0 else &"Master"
		p.volume_db = -8.0 if id == "ui_hover" else -3.0
		add_child(p)
		_sfx[id] = p


func _play(id: String) -> void:
	if _sfx.has(id):
		(_sfx[id] as AudioStreamPlayer).play()


func _set_cursor() -> void:
	var c := _tex(UI + "cursor.png")
	if c and not Shot.active():
		Input.set_custom_mouse_cursor(c, Input.CURSOR_ARROW, Vector2(4, 4))


# --- Behaviour -------------------------------------------------------------------------------------

func _intro() -> void:
	var quick := Shot.active()
	var t := create_tween()
	t.tween_property(_fade, "modulate:a", 0.0, 0.01 if quick else 2.6).set_trans(Tween.TRANS_SINE)
	var logo := _left.get_node("Logo") as Control
	logo.modulate.a = 0.0
	var lt := create_tween()
	lt.tween_interval(0.0 if quick else 1.4)
	lt.tween_property(logo, "modulate:a", 1.0, 0.01 if quick else 2.2).set_trans(Tween.TRANS_SINE)
	for i in _menu_items.size():
		var mt := create_tween()
		mt.tween_interval(0.0 if quick else 2.8 + i * 0.25)
		mt.tween_property(_menu_items[i], "modulate:a", 1.0, 0.01 if quick else 1.2)
	if quick:
		_highlight(0)
		if Shot.args.has("title-settings"):
			_on_settings.call_deferred()
		if Shot.args.has("title-begin"):
			_on_begin.call_deferred()
		if Shot.args.has("title-hint"):
			_show_hint.call_deferred()
	else:
		get_tree().create_timer(3.2).timeout.connect(func() -> void:
			if _active and _menu_items[0]:
				_menu_items[0].grab_focus())


func _highlight(i: int) -> void:
	if i != _last_highlight and _last_highlight >= 0:
		_play("ui_hover")
	_last_highlight = i
	var b := _menu_items[i]
	var center_y := b.position.y + b.size.y * 0.5
	var t := create_tween().set_parallel(true).set_trans(Tween.TRANS_SINE).set_ease(Tween.EASE_OUT)
	t.tween_property(_bud, "position", Vector2(b.position.x - 70, center_y - _bud.size.y * 0.5), 0.25)
	t.tween_property(_bud, "modulate:a", 1.0, 0.25)
	t.tween_property(_glow, "position", Vector2(b.position.x - 40, center_y - _glow.size.y * 0.5), 0.25)
	t.tween_property(_glow, "modulate:a", 0.75, 0.25)


func _on_begin() -> void:
	if not _active:
		return
	_active = false
	_play("ui_select")
	_play("begin")
	var t := create_tween().set_parallel(true)
	t.tween_property(_left, "modulate:a", 0.0, 1.6).set_trans(Tween.TRANS_SINE)
	t.tween_property(_version, "modulate:a", 0.0, 1.6)
	t.tween_property(_fx.get_child(0), "modulate:a", 0.0, 3.0).set_trans(Tween.TRANS_SINE)
	begin_requested.emit()
	get_tree().create_timer(7.0).timeout.connect(_show_hint)


func _on_settings() -> void:
	_play("ui_select")
	_settings.visible = true
	_settings.modulate.a = 0.0
	create_tween().tween_property(_settings, "modulate:a", 1.0, 0.3)
	create_tween().tween_property(_left, "modulate:a", 0.0, 0.3)


func _close_settings() -> void:
	GameSettings.save_settings()
	var t := create_tween()
	t.tween_property(_settings, "modulate:a", 0.0, 0.25)
	t.tween_callback(func() -> void: _settings.visible = false)
	create_tween().tween_property(_left, "modulate:a", 1.0, 0.3)
	_menu_items[1].grab_focus()


func _settings_changed() -> void:
	GameSettings.apply()


func _on_quit() -> void:
	get_tree().quit()


func _unhandled_input(event: InputEvent) -> void:
	if event.is_action_pressed(&"ui_cancel") and _settings.visible:
		_close_settings()
		get_viewport().set_input_as_handled()
	elif event is InputEventKey and event.pressed and (event as InputEventKey).physical_keycode == KEY_H and not _active:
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
	var l := _caption("Click the land to walk   ·   1 – 5 choose a spell, click to cast   ·   Drag to turn   ·   Scroll to descend   ·   V cinematic   ·   H help",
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
	if cam == null or _flare == null:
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
