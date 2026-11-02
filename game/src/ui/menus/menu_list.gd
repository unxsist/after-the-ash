class_name MenuList
extends Control
## A painted vertical menu (the look of art/mockups/take_b.png): Cinzel entries in pale stone; the hovered
## one warms to gold and leans in, an ember bud cradled by two leaves glides to it on a soft glow streak.
## Pressing flares the bud and sends a few embers up before `chosen` fires. Mouse, keyboard and gamepad.
##
##   var m := MenuList.new()
##   m.setup([[&"resume", "Resume"], [&"quit", "Quit"]])
##   m.chosen.connect(func(id): ...)

signal chosen(id: StringName)

enum Layout { LEFT, CENTER }

var layout := Layout.LEFT
var font_size := 44
var spacing := 96.0
var entry_height := 72.0
var entry_width := 460.0
## The slender gold vine beside left-aligned entries (the title screen).
var vine := true
## Hairline gold dividers between centred entries (the pause menu).
var dividers := false
var font_color := MenuStyle.STONE
var hover_color := MenuStyle.GOLD
var font: Font = MenuStyle.CAPS
## How far the hovered entry leans in (pixels).
var nudge := 10.0

var _ids: Array[StringName] = []
var _buttons: Array[Button] = []
var _base_x: Array[float] = []
var _heat: Array[float] = []
var _flash: Array[float] = []
var _bud: TextureRect
var _glow: TextureRect
var _flare: TextureRect
var _burst: GPUParticles2D
var _vine: TextureRect
var _current := -1
var _locked := false
var _quiet := true  # no hover sound until the player moves
var _press_end := 0


func _init() -> void:
	mouse_filter = Control.MOUSE_FILTER_IGNORE


## entries: [[id: StringName, label: String], ...]
func setup(entries: Array) -> void:
	for c in get_children():
		c.queue_free()
	_ids.clear()
	_buttons.clear()
	_base_x.clear()
	_heat.clear()
	_flash.clear()
	_current = -1
	var n := entries.size()
	size = Vector2(entry_width + (80.0 if layout == Layout.LEFT else 0.0), (n - 1) * spacing + entry_height)

	if vine and layout == Layout.LEFT:
		_vine = MenuStyle.image(MenuStyle.TITLE + "menu_vine.png", Vector2(90, maxf(330.0, size.y * 1.12)), Vector2(-10, -30))
		add_child(_vine)
	if dividers and layout == Layout.CENTER:
		for i in n - 1:
			var d := MenuStyle.image(MenuStyle.MENUS + "entry_divider.png", Vector2(entry_width * 0.62, 18))
			d.position = Vector2((entry_width - d.size.x) * 0.5, i * spacing + entry_height + (spacing - entry_height) * 0.5 - 9)
			d.modulate = Color(1, 1, 1, 0.55)
			add_child(d)

	_glow = MenuStyle.image(MenuStyle.TITLE + "menu_glow.png", Vector2(minf(560.0, entry_width * 1.05), entry_height * 1.28))
	_glow.stretch_mode = TextureRect.STRETCH_SCALE
	_glow.material = MenuStyle.additive()
	_glow.modulate = Color(1, 0.8, 0.5, 0.0)
	add_child(_glow)
	_bud = MenuStyle.image(MenuStyle.TITLE + "menu_bud.png", Vector2(74, 74) * (font_size / 44.0))
	_bud.pivot_offset = _bud.size * Vector2(0.5, 0.8)
	_bud.modulate.a = 0.0
	add_child(_bud)
	_flare = MenuStyle.image(MenuStyle.FX + "soft_glow.png", Vector2(170, 170))
	_flare.material = MenuStyle.additive()
	_flare.pivot_offset = _flare.size * 0.5
	_flare.modulate = Color(1.0, 0.7, 0.35, 0.0)
	add_child(_flare)
	_burst = _make_burst()
	add_child(_burst)

	for i in n:
		var b := MenuStyle.text_button(String(entries[i][1]), font_size, font_color)
		if font != MenuStyle.CAPS:
			b.add_theme_font_override("font", font)
		b.alignment = HORIZONTAL_ALIGNMENT_LEFT if layout == Layout.LEFT else HORIZONTAL_ALIGNMENT_CENTER
		var x := 80.0 if layout == Layout.LEFT else 0.0
		b.position = Vector2(x, i * spacing)
		b.size = Vector2(entry_width - (80.0 if layout == Layout.LEFT else 0.0), entry_height)
		b.mouse_entered.connect(_on_hover.bind(i, true))
		b.focus_entered.connect(_on_hover.bind(i, false))
		b.pressed.connect(_press.bind(i))
		add_child(b)
		_ids.append(StringName(entries[i][0]))
		_buttons.append(b)
		_base_x.append(x)
		_heat.append(0.0)
		_flash.append(0.0)
	for i in n:
		var b := _buttons[i]
		b.focus_neighbor_top = b.get_path_to(_buttons[(i - 1 + n) % n])
		b.focus_neighbor_bottom = b.get_path_to(_buttons[(i + 1) % n])
		b.focus_neighbor_left = NodePath(".")
		b.focus_neighbor_right = NodePath(".")
	_apply_colors()


## Focuses (and highlights) an entry without a sound.
func focus(id: StringName) -> void:
	var i := _ids.find(id)
	if i < 0:
		return
	_quiet = true
	if _buttons[i].is_inside_tree():
		_buttons[i].grab_focus()
	_highlight(i)


func focus_first() -> void:
	if not _ids.is_empty():
		focus(_ids[0])


func button(id: StringName) -> Button:
	var i := _ids.find(id)
	return _buttons[i] if i >= 0 else null


## Accepts input again after a choice (menus that stay open, like the pause menu after Settings).
func unlock() -> void:
	_locked = false


## Hides the entries (and vine) until reveal().
func hide_entries() -> void:
	if _vine:
		_vine.modulate.a = 0.0
	for b in _buttons:
		b.modulate.a = 0.0


## Fades the entries in one after another, each rising a little.
func reveal(delay := 0.0, stagger := 0.14, duration := 0.9) -> void:
	if _vine:
		_vine.modulate.a = 0.0
		var vt := create_tween()
		vt.tween_interval(delay)
		vt.tween_property(_vine, "modulate:a", 1.0, duration * 1.4).set_trans(Tween.TRANS_SINE)
	for i in _buttons.size():
		var b := _buttons[i]
		b.modulate.a = 0.0
		var y := i * spacing
		b.position.y = y + 14.0
		var t := create_tween().set_parallel(true).set_trans(Tween.TRANS_SINE).set_ease(Tween.EASE_OUT)
		t.tween_property(b, "modulate:a", 1.0, duration).set_delay(delay + i * stagger)
		t.tween_property(b, "position:y", y, duration).set_delay(delay + i * stagger)


func _on_hover(i: int, from_mouse: bool) -> void:
	if _locked:
		return
	if from_mouse and get_viewport().gui_get_focus_owner() != _buttons[i]:
		_buttons[i].grab_focus()  # comes back here as a focus event
		return
	_highlight(i)


func _highlight(i: int) -> void:
	if i == _current:
		return
	if _current >= 0 and not _quiet:
		MenuStyle.sfx(&"ui_hover", -9.0)
	_quiet = false
	var first := _current < 0
	_current = i
	var b := _buttons[i]
	var cy := b.position.y + entry_height * 0.5
	if layout == Layout.CENTER:
		cy = i * spacing + entry_height * 0.5
	var bud_pos := Vector2(_text_left(i) - _bud.size.x * 0.95, cy - _bud.size.y * 0.56)
	var glow_pos := Vector2(bud_pos.x + _bud.size.x * 0.45, cy - _glow.size.y * 0.5)
	if first:
		_bud.position = bud_pos
		_glow.position = glow_pos
	var t := create_tween().set_parallel(true).set_trans(Tween.TRANS_BACK).set_ease(Tween.EASE_OUT)
	t.tween_property(_bud, "position", bud_pos, 0.32)
	t.tween_property(_glow, "position", glow_pos, 0.26).set_trans(Tween.TRANS_SINE)
	t.tween_property(_bud, "modulate:a", 1.0, 0.25).set_trans(Tween.TRANS_SINE)
	t.tween_property(_glow, "modulate:a", 0.85, 0.3).set_trans(Tween.TRANS_SINE)
	# A small sway as the bud lands.
	var s := create_tween()
	s.tween_property(_bud, "rotation", -0.12, 0.12).set_trans(Tween.TRANS_SINE)
	s.tween_property(_bud, "rotation", 0.0, 0.45).set_trans(Tween.TRANS_ELASTIC).set_ease(Tween.EASE_OUT)


## Where the entry's text begins (the bud sits just before it).
func _text_left(i: int) -> float:
	if layout == Layout.LEFT:
		return _base_x[i] - 4.0
	var b := _buttons[i]
	var f: Font = b.get_theme_font("font")
	var w := f.get_string_size(b.text, HORIZONTAL_ALIGNMENT_LEFT, -1, font_size).x
	return entry_width * 0.5 - w * 0.5 - 6.0


func _press(i: int) -> void:
	if _locked:
		return
	_locked = true
	_highlight(i)
	MenuStyle.sfx(&"ui_select", -3.0)
	_flash[i] = 1.0
	var c := _bud.position + _bud.size * Vector2(0.5, 0.42)
	_flare.position = c - _flare.size * 0.5
	_flare.scale = Vector2.ONE * 0.3
	_flare.modulate.a = 1.0
	var t := create_tween().set_parallel(true).set_trans(Tween.TRANS_SINE).set_ease(Tween.EASE_OUT)
	t.tween_property(_flare, "scale", Vector2.ONE * 1.5, 0.5)
	t.tween_property(_flare, "modulate:a", 0.0, 0.55)
	_press_end = Time.get_ticks_msec() + 520
	var bt := create_tween().set_trans(Tween.TRANS_SINE)
	bt.tween_property(_bud, "scale", Vector2.ONE * 1.28, 0.09)
	bt.tween_property(_bud, "scale", Vector2.ONE, 0.4).set_trans(Tween.TRANS_ELASTIC).set_ease(Tween.EASE_OUT)
	_burst.position = c
	_burst.restart()
	var id := _ids[i]
	get_tree().create_timer(0.2, true).timeout.connect(func() -> void: chosen.emit(id))


func _process(delta: float) -> void:
	if _buttons.is_empty():
		return
	var changed := false
	for i in _buttons.size():
		var goal := 1.0 if i == _current else 0.0
		var h := move_toward(_heat[i], goal, delta * 5.0)
		var f := move_toward(_flash[i], 0.0, delta * 2.2)
		if h != _heat[i] or f != _flash[i]:
			_heat[i] = h
			_flash[i] = f
			changed = true
		var e := _ease(h)
		_buttons[i].position.x = _base_x[i] + e * nudge * (1.0 if layout == Layout.LEFT else 0.0)
	if changed:
		_apply_colors()
	if _bud and _current >= 0:
		# The bud and its glow breathe gently.
		var t := Time.get_ticks_msec() / 1000.0
		_glow.modulate.a = lerpf(_glow.modulate.a, 0.8 + 0.15 * sin(t * 1.7), minf(delta * 4.0, 1.0))
		if Time.get_ticks_msec() > _press_end:
			_bud.scale = Vector2.ONE * (1.0 + 0.035 * sin(t * 2.1))


func _apply_colors() -> void:
	for i in _buttons.size():
		var c := font_color.lerp(hover_color, _ease(_heat[i])).lerp(MenuStyle.GOLD_BRIGHT, _flash[i])
		var b := _buttons[i]
		for state in ["font_color", "font_hover_color", "font_focus_color", "font_pressed_color", "font_hover_pressed_color"]:
			b.add_theme_color_override(state, c)


static func _ease(x: float) -> float:
	return x * x * (3.0 - 2.0 * x)


func _make_burst() -> GPUParticles2D:
	var p := GPUParticles2D.new()
	p.amount = 12
	p.lifetime = 1.1
	p.one_shot = true
	p.explosiveness = 0.9
	p.emitting = false
	p.texture = MenuStyle.tex(MenuStyle.FX + "embers.png")
	var mat := CanvasItemMaterial.new()
	mat.blend_mode = CanvasItemMaterial.BLEND_MODE_ADD
	mat.particles_animation = true
	mat.particles_anim_h_frames = 2
	mat.particles_anim_v_frames = 2
	p.material = mat
	var pm := ParticleProcessMaterial.new()
	pm.anim_offset_max = 1.0
	pm.emission_shape = ParticleProcessMaterial.EMISSION_SHAPE_SPHERE
	pm.emission_sphere_radius = 8.0
	pm.direction = Vector3(0.2, -1, 0)
	pm.spread = 70.0
	pm.initial_velocity_min = 40.0
	pm.initial_velocity_max = 120.0
	pm.gravity = Vector3(0, -30, 0)
	pm.damping_min = 40.0
	pm.damping_max = 80.0
	pm.scale_min = 0.05
	pm.scale_max = 0.11
	var fade := Gradient.new()
	fade.set_color(0, Color(1, 1, 1, 1))
	fade.set_color(1, Color(1, 1, 1, 0))
	var ramp := GradientTexture1D.new()
	ramp.gradient = fade
	pm.color_ramp = ramp
	p.process_material = pm
	p.visibility_rect = Rect2(-400, -400, 800, 800)
	return p
