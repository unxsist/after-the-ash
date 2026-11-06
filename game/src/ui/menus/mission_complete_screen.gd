class_name MissionCompleteScreen
extends CanvasLayer
## The mission complete screen (art/mockups/menu5_complete.png): over the living world, a warm light
## gathers in the middle of the screen, a golden emblem (an ember sprouting two leaves in a sunburst)
## rises into it, then the title, a line of story, a short summary and two choices. Serene, not loud.
## The world keeps living behind it; the HUD hides while it shows and returns on Continue.
##
##   var s := MissionCompleteScreen.open("The First Rain", ["Time: 14 min", "Life restored: 23%",
##       "People: 140"], "The hill of the fallen god breathes again.")
##   s.continue_pressed.connect(...)
##
## A line "Label: value" (or "Label<TAB>value") becomes a row with the label and value in columns; its icon
## is picked from the label (time, life, people). "Return to Title" goes through PauseMenu.quit_to_title().

signal continue_pressed
signal return_pressed

const M := preload("res://src/ui/menus/menu_style.gd")
const HOVER := Color(0.66, 0.32, 0.04)
const LIGHT := 0.45  ## the warm glow behind the text (additive)
const MIST := 0.9    ## the cream mist that keeps the dark text readable over any world

var _layer: CanvasLayer
var _root: Control
var _veil: ColorRect
var _light: TextureRect
var _mist: TextureRect
var _rays: TextureRect
var _emblem: TextureRect
var _emblem_glow: TextureRect
var _title: Label
var _rule: TextureRect
var _subtitle: Label
var _rows: Control
var _menu: MenuList
var _motes: GPUParticles2D
var _shown := false
var _pause_was := false


## Creates the screen on the UI root (or the screenshot viewport) and shows it.
static func open(title: String, lines: Array, subtitle := "") -> MissionCompleteScreen:
	var s := MissionCompleteScreen.new()
	(Engine.get_main_loop() as SceneTree).root.add_child(s)
	s.show_complete(title, lines, subtitle)
	return s


func _init() -> void:
	layer = 55
	process_mode = Node.PROCESS_MODE_ALWAYS


## lines: Array of String (typed or not).
func show_complete(title: String, lines: Array, subtitle := "") -> void:
	if _layer == null:
		_layer = M.host(self)
		_build()
	_title.text = title.to_upper()
	_subtitle.text = subtitle
	_subtitle.visible = subtitle != ""
	_fill_rows(lines)
	_layout()
	_shown = true
	_root.visible = true
	GameUI.set_hud_visible(false)
	_pause_was = PauseMenu.enabled
	PauseMenu.enabled = false
	M.sound(&"mission_complete", 0.0)
	_animate_in(Shot.active())


func _build() -> void:
	_root = M.full_rect()
	_root.mouse_filter = Control.MOUSE_FILTER_STOP
	_root.visible = false
	_layer.add_child(_root)

	# A gentle dim and warm vignette over the world, then a pale golden light in the middle.
	_veil = ColorRect.new()
	_veil.set_anchors_preset(Control.PRESET_FULL_RECT)
	_veil.mouse_filter = Control.MOUSE_FILTER_IGNORE
	var sh := Shader.new()
	sh.code = """shader_type canvas_item;
uniform float amount = 1.0;
void fragment() {
	vec2 c = (UV - vec2(0.5, 0.47)) * vec2(1.0, 1.25);
	float d = length(c);
	float edge = smoothstep(0.25, 0.85, d);
	vec3 warm = vec3(0.09, 0.06, 0.03);
	COLOR = vec4(warm, (0.22 + edge * 0.45) * amount);
}"""
	var vm := ShaderMaterial.new()
	vm.shader = sh
	_veil.material = vm
	_root.add_child(_veil)

	var center := Control.new()
	center.mouse_filter = Control.MOUSE_FILTER_IGNORE
	M.center(center, Vector2(1920, 1080))
	_root.add_child(center)
	_rays = M.image(M.FX + "sun_flare.png", Vector2(1100, 1100))
	_rays.material = M.additive()
	_rays.pivot_offset = _rays.size * 0.5
	_rays.modulate = Color(1.0, 0.82, 0.55, 0.0)
	center.add_child(_rays)
	_light = M.image(M.FX + "soft_glow.png", Vector2(1500, 1150))
	_light.stretch_mode = TextureRect.STRETCH_SCALE
	_light.material = M.additive()
	_light.modulate = Color(1.0, 0.9, 0.72, 0.0)
	center.add_child(_light)
	_mist = M.image(M.MENUS + "complete_mist.png", Vector2(1040, 1060))
	_mist.stretch_mode = TextureRect.STRETCH_SCALE
	_mist.modulate.a = 0.0
	center.add_child(_mist)
	center.move_child(_mist, 0)  # under the rays and the warm glow
	_motes = M.particles(M.FX + "embers.png", 30, 9.0, true)
	var pm := _motes.process_material as ParticleProcessMaterial
	pm.emission_shape = ParticleProcessMaterial.EMISSION_SHAPE_BOX
	pm.emission_box_extents = Vector3(700, 60, 0)
	pm.direction = Vector3(0, -1, 0)
	pm.spread = 25.0
	pm.initial_velocity_min = 25.0
	pm.initial_velocity_max = 60.0
	pm.gravity = Vector3(0, -4, 0)
	pm.scale_min = 0.05
	pm.scale_max = 0.12
	pm.turbulence_enabled = true
	pm.turbulence_noise_strength = 4.0
	_motes.position = Vector2(960, 1060)
	_motes.modulate = Color(1, 0.9, 0.7, 0.0)
	center.add_child(_motes)

	_emblem_glow = M.image(M.FX + "soft_glow.png", Vector2(420, 420))
	_emblem_glow.material = M.additive()
	_emblem_glow.modulate = Color(1.0, 0.7, 0.35, 0.0)
	center.add_child(_emblem_glow)
	_emblem = M.image(M.MENUS + "emblem.png", Vector2(470, 327))
	_emblem.pivot_offset = _emblem.size * 0.5
	center.add_child(_emblem)
	_title = M.label("", M.CAPS, 78, M.INK, false)
	_title.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_title.size = Vector2(1400, 100)
	_title.add_theme_color_override("font_outline_color", Color(1.0, 0.95, 0.85, 0.5))
	_title.add_theme_constant_override("outline_size", 4)
	center.add_child(_title)
	_rule = M.image(M.TITLE + "divider.png", Vector2(560, 50))
	_rule.stretch_mode = TextureRect.STRETCH_SCALE
	center.add_child(_rule)
	_subtitle = M.label("", M.SERIF_ITALIC, 36, Color(0.24, 0.17, 0.1), false)
	_subtitle.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_subtitle.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART  # (it stays on the light plate)
	_subtitle.size = Vector2(760, 50)
	center.add_child(_subtitle)
	_rows = Control.new()
	_rows.mouse_filter = Control.MOUSE_FILTER_IGNORE
	center.add_child(_rows)

	_menu = MenuList.new()
	_menu.layout = MenuList.Layout.CENTER
	_menu.vine = false
	_menu.font_size = 40
	_menu.spacing = 78.0
	_menu.entry_height = 64.0
	_menu.entry_width = 520.0
	_menu.font_color = M.INK
	_menu.hover_color = HOVER
	_menu.setup([[&"continue", "Continue"], [&"title", "Return to Title"]])
	for id in [&"continue", &"title"]:
		var b := _menu.button(id)
		b.add_theme_color_override("font_shadow_color", Color(1.0, 0.95, 0.85, 0.35))
		b.add_theme_constant_override("shadow_outline_size", 4)
		b.add_theme_constant_override("shadow_offset_y", 0)
	_menu.button(&"title").add_theme_font_size_override("font_size", 30)
	_menu.chosen.connect(_on_chosen)
	center.add_child(_menu)


func _fill_rows(lines: Array) -> void:
	for c in _rows.get_children():
		c.queue_free()
	var y := 0.0
	for line in lines:
		var parts := _split(String(line))
		var icon := M.image(M.MENUS + _icon_for(parts[0]) + ".png", Vector2(54, 54), Vector2(0, y))
		_rows.add_child(icon)
		var l := M.label(parts[0], M.SERIF, 32, Color(0.22, 0.15, 0.08), false)
		l.position = Vector2(76, y + 6)
		_rows.add_child(l)
		if parts[1] != "":
			var v := M.label(parts[1], M.CAPS, 30, Color(0.2, 0.13, 0.06), false)
			v.position = Vector2(330, y + 8)
			v.size = Vector2(170, 44)
			v.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
			_rows.add_child(v)
		y += 66.0
	_rows.size = Vector2(500, maxf(y - 12.0, 0.0))


static func _split(line: String) -> Array[String]:
	for sep in ["\t", ": ", ":"]:
		var i := line.find(sep)
		if i > 0:
			return [line.substr(0, i).strip_edges(), line.substr(i + sep.length()).strip_edges()]
	return [line, ""]


static func _icon_for(label: String) -> String:
	var l := label.to_lower()
	if "time" in l or "min" in l or "day" in l:
		return "stat_time"
	if "people" in l or "villager" in l or "tribe" in l or "follower" in l:
		return "stat_people"
	return "stat_life"


## Stacks everything down the middle of the 1920x1080 layout.
func _layout() -> void:
	var y := 70.0
	_emblem.position = Vector2(960 - _emblem.size.x * 0.5, y)
	_emblem_glow.position = _emblem.position + _emblem.size * 0.5 - _emblem_glow.size * 0.5 + Vector2(0, -30)
	_rays.position = Vector2(960, y + 150) - _rays.size * 0.5
	y += _emblem.size.y + 4.0
	_title.position = Vector2(960 - _title.size.x * 0.5, y)
	y += 100.0
	_rule.position = Vector2(960 - _rule.size.x * 0.5, y - 10.0)
	y += 42.0
	if _subtitle.visible:
		_subtitle.position = Vector2(960 - _subtitle.size.x * 0.5, y)
		# (from the font: the label hasn't shaped its new text yet at this point)
		y += 34.0 + M.SERIF_ITALIC.get_multiline_string_size(_subtitle.text, HORIZONTAL_ALIGNMENT_CENTER, _subtitle.size.x, 36).y
	else:
		y += 20.0
	_rows.position = Vector2(960 - _rows.size.x * 0.5, y)
	y += _rows.size.y + 46.0
	_menu.position = Vector2(960 - _menu.entry_width * 0.5, y)
	_light.position = Vector2(960, (70.0 + y + 140.0) * 0.5 + 30.0) - _light.size * 0.5
	_mist.position = Vector2(960 - _mist.size.x * 0.5, 40.0)
	_mist.size.y = y + 190.0


func _animate_in(quick: bool) -> void:
	var items: Array[CanvasItem] = [_emblem, _title, _rule, _subtitle, _rows, _menu]
	var vm := _veil.material as ShaderMaterial
	if quick:
		vm.set_shader_parameter("amount", 1.0)
		_light.modulate.a = LIGHT
		_mist.modulate.a = MIST
		_rays.modulate.a = 0.16
		_emblem_glow.modulate.a = 0.55
		_motes.modulate.a = 0.8
		for it in items:
			it.modulate.a = 1.0
		_menu.focus(&"continue")
		return
	vm.set_shader_parameter("amount", 0.0)
	var t := create_tween().set_parallel(true).set_trans(Tween.TRANS_SINE).set_ease(Tween.EASE_OUT)
	t.tween_method(func(v: float) -> void: vm.set_shader_parameter("amount", v), 0.0, 1.0, 1.6)
	t.tween_property(_light, "modulate:a", LIGHT, 2.2)
	t.tween_property(_mist, "modulate:a", MIST, 1.8).set_delay(0.2)
	t.tween_property(_rays, "modulate:a", 0.16, 3.0).set_delay(0.6)
	t.tween_property(_motes, "modulate:a", 0.8, 3.0).set_delay(0.4)
	t.tween_property(_emblem_glow, "modulate:a", 0.55, 1.8).set_delay(0.6)
	_emblem.scale = Vector2.ONE * 0.82
	t.tween_property(_emblem, "scale", Vector2.ONE, 2.0).set_delay(0.5)
	var delay := 0.5
	for it in items:
		it.modulate.a = 0.0
		t.tween_property(it, "modulate:a", 1.0, 1.4).set_delay(delay)
		delay += 0.45 if it != _emblem else 0.9
	_menu.reveal(delay - 0.2, 0.25, 1.0)
	get_tree().create_timer(delay + 0.4, true).timeout.connect(func() -> void:
		if _shown:
			_menu.focus(&"continue"))


func _process(_delta: float) -> void:
	if not _shown:
		return
	var t := Time.get_ticks_msec() / 1000.0
	_rays.rotation = t * 0.03
	_emblem.rotation = sin(t * 0.6) * 0.008
	_emblem_glow.scale = Vector2.ONE * (1.0 + 0.05 * sin(t * 1.3))


func _on_chosen(id: StringName) -> void:
	if id == &"continue":
		_dismiss()
		continue_pressed.emit()
	else:
		return_pressed.emit()
		PauseMenu.quit_to_title()


func _dismiss() -> void:
	_shown = false
	PauseMenu.enabled = _pause_was
	GameUI.set_hud_visible(true)
	var t := create_tween().set_parallel(true).set_trans(Tween.TRANS_SINE)
	t.tween_property(_root, "modulate:a", 0.0, 1.0)
	t.chain().tween_callback(func() -> void:
		if _layer != self:
			_layer.queue_free()
		queue_free())


func _unhandled_input(event: InputEvent) -> void:
	if _shown and event.is_action_pressed(&"ui_cancel"):
		_menu.focus(&"continue")
		get_viewport().set_input_as_handled()
