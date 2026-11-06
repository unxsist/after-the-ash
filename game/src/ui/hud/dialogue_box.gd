extends Control
## The dialogue line (art/mockups/hud5_a.png). Three styles:
##   echo      the fallen god: no box; a face of light breathing above luminous italic words, centred low
##             on the screen over a soft dark haze, golden motes drifting up; letters fade in slowly
##   villager  a round painted portrait in a gold frame at the lower left, overlapping a night-blue glass
##             plate with the speaker's name, a hairline rule and the words typed out
##   system    a plain hint: upright words on the haze where the echo speaks, with a small gold star
## A click on the line (or Space, via GameUI) completes the typing, a second one ends the line. Lines
## end on their own after `duration` (or a reading time from the text length). `ended` fires at once
## when a line ends; the fade-out continues after it.

signal ended

const Kit := preload("res://src/ui/hud/hud_kit.gd")

## Characters per second while typing.
const TYPE_SPEED := {&"echo": 24.0, &"villager": 44.0, &"system": 60.0}
## Layout at the 1920x1080 base. The villager line sits at the lower left, clear of the spell bar
## (its orb starts at x 500, y 836); the echo's words sit centred just above the bar.
const PORTRAIT_C := Vector2(176, 800)   # from the bottom-left corner: x, and y from the top at 1080
const PORTRAIT_D := 232.0
const PLATE_X := 236.0
const PLATE_W := 640.0
const PLATE_BOTTOM := 254.0             # distance from the screen bottom
const ECHO_W := 880.0
const ECHO_BOTTOM := 322.0              # the echo's last line ends this far above the screen bottom
const ECHO_FACE := 205.0

var _style := &"villager"
var _active := false
var _t := 0.0
var _shown := 0.0
var _total := 0
var _speed := 40.0
var _hold := 0.0      # seconds the line stays (from its start)
var _typed := false
var _reveal: _Reveal
var _tween: Tween

# Villager
var _villager: Control
var _portrait_box: Control
var _portrait: TextureRect
var _plate: PanelContainer
var _name: Label
var _rule: TextureRect
var _text: RichTextLabel
var _bud: TextureRect
# Echo and system
var _echo: Control
var _haze: TextureRect
var _haze_core: TextureRect
var _face: TextureRect
var _face_glow: TextureRect
var _echo_text: RichTextLabel
var _flourish: TextureRect
var _star: TextureRect
var _motes: GPUParticles2D
var _echo_click: Control


func _init() -> void:
	name = "Dialogue"
	set_anchors_preset(Control.PRESET_FULL_RECT)
	mouse_filter = Control.MOUSE_FILTER_IGNORE
	_reveal = _Reveal.new()
	_build_villager()
	_build_echo()
	_villager.visible = false
	_echo.visible = false


# --- API -------------------------------------------------------------------------------------------

func show_line(speaker: String, text: String, portrait: Texture2D, style: StringName, duration: float) -> void:
	if _tween:
		_tween.kill()
	_style = style if style in [&"echo", &"villager", &"system"] else &"villager"
	_active = true
	_t = 0.0
	_typed = false
	_total = text.length()
	_speed = TYPE_SPEED[_style]
	var type_time := _total / _speed
	if duration > 0.0:
		_hold = maxf(duration, minf(type_time, duration * 0.7) + 0.8)
		_speed = maxf(_speed, _total / maxf(duration * 0.7, 0.1))
	else:
		_hold = type_time + 1.6 + _total * 0.035
	_shown = 0.0
	_reveal.shown = 0.0
	var bb := "[reveal]%s[/reveal]" % text.replace("[", "[lb]")
	var group: Control
	if _style == &"villager":
		_echo.visible = false
		group = _villager
		_name.text = speaker
		_name.visible = speaker != ""
		_rule.visible = speaker != ""
		_reveal.soft = 2.5
		_reveal.rise = 0.0
		_text.text = bb
		_set_portrait(portrait)
		_bud.modulate.a = 0.0
	else:
		_villager.visible = false
		group = _echo
		var echo := _style == &"echo"
		_reveal.soft = 7.0 if echo else 3.0
		_reveal.rise = 4.0 if echo else 0.0
		_echo_text.text = bb
		_style_echo_text(echo)
		_face.texture = portrait if portrait and echo else Kit.tex(Kit.PORTRAITS + "echo.png")
		# M8 sacred: when the god's own face of light hangs over its head on camera, the words stand alone.
		var show_face := echo and not SacredSite.echo_in_view and not Opening.words_alone
		_face.visible = show_face
		_face_glow.visible = show_face
		_motes.emitting = show_face and not Kit.quick()
		_motes.visible = show_face
		_star.visible = not echo
	group.visible = true
	_layout()
	if Kit.quick():
		group.modulate.a = 1.0
		_shown = _total
		_reveal.shown = _total + _reveal.soft
		_typed = true
		_bud.modulate.a = 1.0
	elif is_inside_tree():
		group.modulate.a = 0.0
		_tween = create_tween()
		_tween.tween_property(group, "modulate:a", 1.0, 0.7 if _style == &"echo" else 0.3) \
				.set_trans(Tween.TRANS_SINE)
	else:
		group.modulate.a = 1.0


## Completes the typing; if it is complete, ends the line.
func skip() -> void:
	if not _active:
		return
	if not _typed:
		_shown = _total
		_reveal.shown = _total + _reveal.soft
		_typed = true
	else:
		end_line(true)


func end_line(fade := true) -> void:
	if not _active:
		return
	_active = false
	var group := _villager if _style == &"villager" else _echo
	_motes.emitting = false
	if _tween:
		_tween.kill()
	if fade and not Kit.quick() and is_inside_tree():
		_tween = create_tween()
		_tween.tween_property(group, "modulate:a", 0.0, 0.9 if _style == &"echo" else 0.35) \
				.set_trans(Tween.TRANS_SINE)
		_tween.tween_callback(func() -> void: group.visible = false)
	else:
		group.visible = false
	ended.emit()


func is_active() -> bool:
	return _active


# --- Behaviour -------------------------------------------------------------------------------------

func _process(delta: float) -> void:
	var breath := 0.5 + 0.5 * sin(Time.get_ticks_msec() * 0.001 * 1.25)
	if _echo.visible and _face.visible:
		_face.modulate.a = 0.6 + 0.2 * breath
		_face.scale = Vector2.ONE * (1.0 + 0.018 * breath)
		_face_glow.modulate.a = 0.14 + 0.12 * breath
	if _villager.visible and _typed:
		_bud.modulate.a = lerpf(_bud.modulate.a, 0.55 + 0.45 * breath, 1.0 - exp(-delta * 6.0))
	if _villager.visible or _echo.visible:
		_layout()
	if not _active:
		return
	_t += delta
	if not _typed:
		_shown = minf(_shown + delta * _speed, _total)
		_reveal.shown = _shown
		if _shown >= _total:
			_typed = true
	else:
		_reveal.shown = minf(_reveal.shown + delta * _speed, _total + _reveal.soft)
	if _t >= _hold:
		end_line(true)


func _on_click(event: InputEvent) -> void:
	var mb := event as InputEventMouseButton
	if mb and mb.pressed and mb.button_index == MOUSE_BUTTON_LEFT:
		skip()
		accept_event()


# --- Building --------------------------------------------------------------------------------------

func _build_villager() -> void:
	_villager = Control.new()
	_villager.name = "Villager"
	_villager.set_anchors_preset(Control.PRESET_FULL_RECT)
	_villager.mouse_filter = Control.MOUSE_FILTER_IGNORE
	add_child(_villager)

	_plate = PanelContainer.new()
	_plate.mouse_filter = Control.MOUSE_FILTER_STOP
	_plate.mouse_default_cursor_shape = Control.CURSOR_POINTING_HAND
	_plate.gui_input.connect(_on_click)
	_plate.add_theme_stylebox_override("panel",
			Kit.plate("talk_plate.png", Vector4i(40, 50, 70, 50), Vector4(92, 26, 52, 30)))
	_villager.add_child(_plate)
	var box := VBoxContainer.new()
	box.mouse_filter = Control.MOUSE_FILTER_IGNORE
	box.add_theme_constant_override("separation", 0)
	_plate.add_child(box)
	_name = Kit.caption("", Kit.CAPS, 27, Kit.GOLD)
	box.add_child(_name)
	_rule = TextureRect.new()
	_rule.texture = Kit.hud_tex("name_rule.png")
	_rule.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	_rule.stretch_mode = TextureRect.STRETCH_SCALE
	_rule.custom_minimum_size = Vector2(340, 7)
	_rule.size_flags_horizontal = Control.SIZE_SHRINK_BEGIN
	_rule.mouse_filter = Control.MOUSE_FILTER_IGNORE
	box.add_child(_rule)
	var gap := Control.new()
	gap.custom_minimum_size = Vector2(0, 6)
	gap.mouse_filter = Control.MOUSE_FILTER_IGNORE
	box.add_child(gap)
	_text = _rich(Kit.lining(Kit.SERIF_ITALIC), 28, Kit.STONE)
	_text.custom_minimum_size = Vector2(PLATE_W - 144, 0)
	box.add_child(_text)

	_bud = Kit.sprite(Kit.TITLE + "menu_bud.png", Vector2.ZERO, Vector2(30, 33))
	_bud.modulate.a = 0.0
	_villager.add_child(_bud)

	_portrait_box = Control.new()
	_portrait_box.size = Vector2(PORTRAIT_D, PORTRAIT_D) / 0.8
	_portrait_box.pivot_offset = _portrait_box.size * 0.5
	_portrait_box.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_villager.add_child(_portrait_box)
	var c := _portrait_box.size * 0.5
	var shade := Kit.sprite(Kit.FX + "soft_glow.png", c + Vector2(0, 6), Vector2(PORTRAIT_D, PORTRAIT_D) * 1.25)
	shade.material = _luma_alpha_material()
	shade.modulate = Color(0.0, 0.0, 0.02, 0.55)
	_portrait_box.add_child(shade)
	_portrait = Kit.sprite("", c, Vector2(PORTRAIT_D, PORTRAIT_D) * 1.02)
	var pm := ShaderMaterial.new()
	pm.shader = Kit.shader("portrait", PORTRAIT_SHADER)
	_portrait.material = pm
	_portrait_box.add_child(_portrait)
	_portrait_box.add_child(Kit.sprite(Kit.DIR + "portrait_frame.png", c, _portrait_box.size))


func _build_echo() -> void:
	_echo = Control.new()
	_echo.name = "Echo"
	_echo.set_anchors_preset(Control.PRESET_FULL_RECT)
	_echo.mouse_filter = Control.MOUSE_FILTER_IGNORE
	add_child(_echo)

	_haze = TextureRect.new()
	_haze.texture = Kit.hud_tex("echo_haze.png")
	_haze.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	_haze.stretch_mode = TextureRect.STRETCH_SCALE
	_haze.modulate = Color(0.008, 0.012, 0.03, 0.9)
	_haze.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_echo.add_child(_haze)
	_haze_core = TextureRect.new()
	_haze_core.texture = _haze.texture
	_haze_core.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	_haze_core.stretch_mode = TextureRect.STRETCH_SCALE
	_haze_core.modulate = Color(0.008, 0.012, 0.03, 0.55)
	_haze_core.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_echo.add_child(_haze_core)

	_face_glow = Kit.sprite(Kit.FX + "soft_glow.png", Vector2.ZERO, Vector2(ECHO_FACE, ECHO_FACE) * 1.9)
	_face_glow.material = Kit.additive()
	_face_glow.modulate = Color(1.0, 0.78, 0.42, 0.2)
	_echo.add_child(_face_glow)
	_face = Kit.sprite(Kit.PORTRAITS + "echo.png", Vector2.ZERO, Vector2(ECHO_FACE, ECHO_FACE))
	var fm := ShaderMaterial.new()
	fm.shader = Kit.shader("echo_face", ECHO_FACE_SHADER)
	_face.material = fm
	_echo.add_child(_face)

	_motes = _make_motes()
	_echo.add_child(_motes)

	_star = Kit.sprite(Kit.DIR + "icon_info.png", Vector2.ZERO, Vector2(34, 34))
	_echo.add_child(_star)

	_echo_text = _rich(Kit.lining(Kit.SERIF_ITALIC), 36, Kit.GOLD_PALE)
	_echo_text.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_echo_text.custom_minimum_size = Vector2(ECHO_W, 0)
	_echo.add_child(_echo_text)

	_flourish = Kit.sprite(Kit.DIR + "echo_flourish.png", Vector2.ZERO, Vector2(380, 60))
	_flourish.material = Kit.additive()
	_echo.add_child(_flourish)

	_echo_click = Control.new()
	_echo_click.mouse_filter = Control.MOUSE_FILTER_STOP
	_echo_click.gui_input.connect(_on_click)
	_echo.add_child(_echo_click)


func _rich(font: Font, font_size: int, color: Color) -> RichTextLabel:
	var r := RichTextLabel.new()
	r.bbcode_enabled = true
	r.fit_content = true
	r.scroll_active = false
	r.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	r.mouse_filter = Control.MOUSE_FILTER_IGNORE
	r.add_theme_font_override("normal_font", font)
	r.add_theme_font_size_override("normal_font_size", font_size)
	r.add_theme_color_override("default_color", color)
	r.add_theme_color_override("font_shadow_color", Color(0.01, 0.02, 0.05, 0.75))
	r.add_theme_constant_override("shadow_offset_x", 0)
	r.add_theme_constant_override("shadow_offset_y", 2)
	r.add_theme_constant_override("shadow_outline_size", 7)
	r.add_theme_constant_override("line_separation", -2)
	r.install_effect(_reveal)
	return r


func _style_echo_text(echo: bool) -> void:
	_echo_text.add_theme_font_override("normal_font", Kit.lining(Kit.SERIF_ITALIC if echo else Kit.SERIF))
	_echo_text.add_theme_font_size_override("normal_font_size", 38 if echo else 32)
	_echo_text.add_theme_color_override("default_color", Kit.GOLD_PALE if echo else Kit.STONE)
	# A soft dark halo behind every letter keeps them legible over a bright world.
	_echo_text.add_theme_color_override("font_shadow_color", Color(0.01, 0.015, 0.04, 0.85))
	_echo_text.add_theme_constant_override("shadow_outline_size", 12 if echo else 9)
	_echo_text.add_theme_constant_override("shadow_offset_y", 1)


func _set_portrait(t: Texture2D) -> void:
	_portrait.texture = t
	_portrait_box.visible = t != null


func _make_motes() -> GPUParticles2D:
	var p := GPUParticles2D.new()
	p.amount = 22
	p.lifetime = 4.5
	p.texture = Kit.hud_tex("echo_motes.png")
	var mat := CanvasItemMaterial.new()
	mat.blend_mode = CanvasItemMaterial.BLEND_MODE_ADD
	mat.particles_animation = true
	mat.particles_anim_h_frames = 2
	mat.particles_anim_v_frames = 2
	p.material = mat
	var pm := ParticleProcessMaterial.new()
	pm.anim_offset_max = 1.0
	pm.emission_shape = ParticleProcessMaterial.EMISSION_SHAPE_SPHERE
	pm.emission_sphere_radius = ECHO_FACE * 0.45
	pm.direction = Vector3(0, -1, 0)
	pm.spread = 30.0
	pm.initial_velocity_min = 8.0
	pm.initial_velocity_max = 22.0
	pm.gravity = Vector3(0, -4, 0)
	pm.scale_min = 0.08
	pm.scale_max = 0.2
	pm.turbulence_enabled = true
	pm.turbulence_noise_strength = 2.0
	var fade := Gradient.new()
	fade.set_color(0, Color(1, 0.9, 0.6, 0))
	fade.set_color(1, Color(1, 0.9, 0.6, 0))
	fade.add_point(0.2, Color(1, 0.9, 0.6, 0.9))
	fade.add_point(0.7, Color(1, 0.85, 0.5, 0.6))
	var ramp := GradientTexture1D.new()
	ramp.gradient = fade
	pm.color_ramp = ramp
	p.process_material = pm
	p.emitting = false
	p.visibility_rect = Rect2(-600, -600, 1200, 1200)
	return p


## Places everything for the current line (after the text has wrapped).
func _layout() -> void:
	if not is_inside_tree():
		return
	var view := get_viewport_rect().size
	if _style == &"villager":
		var plate_w := PLATE_W
		var x := PLATE_X if _portrait_box.visible else 48.0
		_plate.add_theme_stylebox_override("panel", Kit.plate("talk_plate.png", Vector4i(40, 50, 70, 50),
				Vector4(92 if _portrait_box.visible else 48, 24, 54, 42)))
		_text.custom_minimum_size.x = plate_w - (146.0 if _portrait_box.visible else 102.0)
		_plate.reset_size()
		var ms := _plate.get_combined_minimum_size()
		_plate.size = Vector2(plate_w, ms.y)
		_plate.position = Vector2(x, view.y - PLATE_BOTTOM - ms.y)
		# The "continue" bud rests in the bottom margin, left of the corner ornament.
		_bud.position = _plate.position + Vector2(plate_w - 104, ms.y - 40)
		# The portrait sits on the plate's left end, a little below its middle.
		var pc := Vector2(PORTRAIT_C.x, _plate.position.y + ms.y * 0.5 + 34.0)
		_portrait_box.position = pc - _portrait_box.size * 0.5
	else:
		_echo_text.reset_size()
		var th := _echo_text.get_content_height()
		var bottom := view.y - ECHO_BOTTOM
		var cx := view.x * 0.5
		_echo_text.size = Vector2(ECHO_W, th)
		_echo_text.position = Vector2(cx - ECHO_W * 0.5, bottom - th)
		_flourish.position = Vector2(cx, bottom + 22) - _flourish.size * 0.5
		var top := bottom - th
		var face_c := Vector2(cx, top - ECHO_FACE * 0.5 + 18.0)
		_face.position = face_c - _face.size * 0.5
		_face_glow.position = face_c - _face_glow.size * 0.5
		_motes.position = face_c
		_star.position = Vector2(cx, top - 26) - _star.size * 0.5
		var lines_w := minf(ECHO_W, _echo_text.get_content_width() + 160.0)
		var haze_top := (face_c.y - ECHO_FACE * 0.35) if _style == &"echo" and _face.visible else (top - 60.0)  # M8 sacred
		var haze_h := bottom + 60.0 - haze_top
		_haze.size = Vector2(maxf(lines_w, 640.0) * 1.5, haze_h * 1.5)
		_haze.position = Vector2(cx, (haze_top + bottom + 60.0) * 0.5) - _haze.size * 0.5
		_haze_core.size = Vector2(lines_w * 1.25, th * 2.6 + 40.0)
		_haze_core.position = Vector2(cx, bottom - th * 0.5 + 8.0) - _haze_core.size * 0.5
		_echo_click.position = _echo_text.position - Vector2(0, 20)
		_echo_click.size = _echo_text.size + Vector2(0, 50)


func _luma_alpha_material() -> ShaderMaterial:
	var m := ShaderMaterial.new()
	m.shader = Kit.shader("luma_alpha", LUMA_ALPHA_SHADER)
	return m


## Painted glows on black used as soft dark shadows: brightness becomes alpha.
const LUMA_ALPHA_SHADER := """shader_type canvas_item;
void fragment() {
	vec4 c = texture(TEXTURE, UV);
	COLOR = vec4(COLOR.rgb, COLOR.a * dot(c.rgb, vec3(0.333)));
}"""

## The portrait inside its round frame: a clean circle, its painted edge hidden under the gold.
const PORTRAIT_SHADER := """shader_type canvas_item;
void fragment() {
	vec4 c = texture(TEXTURE, UV);
	float r = length(UV - 0.5);
	c.a *= smoothstep(0.5, 0.488, r);
	COLOR = c * COLOR;
}"""

## The echo's face of light: additive, breathing, with its edges dissolving into the dark.
const ECHO_FACE_SHADER := """shader_type canvas_item;
render_mode blend_add;
void fragment() {
	vec4 c = texture(TEXTURE, UV);
	float r = length(UV - 0.5);
	float edge = smoothstep(0.5, 0.36, r);
	float shimmer = 0.92 + 0.08 * sin(TIME * 1.7 + UV.y * 14.0);
	COLOR = vec4(c.rgb * edge * shimmer * COLOR.a * COLOR.rgb, 1.0);
}"""


## Letters fade in (and the echo's rise a little) as the typing reaches them.
class _Reveal extends RichTextEffect:
	var bbcode := "reveal"
	var shown := 0.0
	var soft := 3.0
	var rise := 0.0

	func _process_custom_fx(fx: CharFXTransform) -> bool:
		var a := clampf((shown - float(fx.relative_index)) / soft, 0.0, 1.0)
		fx.color.a *= a
		fx.offset.y += (1.0 - a) * rise
		return true
