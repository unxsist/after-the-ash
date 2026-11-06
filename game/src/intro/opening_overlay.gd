class_name OpeningOverlay
extends Node
## The opening's 2D layer (src/intro/opening.gd): the black it starts in, the letterbox, the painted memory of the fall
## (assets/ui/opening/fall_*.jpg, GPT-image panels from  shown full screen with slow
## Ken Burns moves and soft dissolves, ash falling over the grey panels, a gold veil at the memory's edges, and the
## "hold to skip" ring (the spell bar's painted slot ring, filling clockwise from its ember). Like the camera, all of
## it is a function of the opening's clock (apply_at). Under the dialogue layer (9), so the echo's words show over
## the black and the panels; the ring sits above everything.

const DIR := "res://assets/ui/opening/"
const LAYER := 8
const RING_LAYER := 12
const RING := "res://assets/ui/spells/slot_ring.png"
const ASH := "res://assets/ui/fx/ash_flakes.png"
const SERIF_ITALIC := preload("res://assets/fonts/CormorantGaramond-Italic.ttf")
const STONE := Color(0.93, 0.9, 0.84)
const GOLD := Color(1.0, 0.78, 0.42)

## After Begin the world fades to black over this long; the black opens on space between these times.
const TO_BLACK := 1.4
const BLACK_OPEN := [8.5, 11.5]
## The letterbox (fraction of the screen height per bar): in under the black, out as the camera rises.
const BARS := 0.105
const BARS_OUT := [84.5, 87.0]
## Slow moves over the panels: [from, to, zoom from, zoom to, centre from, centre to] (centre in image fractions).
## Panels 2 and 3 share one, so the green valley and the grey one dissolve in place.
const TRACKS := {
	&"planet": [22.5, 31.5, 1.0, 1.1, Vector2(0.5, 0.49), Vector2(0.5, 0.46)],
	&"valley": [30.0, 43.5, 1.05, 1.2, Vector2(0.4, 0.52), Vector2(0.55, 0.47)],
	&"roots": [41.5, 48.0, 1.06, 1.3, Vector2(0.42, 0.56), Vector2(0.3, 0.68)],
}
## The panels in order: each fades in over [t_in, full] on top of the one before (which then goes); the last fades
## out over `out` to the descent. A missing file leaves the one before it up.
const PANELS := [
	{file = "fall_1.jpg", t_in = 22.5, full = 25.0, track = &"planet"},
	{file = "fall_2.jpg", t_in = 30.0, full = 31.5, track = &"valley"},
	{file = "fall_3.jpg", t_in = 36.5, full = 39.0, track = &"valley"},
	{file = "fall_4.jpg", t_in = 41.5, full = 43.0, track = &"roots", out = [46.0, 48.0]},
]
## Ash falling over the grey panels, and the gold veil at the memory's edges: [rise from, full, fall from, gone].
const ASH_TIME := [37.0, 39.5, 45.8, 47.8]
const VEILS := [[21.8, 23.6, 25.5, 0.22], [45.5, 47.0, 48.6, 0.16]]

var opening: Node

var _layer: CanvasLayer
var _ring_layer: CanvasLayer
var _panels: Control
var _tex: Array[Texture2D] = []
var _ash: GPUParticles2D
var _veil: ColorRect
var _black: ColorRect
var _bars: Array[ColorRect] = []
var _ring: Control
var _ring_bar: TextureProgressBar
var _t := 0.0
var _dip := 0.0
var _black_t := 0.0  # the black the clock asks for (the dip goes over it)
var _ring_alpha := 0.0
var _ring_want := false
var _done := false


func _ready() -> void:
	name = "OpeningOverlay"
	var parent := Shot.ui_parent()
	_layer = CanvasLayer.new()
	_layer.layer = LAYER
	parent.add_child(_layer)
	_ring_layer = CanvasLayer.new()
	_ring_layer.layer = RING_LAYER
	parent.add_child(_ring_layer)
	tree_exiting.connect(func() -> void:
		for l in [_layer, _ring_layer]:
			if is_instance_valid(l):
				l.queue_free())
	var root := _full(Control.new())
	_layer.add_child(root)
	for p: Dictionary in PANELS:
		_tex.append(MenuStyle.tex(DIR + String(p.file)))
	_panels = _full(Control.new())
	_panels.draw.connect(_draw_panels)
	root.add_child(_panels)
	_ash = MenuStyle.particles(ASH, 90, 14.0, false)
	_ash.position = Vector2(960, -40)
	var am := _ash.process_material as ParticleProcessMaterial
	am.emission_shape = ParticleProcessMaterial.EMISSION_SHAPE_BOX
	am.emission_box_extents = Vector3(1100, 30, 0)
	am.direction = Vector3(0.18, 1, 0)
	am.spread = 14.0
	am.initial_velocity_min = 38.0
	am.initial_velocity_max = 90.0
	am.gravity = Vector3(2, 6, 0)
	am.angular_velocity_min = -30.0
	am.angular_velocity_max = 30.0
	am.scale_min = 0.05
	am.scale_max = 0.13
	am.turbulence_enabled = true
	am.turbulence_noise_strength = 4.0
	_ash.modulate = Color(0.95, 0.92, 0.88, 0.0)
	root.add_child(_ash)
	_veil = _full(ColorRect.new())
	_veil.color = GOLD
	_veil.material = MenuStyle.additive()
	_veil.modulate.a = 0.0
	root.add_child(_veil)
	for i in 2:
		var bar := ColorRect.new()
		bar.color = Color.BLACK
		bar.mouse_filter = Control.MOUSE_FILTER_IGNORE
		root.add_child(bar)
		_bars.append(bar)
	_black = _full(ColorRect.new())
	_black.color = Color.BLACK
	_black.modulate.a = 0.0
	root.add_child(_black)
	_build_ring()


static func _full(c: Control) -> Control:
	c.set_anchors_preset(Control.PRESET_FULL_RECT)
	c.mouse_filter = Control.MOUSE_FILTER_IGNORE
	return c


func _build_ring() -> void:
	var box := Control.new()
	box.mouse_filter = Control.MOUSE_FILTER_IGNORE
	box.anchor_left = 1.0
	box.anchor_right = 1.0
	box.anchor_top = 1.0
	box.anchor_bottom = 1.0
	box.offset_left = -360
	box.offset_right = -56
	box.offset_top = -150
	box.offset_bottom = -56
	box.modulate.a = 0.0
	_ring_layer.add_child(box)
	_ring = box
	var tex := MenuStyle.tex(RING)
	var size := Vector2(84, 84)
	var under := TextureRect.new()
	under.texture = tex
	under.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	under.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_CENTERED
	under.position = Vector2(304.0 - size.x, (94.0 - size.y) * 0.5)  # at the right of the box, the label to its left
	under.size = size
	under.modulate = Color(1, 1, 1, 0.28)
	under.mouse_filter = Control.MOUSE_FILTER_IGNORE
	box.add_child(under)
	_ring_bar = TextureProgressBar.new()
	_ring_bar.texture_progress = tex
	_ring_bar.fill_mode = TextureProgressBar.FILL_CLOCKWISE
	_ring_bar.nine_patch_stretch = true
	_ring_bar.min_value = 0.0
	_ring_bar.max_value = 1.0
	_ring_bar.step = 0.001
	_ring_bar.position = under.position
	_ring_bar.size = size
	_ring_bar.mouse_filter = Control.MOUSE_FILTER_IGNORE
	box.add_child(_ring_bar)
	var label := MenuStyle.label("Hold to skip", SERIF_ITALIC, 28, STONE)
	label.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
	label.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	label.position = Vector2(0, under.position.y)
	label.size = Vector2(under.position.x - 18, size.y)
	box.add_child(label)


# --- The clock -----------------------------------------------------------------------------------

func apply_at(at: float) -> void:
	_t = at
	if _done:
		return
	_black_t = black_at(at)
	_black.modulate.a = maxf(_black_t, _dip)
	var veil := 0.0
	for v in VEILS:
		veil += float(v[3]) * smoothstep(v[0], v[1], at) * (1.0 - smoothstep(v[1], v[2], at))
	_veil.modulate.a = veil
	var ash := smoothstep(ASH_TIME[0], ASH_TIME[1], at) * (1.0 - smoothstep(ASH_TIME[2], ASH_TIME[3], at))
	_ash.modulate.a = ash
	_ash.emitting = ash > 0.0
	_set_bars(smoothstep(0.0, 1.2, at) * (1.0 - smoothstep(BARS_OUT[0], BARS_OUT[1], at)))
	_panels.queue_redraw()


func _set_bars(k: float) -> void:
	var size := _panels.get_rect().size if _panels else Vector2(1920, 1080)
	var h := size.y * BARS * k
	_bars[0].position = Vector2.ZERO
	_bars[0].size = Vector2(size.x, h)
	_bars[1].position = Vector2(0, size.y - h)
	_bars[1].size = Vector2(size.x, h)


static func black_at(at: float) -> float:
	return smoothstep(0.0, TO_BLACK, at) * (1.0 - smoothstep(BLACK_OPEN[0], BLACK_OPEN[1], at))


## How fully the 3D view is hidden at `at` (1 = black or a panel covers it all): the camera may only jump then.
static func cover_at(at: float, present: Array) -> float:
	var c := black_at(at)
	for i in PANELS.size():
		c = maxf(c, panel_alpha(at, i, present))
	return c


## How opaque each panel is at `at` (0..1), after the missing ones are left out.
static func panel_alpha(at: float, index: int, present: Array) -> float:
	if not present[index]:
		return 0.0
	var p: Dictionary = PANELS[index]
	var a := smoothstep(p.t_in, p.full, at)
	# It goes once a later panel is fully over it.
	for j in range(index + 1, PANELS.size()):
		if present[j] and at >= float(PANELS[j].full):
			return 0.0
	var last := index
	for j in range(index + 1, PANELS.size()):
		if present[j]:
			last = j
	var out: Array = PANELS[last].get("out", [INF, INF])
	return a * (1.0 - smoothstep(out[0], out[1], at))


func _draw_panels() -> void:
	var present := _tex.map(func(t: Texture2D) -> bool: return t != null)
	var view := _panels.get_rect().size
	for i in PANELS.size():
		var a := panel_alpha(_t, i, present)
		if a <= 0.001:
			continue
		var p: Dictionary = PANELS[i]
		var tr: Array = TRACKS[p.track]
		var k := smoothstep(tr[0], tr[1], _t)
		var zoom := lerpf(tr[2], tr[3], k)
		var centre: Vector2 = (tr[4] as Vector2).lerp(tr[5], k)
		_panels.draw_texture_rect_region(_tex[i], Rect2(Vector2.ZERO, view), src_rect(_tex[i].get_size(), view, zoom, centre),
			Color(1, 1, 1, a))


## The part of a panel the screen shows: the screen's aspect, `zoom` times in, around `centre` (kept inside the image).
static func src_rect(tex_size: Vector2, view: Vector2, zoom: float, centre: Vector2) -> Rect2:
	var aspect := view.x / maxf(view.y, 1.0)
	var h := minf(tex_size.y, tex_size.x / aspect) / maxf(zoom, 1.0)
	var w := h * aspect
	var c := centre * tex_size
	c.x = clampf(c.x, w * 0.5, tex_size.x - w * 0.5)
	c.y = clampf(c.y, h * 0.5, tex_size.y - h * 0.5)
	return Rect2(c - Vector2(w, h) * 0.5, Vector2(w, h))


# --- Skipping ------------------------------------------------------------------------------------

func show_skip() -> void:
	_ring_want = true


func set_skip(progress: float, want: bool) -> void:
	_ring_want = want
	if _ring_bar:
		_ring_bar.value = progress


func _process(delta: float) -> void:
	_ring_alpha = move_toward(_ring_alpha, 1.0 if _ring_want and not _done else 0.0, delta * (3.0 if _ring_want else 1.2))
	if _ring:
		_ring.modulate.a = _ring_alpha


## A dip to black (on) or up from it (off) over `secs`; awaitable.
func dip(on: bool, secs: float) -> void:
	var tw := create_tween()
	tw.tween_method(func(v: float) -> void:
		_dip = v
		_black.modulate.a = maxf(v, 0.0 if _done else _black_t)
		, _dip, 1.0 if on else 0.0, secs).set_trans(Tween.TRANS_SINE)
	await tw.finished


## The opening is over: the panels, the ash and the bars go (the black stays for a skip's dip to lift).
func finish() -> void:
	_done = true
	_ring_want = false
	_panels.visible = false
	_ash.emitting = false
	_ash.visible = false
	_veil.modulate.a = 0.0
	_set_bars(0.0)
	_black.modulate.a = _dip
