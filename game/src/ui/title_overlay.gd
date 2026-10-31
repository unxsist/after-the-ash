class_name TitleOverlay
extends CanvasLayer
## The title card over the drifting planet, and a quiet controls hint. The title fades on the first
## input; the hint lingers a little longer. H shows the hint again.

const LOGO := "res://assets/ui/logo.png"
const SERIF := preload("res://assets/fonts/CormorantGaramond.ttf")
const SERIF_ITALIC := preload("res://assets/fonts/CormorantGaramond-Italic.ttf")
const CAPS := preload("res://assets/fonts/Cinzel.ttf")

var _title: Control
var _hint: Label
var _title_gone := false
var _hint_timer := 0.0


func _ready() -> void:
	layer = 10
	var root := Control.new()
	root.set_anchors_preset(Control.PRESET_FULL_RECT)
	root.mouse_filter = Control.MOUSE_FILTER_IGNORE
	add_child(root)

	var box := VBoxContainer.new()
	box.set_anchors_preset(Control.PRESET_CENTER_TOP)
	box.anchor_left = 0.5
	box.anchor_right = 0.5
	box.anchor_top = 0.08
	box.grow_horizontal = Control.GROW_DIRECTION_BOTH
	box.alignment = BoxContainer.ALIGNMENT_CENTER
	box.mouse_filter = Control.MOUSE_FILTER_IGNORE
	box.add_theme_constant_override("separation", 6)
	root.add_child(box)
	_title = box

	if ResourceLoader.exists(LOGO):
		var logo := TextureRect.new()
		logo.texture = load(LOGO)
		logo.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
		logo.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_CENTERED
		var tex_size: Vector2 = logo.texture.get_size()
		var w := minf(820.0, get_viewport().get_visible_rect().size.x * 0.5)
		logo.custom_minimum_size = Vector2(w, w * tex_size.y / tex_size.x)
		logo.mouse_filter = Control.MOUSE_FILTER_IGNORE
		box.add_child(logo)
	else:
		var name_label := _label("AFTER THE ASH", CAPS, 76, Color(0.96, 0.93, 0.86))
		name_label.add_theme_constant_override("outline_size", 0)
		box.add_child(name_label)
	var sub := _label("Bring a dead world back to life.", SERIF_ITALIC, 30, Color(0.92, 0.9, 0.84, 0.9))
	box.add_child(sub)

	_hint = _label("Drag to turn the world   ·   Scroll to descend   ·   Q / E to turn   ·   [ ] time   ·   P pause   ·   F12 screenshot",
		SERIF, 22, Color(0.95, 0.93, 0.88, 0.85))
	_hint.set_anchors_preset(Control.PRESET_CENTER_BOTTOM)
	_hint.anchor_left = 0.0
	_hint.anchor_right = 1.0
	_hint.offset_top = -64
	_hint.offset_bottom = -28
	root.add_child(_hint)
	_hint_timer = 14.0


func _label(text: String, font: Font, size: int, color: Color) -> Label:
	var l := Label.new()
	l.text = text
	l.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	l.add_theme_font_override("font", font)
	l.add_theme_font_size_override("font_size", size)
	l.add_theme_color_override("font_color", color)
	l.add_theme_color_override("font_shadow_color", Color(0, 0, 0, 0.55))
	l.add_theme_constant_override("shadow_offset_x", 0)
	l.add_theme_constant_override("shadow_offset_y", 2)
	l.add_theme_constant_override("shadow_outline_size", 10)
	l.mouse_filter = Control.MOUSE_FILTER_IGNORE
	return l


func _input(event: InputEvent) -> void:
	if event is InputEventKey and event.pressed and (event as InputEventKey).physical_keycode == KEY_H:
		_hint_timer = 10.0
		create_tween().tween_property(_hint, "modulate:a", 1.0, 0.6)
		return
	var acted: bool = (event is InputEventMouseButton and event.pressed) or (event is InputEventKey and event.pressed)
	if acted and not _title_gone:
		_title_gone = true
		create_tween().tween_property(_title, "modulate:a", 0.0, 2.5).set_trans(Tween.TRANS_SINE)


func _process(delta: float) -> void:
	if _hint_timer > 0.0:
		_hint_timer -= delta
		if _hint_timer <= 0.0:
			create_tween().tween_property(_hint, "modulate:a", 0.0, 3.0)
