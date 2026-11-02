class_name ControlsPage
extends Control
## The controls reference (art/mockups/menu5_controls.png): two columns of painted glyphs (mouse buttons,
## pale stone key caps) with a caption and a short italic description. Read-only. Shown on the settings
## screen's Controls tab and from the pause menu. Set `size` (and `compact`), add it, then call build().

const M := preload("res://src/ui/menus/menu_style.gd")
## [glyph, action, how]; a glyph is a mouse image id or key rows ("W|A S D" = W above A S D). "how" is
## left out where the key caps already say it.
# M7 spells: seven spells on 1-7 (out of reach, Liora walks there first), totems on 8 9 0, the spirit glide.
const LEFT := [
	["mouse_left", "Walk Liora", "click the land"],
	["mouse_left", "Spirit glide", "double-click the land"],
	["keys:1 – 7", "Choose a spell", "click to cast; she walks in reach"],
	["keys:8 9 0", "Totems and prayer", ""],
	["mouse_right", "Put a spell away", "right click, or Esc; stops her"],
	["mouse_right", "Turn and tilt", "right-drag"],
	["keys:F Home", "Find Liora", "F follows, Home jumps"],
	["keys:Esc", "Pause", "menu, settings, controls"],
]
const RIGHT := [
	["mouse_drag", "Move across the world", "drag, or middle-drag"],
	["mouse_wheel", "Descend and rise", "scroll or pinch"],
	["keys:W A S D", "Move the view", ""],
	["keys:Q E Z X", "Turn and tilt", "Q E turn, Z X tilt"],
	["keys:[ ]", "Slower or faster days", ""],
	["keys:V", "Cinematic tour", "any key returns"],
	["keys:F12", "Keep a picture", "saved in Pictures"],
	["keys:F11 F9", "Fullscreen, frame timing", "F9 for reporting stutters"],
]

## One line per row, action then how (inside the settings panel, under its tabs).
var compact := false


func _init() -> void:
	mouse_filter = Control.MOUSE_FILTER_IGNORE


func build() -> void:
	for c in get_children():
		c.queue_free()
	var col_w := size.x * 0.5
	var row_h := size.y / LEFT.size()
	for col in 2:
		var rows: Array = LEFT if col == 0 else RIGHT
		for i in rows.size():
			_row(rows[i], Vector2(col * col_w, i * row_h), Vector2(col_w, row_h))


func _row(spec: Array, pos: Vector2, area: Vector2) -> void:
	var glyph_w := 170.0 if compact else 190.0
	var gh := minf(area.y - 8.0, 46.0 if compact else 60.0)
	var glyph := _glyph(String(spec[0]), gh)
	glyph.position = pos + Vector2(glyph_w - glyph.size.x - 20.0, (area.y - glyph.size.y) * 0.5)
	add_child(glyph)
	var how := String(spec[2])
	var x := pos.x + glyph_w + 2.0
	if compact:
		var cap := M.label(String(spec[1]), M.CAPS, 21, M.GOLD)
		cap.position = Vector2(x, pos.y + (area.y - 30.0) * 0.5)
		add_child(cap)
		if how != "":
			var w := M.CAPS.get_string_size(cap.text, HORIZONTAL_ALIGNMENT_LEFT, -1, 21).x
			var desc := M.label("·  " + how, M.SERIF_ITALIC, 25, M.STONE)
			desc.position = Vector2(x + w + 12.0, pos.y + (area.y - 34.0) * 0.5)
			add_child(desc)
		return
	var cap2 := M.label(String(spec[1]), M.CAPS, 24, M.GOLD)
	if how == "":
		cap2.position = Vector2(x, pos.y + (area.y - 32.0) * 0.5)
		add_child(cap2)
		return
	var desc2 := M.label(how, M.SERIF_ITALIC, 27, M.STONE)
	var y0 := pos.y + (area.y - 62.0) * 0.5
	cap2.position = Vector2(x, y0)
	desc2.position = Vector2(x, y0 + 29.0)
	add_child(cap2)
	add_child(desc2)


## A mouse image, or rows of key caps with their letters set in Cinzel on the stone.
func _glyph(id: String, h: float) -> Control:
	if not id.begins_with("keys:"):
		var r := M.image(M.MENUS + id + ".png", Vector2(h * 1.35, h))
		return r
	var lines := id.substr(5).split("|")
	var box := Control.new()
	box.mouse_filter = Control.MOUSE_FILTER_IGNORE
	var rows := lines.size()
	var cap := minf(h / rows * 1.0, 46.0) if rows > 1 else minf(h * 0.78, 46.0)
	var gap := 3.0
	var width := 0.0
	var built: Array = []
	for line in lines:
		var keys := line.split(" ")
		var row: Array[Control] = []
		var w := 0.0
		for k in keys:
			var wide := k.length() > 1 and k != "–"
			var key := _key(k, cap, wide)
			row.append(key)
			w += key.size.x + gap
		built.append(row)
		width = maxf(width, w - gap)
	for li in built.size():
		var row: Array = built[li]
		var w := 0.0
		for key in row:
			w += (key as Control).size.x + gap
		var x := (width - (w - gap)) * 0.5
		for key in row:
			(key as Control).position = Vector2(x, li * (cap + gap))
			box.add_child(key)
			x += (key as Control).size.x + gap
	box.size = Vector2(width, built.size() * (cap + gap) - gap)
	return box


func _key(text: String, cap: float, wide: bool) -> Control:
	var tex := M.tex(M.MENUS + ("key_cap_wide.png" if wide else "key_cap.png"))
	var r := TextureRect.new()
	r.texture = tex
	r.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	r.stretch_mode = TextureRect.STRETCH_SCALE
	r.size = Vector2(cap * (1.85 if wide else 1.03), cap)
	r.mouse_filter = Control.MOUSE_FILTER_IGNORE
	# Cinzel has no brackets; symbols are set in Garamond.
	var letters := text.to_upper() != text.to_lower() or text.is_valid_int()
	var l := M.label(text, M.CAPS if letters else M.SERIF, int(cap * (0.46 if letters else 0.62)), M.INK, false)
	l.set_anchors_preset(Control.PRESET_FULL_RECT)
	l.offset_top = -cap * 0.05
	l.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	l.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	r.add_child(l)
	return r
