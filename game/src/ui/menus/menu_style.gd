class_name MenuStyle
extends RefCounted
## The painted menu language shared by the title, loading, pause, settings and mission screens
## (art bible: art/jobs/_title_style.txt; approved mockups: art/mockups/take_b.png, menu5_*.png).
## Every texture is GPT-image art installed by art/tools/menu_assets.py; this file only arranges it.

const TITLE := "res://assets/ui/title/"
const MENUS := "res://assets/ui/menus/"
const FX := "res://assets/ui/fx/"
const CAPS := preload("res://assets/fonts/Cinzel.ttf")
const SERIF := preload("res://assets/fonts/CormorantGaramond.ttf")
const SERIF_ITALIC := preload("res://assets/fonts/CormorantGaramond-Italic.ttf")

const STONE := Color(0.93, 0.9, 0.84)
const STONE_DIM := Color(0.93, 0.9, 0.84, 0.62)
const GOLD := Color(1.0, 0.84, 0.52)
const GOLD_BRIGHT := Color(1.0, 0.93, 0.74)
const EMBER := Color(1.0, 0.54, 0.16)
const INK := Color(0.2, 0.14, 0.08)  ## dark text on the pale light of the mission-complete screen

static var _caps_spaced: FontVariation


static func tex(path: String) -> Texture2D:
	return load(path) if ResourceLoader.exists(path) else null


static func aspect(t: Texture2D) -> float:
	return t.get_height() / float(t.get_width()) if t else 0.25


static func additive() -> CanvasItemMaterial:
	var m := CanvasItemMaterial.new()
	m.blend_mode = CanvasItemMaterial.BLEND_MODE_ADD
	return m


## Cinzel with airy letter spacing, for small headings ("PAUSED", "SHAPING THE WORLD").
static func caps_spaced() -> FontVariation:
	if _caps_spaced == null:
		_caps_spaced = FontVariation.new()
		_caps_spaced.base_font = CAPS
		_caps_spaced.spacing_glyph = 5
	return _caps_spaced


static func label(text: String, font: Font, size: int, color: Color, shadow := true) -> Label:
	var l := Label.new()
	l.text = text
	l.add_theme_font_override("font", font)
	l.add_theme_font_size_override("font_size", size)
	l.add_theme_color_override("font_color", color)
	if shadow:
		l.add_theme_color_override("font_shadow_color", Color(0, 0, 0, 0.55))
		l.add_theme_constant_override("shadow_offset_y", 2)
		l.add_theme_constant_override("shadow_outline_size", 6)
	l.mouse_filter = Control.MOUSE_FILTER_IGNORE
	return l


static func image(path: String, size: Vector2, pos := Vector2.ZERO) -> TextureRect:
	var r := TextureRect.new()
	r.texture = tex(path)
	r.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	r.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_CENTERED
	r.size = size
	r.position = pos
	r.mouse_filter = Control.MOUSE_FILTER_IGNORE
	return r


## A full-rect Control that lets the mouse through (layout roots).
static func full_rect() -> Control:
	var c := Control.new()
	c.set_anchors_preset(Control.PRESET_FULL_RECT)
	c.mouse_filter = Control.MOUSE_FILTER_IGNORE
	return c


## Centres a fixed-size control on the 1920x1080 layout, whatever the window's aspect.
static func center(c: Control, size: Vector2, offset := Vector2.ZERO) -> void:
	c.anchor_left = 0.5
	c.anchor_right = 0.5
	c.anchor_top = 0.5
	c.anchor_bottom = 0.5
	c.offset_left = -size.x * 0.5 + offset.x
	c.offset_right = size.x * 0.5 + offset.x
	c.offset_top = -size.y * 0.5 + offset.y
	c.offset_bottom = size.y * 0.5 + offset.y


## The world behind a menu, dimmed and softly blurred (reads the screen; mipmaps give a cheap blur).
static func blur_backdrop(dim := 0.45, blur := 2.2) -> ColorRect:
	var r := ColorRect.new()
	r.set_anchors_preset(Control.PRESET_FULL_RECT)
	r.mouse_filter = Control.MOUSE_FILTER_STOP
	var sh := Shader.new()
	sh.code = """shader_type canvas_item;
uniform sampler2D screen_tex : hint_screen_texture, filter_linear_mipmap;
uniform float dim = 0.45;
uniform float blur = 2.2;
uniform float amount : hint_range(0.0, 1.0) = 1.0;
void fragment() {
	vec3 sharp = textureLod(screen_tex, SCREEN_UV, 0.0).rgb;
	vec3 soft = textureLod(screen_tex, SCREEN_UV, blur).rgb * 0.5
		+ textureLod(screen_tex, SCREEN_UV, blur + 1.0).rgb * 0.5;
	vec2 c = UV - 0.5;
	float vig = smoothstep(0.25, 0.85, length(c * vec2(1.0, 1.35)));
	vec3 night = vec3(0.02, 0.035, 0.07);
	vec3 col = mix(soft, night, dim + vig * 0.25);
	COLOR = vec4(mix(sharp, col, amount), 1.0);
}"""
	var m := ShaderMaterial.new()
	m.shader = sh
	m.set_shader_parameter("dim", dim)
	m.set_shader_parameter("blur", blur)
	r.material = m
	return r


static func sfx(id: StringName, volume_db := 0.0) -> void:
	Sfx.play(id, Vector3.INF, volume_db)


# --- Widgets ---------------------------------------------------------------------------------------

static func slider(value: float, steps := 0) -> HSlider:
	var s := HSlider.new()
	s.min_value = 0.0
	s.max_value = 1.0
	s.step = 1.0 / steps if steps > 0 else 0.01
	s.value = value
	s.focus_mode = Control.FOCUS_ALL
	var track := _slider_box(MENUS + "slider_track.png")
	var fill := _slider_box(MENUS + "slider_fill.png")
	s.add_theme_stylebox_override("slider", track)
	s.add_theme_stylebox_override("grabber_area", fill)
	s.add_theme_stylebox_override("grabber_area_highlight", fill)
	var knob := tex(TITLE + "slider_knob.png")
	if knob:
		s.add_theme_icon_override("grabber", knob)
		s.add_theme_icon_override("grabber_highlight", knob)
	s.add_theme_stylebox_override("focus", StyleBoxEmpty.new())
	return s


static func _slider_box(path: String) -> StyleBox:
	var t := tex(path)
	if t == null:
		return StyleBoxEmpty.new()
	var sb := StyleBoxTexture.new()
	sb.texture = t
	sb.texture_margin_left = 14
	sb.texture_margin_right = 14
	sb.content_margin_top = t.get_height() * 0.5
	sb.content_margin_bottom = t.get_height() * 0.5
	return sb


static func toggle(on: bool) -> TextureButton:
	var t := TextureButton.new()
	t.toggle_mode = true
	t.button_pressed = on
	t.texture_normal = tex(TITLE + "toggle_off.png")
	t.texture_pressed = tex(TITLE + "toggle_on.png")
	t.ignore_texture_size = true
	t.stretch_mode = TextureButton.STRETCH_KEEP_ASPECT_CENTERED
	t.size = Vector2(60, 60)
	t.focus_mode = Control.FOCUS_ALL
	return t


## A borderless text button in Cinzel that turns gold on hover and focus.
static func text_button(text: String, size: int, color := STONE) -> Button:
	var b := Button.new()
	b.text = text
	b.flat = true
	b.focus_mode = Control.FOCUS_ALL
	b.add_theme_font_override("font", CAPS)
	b.add_theme_font_size_override("font_size", size)
	for state in ["font_color", "font_pressed_color"]:
		b.add_theme_color_override(state, color)
	for state in ["font_hover_color", "font_focus_color", "font_hover_pressed_color"]:
		b.add_theme_color_override(state, GOLD)
	b.add_theme_color_override("font_shadow_color", Color(0, 0, 0, 0.6))
	b.add_theme_constant_override("shadow_offset_y", 2)
	b.add_theme_constant_override("shadow_outline_size", 8)
	var empty := StyleBoxEmpty.new()
	for sb in ["normal", "hover", "pressed", "focus", "disabled", "hover_pressed"]:
		b.add_theme_stylebox_override(sb, empty)
	return b


## A slow diagonal glint of light travelling across the gold of the logo every few seconds.
static func sheen_material(period := 7.0) -> ShaderMaterial:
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
	m.set_shader_parameter("period", period)
	return m


## Drifting particles from a 2x2 sprite sheet (embers, ash flakes), faded in and out over their life.
static func particles(path: String, amount: int, life: float, add := false) -> GPUParticles2D:
	var p := GPUParticles2D.new()
	p.amount = amount
	p.lifetime = life
	p.preprocess = life
	p.texture = tex(path)
	var mat := CanvasItemMaterial.new()
	mat.particles_animation = true
	mat.particles_anim_h_frames = 2
	mat.particles_anim_v_frames = 2
	if add:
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
	p.visibility_rect = Rect2(-2400, -2400, 4800, 4800)
	return p


## Where a menu's CanvasLayer content should live: inside `owner` normally, or in a new layer in the
## screenshot viewport while Shot is active (so `--shot` captures it).
static func host(owner: CanvasLayer) -> CanvasLayer:
	if not Shot.active():
		return owner
	var layer := CanvasLayer.new()
	layer.layer = owner.layer
	layer.process_mode = Node.PROCESS_MODE_ALWAYS
	Shot.ui_parent().add_child.call_deferred(layer)
	return layer


## Plays one of the menus' own sounds (assets/ui/menus/sfx/ID.ogg) on the SFX bus, also while paused.
## Silent under the same rules as Sfx (screenshots, --mute).
static func sound(id: StringName, volume_db := 0.0) -> void:
	if Sfx.is_muted():
		return
	var path := MENUS + "sfx/%s.ogg" % id
	var tree := Engine.get_main_loop() as SceneTree
	if tree == null or not ResourceLoader.exists(path):
		return
	var p := AudioStreamPlayer.new()
	p.stream = load(path)
	p.volume_db = volume_db
	p.bus = &"SFX" if AudioServer.get_bus_index(&"SFX") >= 0 else &"Master"
	p.process_mode = Node.PROCESS_MODE_ALWAYS
	p.finished.connect(p.queue_free)
	tree.root.add_child(p)
	p.play()
