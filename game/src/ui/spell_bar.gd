class_name SpellBar
extends Control
## The spell bar (art/mockups/hud_a.png): a floating cluster at the bottom centre where the painted spell
## medallions hang on a slender gold vine, with the mana orb cradled at its left end. Every piece is
## GPT-image art from art/inbox/spell_* (installed by art/tools/spell_ui_assets.py; M7's Wetland and
## Rootbind by art/tools/spells7_assets.py).
##
## Milestone 7: seven spells, keys 1-7, in SpellDefs.ORDER (the elements grouped: every neighbour shares one),
## and the Totems group on keys 8, 9 and 0. The medallions are a little smaller so the whole cluster still
## fits a 1920 px wide layout.
##
## Keys or a click select a spell; the same key, a second click or Esc clears it. Hovering a
## medallion shows a painted tooltip. The bar only reports choices: the caster decides whether a cast
## is allowed and calls `flash_denied` when it is not.
##
## Milestone 6: a second, smaller group to the right, "Totems" (SpellDefs.TOTEM_ORDER, keys 8, 9, 0): the
## prayer totem and "build here" are chosen and aimed like spells; Call to Prayer is an action
## (`action_pressed`) with a cooldown sweep (set_cooldown). The orb shimmers as mana flows in
## (mana_inflow: a glint drops into it in the source's colour) and its tooltip breaks the inflow down by
## source (set_mana_sources).

signal spell_selected(id: StringName)
signal spell_cleared()
## Milestone 6: an action medallion (Call to Prayer) was pressed; it isn't selected.
signal action_pressed(id: StringName)

const DIR := "res://assets/ui/spells/"
const TITLE := "res://assets/ui/title/"
const FX := "res://assets/ui/fx/"
const CAPS := preload("res://assets/fonts/Cinzel.ttf")
const SERIF := preload("res://assets/fonts/CormorantGaramond.ttf")
const SERIF_ITALIC := preload("res://assets/fonts/CormorantGaramond-Italic.ttf")

const STONE := Color(0.93, 0.9, 0.84)
const GOLD := Color(1.0, 0.84, 0.52)
const ASH := Color(0.6, 0.6, 0.63)
const EMBER := Color(1.0, 0.5, 0.25)
const GEM_FILES := {
	SpellDefs.Element.TIDE: "gem_tide.png",
	SpellDefs.Element.STONE: "gem_stone.png",
	SpellDefs.Element.EMBER: "gem_ember.png",
	SpellDefs.Element.BLOOM: "gem_bloom.png",
}

## Layout at the 1920x1080 base. The cluster's box; medallions hang on the vine at `SLOT_Y`.
const SIZE := Vector2(1132, 254)
## A medallion's box. The art is normalised by spell_ui_assets.py: the gold ring's centre line is at
## 0.86 of the half-width (so the icon is drawn at 0.86), and the halo canvas is 1.6 times as wide.
const SLOT := 112.0
const SLOT_X0 := 266.0       # first medallion centre
const SLOT_STEP := 118.0
const SLOT_Y := 100.0
const ORB_C := Vector2(110, 100)
const ORB := 112.0           # glass sphere diameter; the gold frame is 1.6 times as wide
const TOOLTIP_DELAY := 0.35
## The "Totems" group, hanging to the right of the spells (outside SIZE, so the spells stay centred).
const TOTEM_SLOT := 88.0
const TOTEM_X0 := 1212.0
const TOTEM_STEP := 100.0
const TOTEM_Y := 112.0

var _slots := {}  # id -> _Slot
var _selected := &""
var _mana := 0.0
var _mana_max := SpellDefs.MANA_MAX
var _orb: _Orb
var _tooltip: _Tooltip
var _tip_slot: Control
var _tip_timer := 0.0
var _hover_sfx: AudioStreamPlayer
var _rates := {}
var _tip_seconds := -1


func _init() -> void:
	mouse_filter = Control.MOUSE_FILTER_IGNORE
	name = "SpellBar"
	# GameUI fades the bar with the rest of the HUD and points tutorials at it.
	add_to_group(&"spell_bar")
	_build()


func _ready() -> void:
	anchor_left = 0.5
	anchor_right = 0.5
	anchor_top = 1.0
	anchor_bottom = 1.0
	offset_left = -SIZE.x * 0.5
	offset_right = SIZE.x * 0.5
	offset_top = -SIZE.y
	offset_bottom = 0.0
	grow_horizontal = Control.GROW_DIRECTION_BOTH
	grow_vertical = Control.GROW_DIRECTION_BEGIN
	if not Shot.active() and not OS.get_cmdline_user_args().has("--mute"):
		var path := "res://assets/audio/sfx/ui_hover.ogg"
		if ResourceLoader.exists(path):
			_hover_sfx = AudioStreamPlayer.new()
			_hover_sfx.stream = load(path)
			_hover_sfx.bus = &"SFX" if AudioServer.get_bus_index(&"SFX") >= 0 else &"Master"
			_hover_sfx.volume_db = -12.0
			add_child(_hover_sfx)
	if not Shot.active():
		modulate.a = 0.0
		create_tween().tween_property(self, "modulate:a", 1.0, 1.4).set_trans(Tween.TRANS_SINE)


# --- API -------------------------------------------------------------------------------------------

func set_mana(current: float, maximum: float) -> void:
	_mana = current
	_mana_max = maxf(maximum, 0.001)
	_orb.set_fraction(clampf(current / _mana_max, 0.0, 1.0), int(floor(current)))
	if _tooltip.visible and _tip_slot == _orb:
		_tooltip.show_mana(_mana, _mana_max, _rates)


## Milestone 6: mana flowed in from `source` (SpellDefs.SOURCES): the orb shimmers in its colour.
func mana_inflow(amount: float, source: StringName) -> void:
	_orb.inflow(SpellDefs.SOURCE_COLORS.get(source, SpellBar.GOLD), amount)


## Milestone 6: mana per second by source ({worship, life, wellspring}), for the orb's tooltip.
func set_mana_sources(rates: Dictionary) -> void:
	_rates = rates.duplicate()


## Milestone 6: an action cooling down: `fraction` of the cooldown left (0 = ready), `seconds` left.
func set_cooldown(id: StringName, fraction: float, seconds: float) -> void:
	if _slots.has(id):
		(_slots[id] as _Slot).set_cooldown(fraction, seconds)
		# The open tooltip counts down too (rebuilt once a second, not every frame).
		if _tooltip.visible and _tip_slot == _slots[id] and int(seconds) != _tip_seconds:
			_tip_seconds = int(seconds)
			_tooltip.show_spell(id, seconds)


## Shows `id` as selected without emitting a signal; `&""` clears the selection.
func set_selected(id: StringName) -> void:
	if id == _selected:
		return
	if _slots.has(_selected):
		(_slots[_selected] as _Slot).set_selected(false)
	_selected = id if _slots.has(id) else &""
	if _selected != &"":
		(_slots[_selected] as _Slot).set_selected(true)


func set_affordable(id: StringName, ok: bool) -> void:
	if _slots.has(id):
		(_slots[id] as _Slot).set_affordable(ok)


## A short ember flash and shake on the medallion: the spell can't be cast (mana, or a bad target).
func flash_denied(id: StringName) -> void:
	if _slots.has(id):
		(_slots[id] as _Slot).flash_denied()
		_orb.flash_denied()


## Shows a medallion's tooltip right away (screenshots and tutorials), or the orb's for `&"mana"`;
## `&""` hides it.
func show_tooltip(id: StringName) -> void:
	if _slots.has(id):
		_open_tooltip(_slots[id])
	elif id == &"mana":
		_open_tooltip(_orb)
	else:
		_close_tooltip()


func selected() -> StringName:
	return _selected


## Draws the eye to a medallion (tutorials): its halo pulses gold and a small gold arrow bobs above
## it, until the spell is chosen or `&""` clears it.
func set_highlight(id: StringName) -> void:
	for sid in _slots:
		(_slots[sid] as _Slot).set_highlight(sid == id)


# --- Input -----------------------------------------------------------------------------------------

func _unhandled_input(event: InputEvent) -> void:
	var k := event as InputEventKey
	if k == null or not k.pressed or k.echo:
		return
	if k.keycode == KEY_ESCAPE or k.physical_keycode == KEY_ESCAPE:
		if _selected != &"":
			_choose(&"")
			get_viewport().set_input_as_handled()
		return
	for id in SpellDefs.ORDER + SpellDefs.TOTEM_ORDER:
		var key: int = SpellDefs.def_of(id)["hotkey"]
		if k.physical_keycode == key or k.keycode == key:
			_choose(&"" if _selected == id else id)
			get_viewport().set_input_as_handled()
			return


func _choose(id: StringName) -> void:
	if SpellDefs.is_action(id):
		(_slots[id] as _Slot).set_selected(true)
		(_slots[id] as _Slot).set_selected(false)
		action_pressed.emit(id)
		return
	set_selected(id)
	if id == &"":
		spell_cleared.emit()
	else:
		spell_selected.emit(id)


func _on_slot_input(event: InputEvent, id: StringName) -> void:
	var mb := event as InputEventMouseButton
	if mb and mb.pressed and mb.button_index == MOUSE_BUTTON_LEFT:
		_choose(&"" if _selected == id else id)
		accept_event()


func _on_hover(c: Control, inside: bool) -> void:
	if inside:
		_tip_slot = c
		_tip_timer = 0.0
		if _hover_sfx and c is _Slot:
			_hover_sfx.play()
	elif _tip_slot == c:
		_tip_slot = null
		_close_tooltip()
	if c is _Slot:
		(c as _Slot).set_hover(inside)


func _process(delta: float) -> void:
	if _tip_slot and not _tooltip.visible:
		_tip_timer += delta
		if _tip_timer >= TOOLTIP_DELAY:
			_open_tooltip(_tip_slot)


func _open_tooltip(c: Control) -> void:
	if c is _Slot:
		_tooltip.show_spell((c as _Slot).id, (c as _Slot).cooldown_seconds())
	else:
		_tooltip.show_mana(_mana, _mana_max, _rates)
	# Above the medallion's ornament and the ember bud of a selected one.
	_tooltip.point_at(c.position + Vector2(c.size.x * 0.5, -c.size.y * 0.16), get_global_rect().position.x,
			get_viewport_rect().size.x)
	_tooltip.appear()


func _close_tooltip() -> void:
	_tooltip.disappear()


# --- Building --------------------------------------------------------------------------------------

static var _shaders := {}
static var _lining := {}


## Cormorant with lining figures (its default old-style digits wander up and down).
static func lining(base: Font) -> Font:
	if not _lining.has(base):
		var f := FontVariation.new()
		f.base_font = base
		var ts := TextServerManager.get_primary_interface()
		f.opentype_features = {ts.name_to_tag("lnum"): 1, ts.name_to_tag("pnum"): 1}
		_lining[base] = f
	return _lining[base]


static func numbers() -> Font:
	return lining(SERIF_ITALIC)


static func shader(key: String, code: String) -> Shader:
	if not _shaders.has(key):
		var sh := Shader.new()
		sh.code = code
		_shaders[key] = sh
	return _shaders[key]


static func tex(path: String) -> Texture2D:
	return load(path) if ResourceLoader.exists(path) else null


static func additive() -> CanvasItemMaterial:
	var m := CanvasItemMaterial.new()
	m.blend_mode = CanvasItemMaterial.BLEND_MODE_ADD
	return m


## A centred, non-interactive picture of `size` at `center`.
static func sprite(path: String, center: Vector2, size: Vector2) -> TextureRect:
	var r := TextureRect.new()
	r.texture = tex(path)
	r.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	r.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_CENTERED
	r.size = size
	r.position = center - size * 0.5
	r.pivot_offset = size * 0.5
	r.mouse_filter = Control.MOUSE_FILTER_IGNORE
	r.texture_filter = CanvasItem.TEXTURE_FILTER_LINEAR_WITH_MIPMAPS
	return r


## The tooltip's cost line: the mana, and (M7) how far from Liora it reaches.
static func cost_line(id: StringName) -> String:
	var reach := SpellDefs.reach_of(id)
	var cost := "%d mana" % int(SpellDefs.def_of(id)["cost"])
	return cost if reach <= 0.0 else "%s  ·  reach %d m" % [cost, int(reach)]


static func caption(text: String, font: Font, font_size: int, color: Color) -> Label:
	var l := Label.new()
	l.text = text
	l.add_theme_font_override("font", font)
	l.add_theme_font_size_override("font_size", font_size)
	l.add_theme_color_override("font_color", color)
	l.add_theme_color_override("font_shadow_color", Color(0, 0, 0, 0.6))
	l.add_theme_constant_override("shadow_offset_y", 2)
	l.add_theme_constant_override("shadow_outline_size", 5)
	l.mouse_filter = Control.MOUSE_FILTER_IGNORE
	return l


func _build() -> void:
	size = SIZE
	# The vine runs behind everything, from under the orb to a curl past the last medallion.
	var vine_w := SLOT_X0 + SLOT_STEP * (SpellDefs.ORDER.size() - 1) + SLOT * 0.5 + 96.0 - (ORB_C.x - 20.0)
	var vine := sprite(DIR + "bar_vine.png", Vector2(ORB_C.x - 20.0 + vine_w * 0.5, SLOT_Y + SLOT * 0.3),
			Vector2(vine_w, 92))
	vine.stretch_mode = TextureRect.STRETCH_SCALE
	add_child(vine)

	_orb = _Orb.new()
	_orb.setup(ORB_C, ORB)
	_orb.mouse_entered.connect(_on_hover.bind(_orb, true))
	_orb.mouse_exited.connect(_on_hover.bind(_orb, false))
	add_child(_orb)

	for i in SpellDefs.ORDER.size():
		var id: StringName = SpellDefs.ORDER[i]
		var s := _Slot.new()
		s.setup(id, Vector2(SLOT_X0 + SLOT_STEP * i, SLOT_Y), SLOT)
		s.gui_input.connect(_on_slot_input.bind(id))
		s.mouse_entered.connect(_on_hover.bind(s, true))
		s.mouse_exited.connect(_on_hover.bind(s, false))
		add_child(s)
		_slots[id] = s

	# The Totems group: a short vine of its own, a small caption, three smaller medallions.
	var tw := TOTEM_STEP * 2.0 + TOTEM_SLOT + 70.0
	var tvine := sprite(DIR + "bar_vine.png", Vector2(TOTEM_X0 + TOTEM_STEP - 6.0, TOTEM_Y + TOTEM_SLOT * 0.3),
			Vector2(tw, 70))
	tvine.stretch_mode = TextureRect.STRETCH_SCALE
	tvine.flip_h = true
	add_child(tvine)
	var cap := caption("TOTEMS", CAPS, 17, Color(GOLD, 0.85))
	cap.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	cap.size = Vector2(tw, 24)
	cap.position = Vector2(TOTEM_X0 + TOTEM_STEP - tw * 0.5, TOTEM_Y - TOTEM_SLOT * 0.5 - 50.0)
	cap.add_theme_constant_override("outline_size", 0)
	add_child(cap)
	for i in SpellDefs.TOTEM_ORDER.size():
		var id: StringName = SpellDefs.TOTEM_ORDER[i]
		var s := _Slot.new()
		s.setup(id, Vector2(TOTEM_X0 + TOTEM_STEP * i, TOTEM_Y), TOTEM_SLOT)
		s.gui_input.connect(_on_slot_input.bind(id))
		s.mouse_entered.connect(_on_hover.bind(s, true))
		s.mouse_exited.connect(_on_hover.bind(s, false))
		add_child(s)
		_slots[id] = s

	_tooltip = _Tooltip.new()
	add_child(_tooltip)


# --- Pieces ----------------------------------------------------------------------------------------

## One medallion: halo, painted icon, gold ring, element gems, ember bud, hotkey plaque and cost.
class _Slot extends Control:
	var id := &""
	var _icon: TextureRect
	var _ring: TextureRect
	var _halo: TextureRect
	var _bud: TextureRect
	var _gems: Array[TextureRect] = []
	var _key: Label
	var _plaque: TextureRect
	var _cost: Label
	var _selected := false
	var _hover := false
	var _affordable := true
	var _shake := 0.0
	var _deny := 0.0
	var _dim := 0.0
	var _t := randf() * 10.0
	var _base := Vector2.ZERO
	var _bud_y := 0.0
	var _lift := 0.0
	var _pop := 0.0
	var _highlight := false
	var _hint: TextureRect
	var _hint_a := 0.0
	var _cool := 0.0
	var _cool_s := 0.0
	var _action := false

	func setup(spell: StringName, center: Vector2, d: float) -> void:
		id = spell
		var def: Dictionary = SpellDefs.def_of(id)
		_action = SpellDefs.is_action(id)
		size = Vector2(d, d)
		position = center - size * 0.5
		_base = position
		pivot_offset = size * 0.5
		mouse_filter = Control.MOUSE_FILTER_STOP
		mouse_default_cursor_shape = Control.CURSOR_POINTING_HAND
		focus_mode = Control.FOCUS_NONE
		var c := size * 0.5

		_halo = SpellBar.sprite(SpellBar.DIR + "slot_halo.png", c, size * 1.6)
		_halo.material = SpellBar.additive()
		_halo.modulate = Color(1.0, 0.78, 0.45, 0.0)
		add_child(_halo)

		_icon = SpellBar.sprite(String(def["icon"]), c, size * 0.86)
		var m := ShaderMaterial.new()
		m.shader = SpellBar.shader("icon", ICON_SHADER)
		m.set_shader_parameter("sheen", -1.0)
		_icon.material = m
		add_child(_icon)

		_ring = SpellBar.sprite(SpellBar.DIR + "slot_ring.png", c, size)
		add_child(_ring)

		var els: Array = def.get("elements", [])
		var gem := d * 0.2
		for i in els.size():
			var off := (i - (els.size() - 1) * 0.5) * gem * 0.92
			var g := SpellBar.sprite(SpellBar.DIR + String(SpellBar.GEM_FILES[els[i]]),
					c + Vector2(off, d * 0.43), Vector2(gem, gem))
			add_child(g)
			_gems.append(g)

		# The tutorial pointer: a slender gold arrow hanging above the medallion, pointing down.
		_hint = SpellBar.sprite(SpellBar.FX + "soft_glow.png", c + Vector2(0, -d * 0.86), Vector2(70, 110))
		_hint.material = SpellBar.additive()
		_hint.modulate = Color(1.0, 0.8, 0.45, 0.0)
		var arrow := SpellBar.sprite("res://assets/ui/hud/edge_arrow.png", _hint.size * 0.5, Vector2(92, 26))
		arrow.rotation = PI * 0.5
		arrow.use_parent_material = false
		arrow.material = CanvasItemMaterial.new()
		_hint.add_child(arrow)
		add_child(_hint)

		_bud = SpellBar.sprite(SpellBar.TITLE + "menu_bud.png", c + Vector2(0, -d * 0.57), Vector2(d, d) * 0.34)
		_bud.modulate.a = 0.0
		_bud_y = _bud.position.y
		add_child(_bud)

		var key_y := d + 22.0
		_plaque = SpellBar.sprite(SpellBar.DIR + "key_frame.png", Vector2(c.x, key_y), Vector2(32, 32))
		add_child(_plaque)
		var hk: int = def["hotkey"]
		_key = SpellBar.caption(OS.get_keycode_string(hk), SpellBar.CAPS, 18, SpellBar.GOLD)
		_key.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
		_key.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
		_key.size = Vector2(32, 32)
		_key.position = Vector2(c.x - 16, key_y - 17)
		add_child(_key)
		_cost = SpellBar.caption("" if _action else str(int(def["cost"])), SpellBar.numbers(), 24 if d > 100.0 else 21,
				SpellBar.GOLD)
		_cost.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
		_cost.size = Vector2(d, 30)
		_cost.position = Vector2(0, key_y + 16)
		add_child(_cost)

	## Dims and greys the icon when unaffordable, tints it ember on a denied cast, and sweeps a glint
	## of light across it when it becomes castable. A soft circular mask hides the painted edge.
	## `cool` (an action cooling down) shades the part of the dial still to go, clockwise from the top,
	## with a thin gold edge on the sweep.
	const ICON_SHADER := """shader_type canvas_item;
uniform float dim = 0.0;
uniform float flash = 0.0;
uniform float sheen = -1.0;
uniform float cool = 0.0;
void fragment() {
	vec4 c = texture(TEXTURE, UV);
	float l = dot(c.rgb, vec3(0.3, 0.55, 0.15));
	c.rgb = mix(c.rgb, vec3(l) * vec3(0.8, 0.82, 0.88), dim * 0.85);
	c.rgb *= 1.0 - dim * 0.42;
	if (cool > 0.0) {
		vec2 q = UV - 0.5;
		float ang = fract(atan(q.x, -q.y) / 6.28318 + 1.0);
		float done = 1.0 - cool;
		float aa = fwidth(ang) * 1.5;
		float shade = smoothstep(done - aa, done + aa, ang);
		c.rgb = mix(c.rgb, c.rgb * vec3(0.2, 0.22, 0.28), shade * 0.8);
		float edge = exp(-pow((ang - done) / max(aa * 2.0, 0.004), 2.0)) * step(0.02, length(q));
		c.rgb += vec3(1.0, 0.82, 0.45) * edge * 0.8;
	}
	c.rgb = mix(c.rgb, vec3(1.0, 0.38, 0.2) * (0.35 + l), flash * 0.6);
	if (sheen >= 0.0) {
		float band = exp(-pow((UV.x * 0.8 + UV.y * 0.6 - mix(-0.2, 1.6, sheen)) / 0.09, 2.0));
		c.rgb += vec3(1.0, 0.9, 0.7) * band * 0.55;
	}
	c.a *= smoothstep(0.5, 0.485, length(UV - 0.5));
	COLOR = c * COLOR;
}"""

	func set_selected(on: bool) -> void:
		_selected = on
		if on:
			_pop = 1.0

	func set_cooldown(fraction: float, seconds: float) -> void:
		_cool = clampf(fraction, 0.0, 1.0)
		_cool_s = seconds
		(_icon.material as ShaderMaterial).set_shader_parameter("cool", _cool)
		if _action:
			_cost.text = "" if seconds <= 0.0 else "%d:%02d" % [int(seconds) / 60, int(seconds) % 60]

	func cooldown_seconds() -> float:
		return _cool_s

	func set_hover(on: bool) -> void:
		_hover = on

	func set_highlight(on: bool) -> void:
		_highlight = on

	func set_affordable(ok: bool) -> void:
		if ok == _affordable:
			return
		var was := _affordable
		_affordable = ok
		if ok and not was and is_inside_tree():
			# A glint of light passes over the medallion as it becomes castable.
			var m := _icon.material as ShaderMaterial
			var t := create_tween()
			t.tween_method(func(v: float) -> void: m.set_shader_parameter("sheen", v), 0.0, 1.0, 0.9) \
					.set_trans(Tween.TRANS_SINE)
			t.tween_callback(func() -> void: m.set_shader_parameter("sheen", -1.0))

	func flash_denied() -> void:
		_shake = 1.0
		_deny = 0.6
		if not is_inside_tree():
			return
		var m := _icon.material as ShaderMaterial
		var t := create_tween()
		t.tween_method(func(v: float) -> void: m.set_shader_parameter("flash", v), 1.0, 0.0, 0.7) \
				.set_trans(Tween.TRANS_SINE).set_ease(Tween.EASE_OUT)

	func _process(delta: float) -> void:
		_t += delta
		var k := 1.0 - exp(-delta * 12.0)
		var m := _icon.material as ShaderMaterial
		_dim = lerpf(_dim, 0.0 if _affordable else 1.0, k)
		m.set_shader_parameter("dim", _dim)
		var grey := lerpf(1.0, 0.6, _dim)
		var lit := grey * (1.15 if _hover else 1.0)
		_ring.modulate = _ring.modulate.lerp(Color(lit, lit, lit), k)
		for g in _gems:
			g.modulate = Color(grey, grey, grey, lerpf(1.0, 0.75, _dim))
		_plaque.modulate = Color(grey, grey, grey)
		_key.modulate = Color(1, 1, 1, lerpf(1.0, 0.5, _dim))
		_deny = maxf(_deny - delta, 0.0)
		var cost_col := SpellBar.GOLD.lerp(SpellBar.ASH, _dim)
		_cost.add_theme_color_override("font_color", SpellBar.EMBER if _deny > 0.0 else cost_col)

		var pulse := 0.5 + 0.5 * sin(_t * 2.4)
		var halo_a := 0.0
		if _selected:
			halo_a = 0.6 + 0.25 * pulse
		elif _highlight:
			halo_a = 0.35 + 0.65 * (0.5 + 0.5 * sin(_t * 3.2))
		elif _hover:
			halo_a = 0.3
		_halo.modulate.a = lerpf(_halo.modulate.a, halo_a, k)
		_halo.scale = Vector2.ONE * (1.0 + (0.03 * pulse if _selected else 0.0)
				+ (0.06 * (0.5 + 0.5 * sin(_t * 3.2)) if _highlight and not _selected else 0.0))
		_bud.modulate.a = lerpf(_bud.modulate.a, 1.0 if _selected else 0.0, k)
		_bud.position.y = _bud_y - 2.5 * pulse
		# The pointer shows while highlighted and not yet chosen.
		_hint_a = lerpf(_hint_a, 1.0 if _highlight and not _selected else 0.0, k)
		_hint.modulate.a = _hint_a * 0.8
		_hint.position.y = -size.y * 0.26 - _hint.size.y * 0.5 - 9.0 * (0.5 + 0.5 * sin(_t * 3.2))

		_pop = maxf(_pop - delta * 4.0, 0.0)
		var pop := sin(_pop * PI) * 0.07
		scale = scale.lerp(Vector2.ONE * ((1.06 if _hover else 1.0) + pop), k)
		_lift = lerpf(_lift, 6.0 if _selected else 0.0, k)
		_shake = maxf(_shake - delta * 2.0, 0.0)
		position = _base + Vector2(sin(_t * 47.0) * 6.0 * _shake * _shake, -_lift)


## The mana orb: dark glass, liquid light masked by a shader at the mana level, highlights and the
## gold cradle. The level follows the sphere's volume, so half the mana sits at half the height.
class _Orb extends Control:
	const GLINTS := 6
	var _liquid: TextureRect
	var _glow: TextureRect
	var _label: Label
	var _level := 0.0
	var _target := 0.0
	var _flash := 0.0
	var _t := 0.0
	var _d := 112.0
	var _shimmer := 0.0
	var _shimmer_color := Color(1.0, 0.82, 0.45)
	var _glints: Array[TextureRect] = []
	var _glint_t: Array[float] = []
	var _glint_x: Array[float] = []
	var _glint_wait := 0.0

	func setup(center: Vector2, d: float) -> void:
		size = Vector2(d, d) * 1.2
		position = center - size * 0.5
		pivot_offset = size * 0.5
		mouse_filter = Control.MOUSE_FILTER_STOP
		var c := size * 0.5
		_glow = SpellBar.sprite(SpellBar.FX + "soft_glow.png", c, Vector2(d, d) * 2.4)
		_glow.material = SpellBar.additive()
		_glow.modulate = Color(0.45, 0.85, 1.0, 0.0)
		add_child(_glow)
		add_child(SpellBar.sprite(SpellBar.DIR + "orb_glass.png", c, Vector2(d, d)))
		_liquid = SpellBar.sprite(SpellBar.DIR + "orb_liquid.png", c, Vector2(d, d))
		var m := ShaderMaterial.new()
		m.shader = SpellBar.shader("liquid", LIQUID_SHADER)
		_liquid.material = m
		add_child(_liquid)
		# Glints: a drop of light falls into the orb as mana arrives.
		for i in GLINTS:
			var g := SpellBar.sprite(SpellBar.FX + "soft_glow.png", c, Vector2(22, 22))
			g.material = SpellBar.additive()
			g.modulate.a = 0.0
			add_child(g)
			_glints.append(g)
			_glint_t.append(-1.0)
			_glint_x.append(0.0)
		var shine := SpellBar.sprite(SpellBar.DIR + "orb_shine.png", c, Vector2(d, d))
		add_child(shine)
		add_child(SpellBar.sprite(SpellBar.DIR + "orb_frame.png", c, Vector2(d, d) * 1.6))
		_label = SpellBar.caption("0", SpellBar.numbers(), 24, SpellBar.GOLD)
		_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
		_label.size = Vector2(size.x, 30)
		_label.position = Vector2(0, c.y + d * 0.5 + 26.0)
		add_child(_label)

	func set_fraction(f: float, whole: int) -> void:
		_target = height_for_volume(f)
		_label.text = str(whole)
		if not is_inside_tree():
			_level = _target

	func flash_denied() -> void:
		_flash = 1.0

	## Mana flowed in: the liquid shimmers in `color` and a glint drops into it (at most a few a second).
	func inflow(color: Color, amount: float) -> void:
		_d = size.x / 1.2
		_shimmer = minf(_shimmer + 0.25 + amount * 0.15, 1.2)
		_shimmer_color = _shimmer_color.lerp(color, 0.5)
		if _glint_wait > 0.0:
			return
		_glint_wait = 0.14
		for i in GLINTS:
			if _glint_t[i] < 0.0:
				_glint_t[i] = 0.0
				_glint_x[i] = randf_range(-0.28, 0.28)
				_glints[i].modulate = Color(color.r * 1.3, color.g * 1.3, color.b * 1.3, 0.0)
				break

	## Height (0 = bottom, 1 = top) of liquid filling fraction `v` of a sphere's volume.
	static func height_for_volume(v: float) -> float:
		var h := v
		for i in 6:
			# V(h) = 3h^2 - 2h^3, V'(h) = 6h - 6h^2
			var f := 3.0 * h * h - 2.0 * h * h * h - v
			var df := maxf(6.0 * h - 6.0 * h * h, 0.05)
			h = clampf(h - f / df, 0.0, 1.0)
		return h

	func _process(delta: float) -> void:
		_t += delta
		_level = lerpf(_level, _target, 1.0 - exp(-delta * 3.0))
		_flash = maxf(_flash - delta * 1.6, 0.0)
		_shimmer = maxf(_shimmer - delta * (0.9 + _shimmer), 0.0)
		_glint_wait -= delta
		var m := _liquid.material as ShaderMaterial
		m.set_shader_parameter("level", _level)
		m.set_shader_parameter("flash", _flash)
		m.set_shader_parameter("shimmer", minf(_shimmer, 1.0))
		m.set_shader_parameter("shimmer_color", _shimmer_color)
		var full := smoothstep(0.97, 1.0, _level)
		_glow.modulate.a = 0.12 + 0.22 * _level + full * (0.12 + 0.08 * sin(_t * 2.0)) + 0.25 * minf(_shimmer, 1.0)
		_glow.modulate = Color(Color(0.45, 0.85, 1.0).lerp(_shimmer_color, minf(_shimmer, 1.0) * 0.6), _glow.modulate.a)
		# Glints fall from near the top of the glass to the liquid's surface and melt into it.
		var c := size * 0.5
		for i in GLINTS:
			if _glint_t[i] < 0.0:
				continue
			_glint_t[i] += delta / 0.55
			var k := _glint_t[i]
			if k >= 1.0:
				_glint_t[i] = -1.0
				_glints[i].modulate.a = 0.0
				continue
			var top := -_d * 0.38
			var surf := _d * (0.5 - _level) - 4.0
			var y := lerpf(top, maxf(surf, top + 6.0), k * k)
			_glints[i].position = c + Vector2(_glint_x[i] * _d, y) - _glints[i].size * 0.5
			_glints[i].modulate.a = sin(k * PI) * 0.95
			_glints[i].scale = Vector2.ONE * lerpf(0.6, 1.25, k)

	## Liquid light below the mana level. The surface is seen slightly from above, as an ellipse with
	## a bright rim that ripples; the painted currents turn slowly.
	const LIQUID_SHADER := """shader_type canvas_item;
uniform float level = 0.5;
uniform float flash = 0.0;
uniform float shimmer = 0.0;
uniform vec3 shimmer_color = vec3(1.0, 0.82, 0.45);
void fragment() {
	vec2 c = UV - 0.5;
	float r = length(c);
	float a = 0.06 * sin(TIME * 0.35 + r * 9.0);
	vec2 suv = 0.5 + mat2(vec2(cos(a), sin(a)), vec2(-sin(a), cos(a))) * c;
	vec4 col = texture(TEXTURE, suv);
	float y = 1.0 - UV.y;
	float hy = level - 0.5;
	float w = sqrt(max(0.25 - hy * hy, 0.0));
	float dx = clamp((UV.x - 0.5) / max(w, 1e-3), -1.0, 1.0);
	float wave = (sin(UV.x * 15.0 + TIME * 1.7) * 0.6 + sin(UV.x * 24.0 - TIME * 2.4) * 0.4) * 0.012 * w;
	float e = w * 0.17 * sqrt(1.0 - dx * dx);
	float front = level - e + wave;
	float back = level + e + wave;
	float aa = max(fwidth(y) * 1.2, 0.002);
	float body = smoothstep(back + aa, back - aa, y);
	float top = smoothstep(front - aa, front + aa, y) * body;
	col.rgb = mix(col.rgb, col.rgb * 1.2 + vec3(0.1, 0.18, 0.2), top * 0.75);
	float rim = exp(-pow((y - front) / max(aa * 1.6, 0.006), 2.0));
	col.rgb += vec3(0.8, 1.0, 1.0) * rim * 0.45 * step(0.003, level);
	col.rgb = mix(col.rgb, vec3(1.0, 0.4, 0.22) * dot(col.rgb, vec3(0.4)), flash * 0.6);
	// Inflow: the surface brightens in the source's colour and points of light twinkle in the liquid.
	vec2 cell = floor(UV * 26.0);
	float rnd = fract(sin(dot(cell, vec2(12.9898, 78.233))) * 43758.5453);
	float tw = pow(0.5 + 0.5 * sin(TIME * (3.0 + rnd * 5.0) + rnd * 40.0), 12.0) * step(0.55, rnd);
	vec2 inc = fract(UV * 26.0) - 0.5;
	float dotm = exp(-dot(inc, inc) * 30.0);
	col.rgb += shimmer_color * shimmer * (0.18 + rim * 0.9 + tw * dotm * 1.6);
	col.a *= body * step(0.003, level);
	COLOR = col * COLOR;
}"""


## The painted tooltip: night-blue glass with a gold border, name, element gems, text and cost,
## hanging over a medallion with a small gold pointer.
class _Tooltip extends Control:
	var _panel: PanelContainer
	var _box: VBoxContainer
	var _title: Label
	var _elements: HBoxContainer
	var _text: Label
	var _cost: Label
	var _sources: VBoxContainer
	var _pointer: TextureRect
	var _tween: Tween
	var _anchor := Vector2.ZERO
	var _bar_x := 0.0
	var _screen_w := 1920.0
	var _rise := 0.0

	func _init() -> void:
		mouse_filter = Control.MOUSE_FILTER_IGNORE
		visible = false
		modulate.a = 0.0
		_panel = PanelContainer.new()
		_panel.mouse_filter = Control.MOUSE_FILTER_IGNORE
		var t := SpellBar.tex(SpellBar.DIR + "tooltip.png")
		if t:
			var sb := StyleBoxTexture.new()
			sb.texture = t
			sb.set_texture_margin_all(54)
			sb.content_margin_left = 60
			sb.content_margin_right = 40
			sb.content_margin_top = 24
			sb.content_margin_bottom = 26
			_panel.add_theme_stylebox_override("panel", sb)
		add_child(_panel)
		_box = VBoxContainer.new()
		_box.add_theme_constant_override("separation", 2)
		_box.mouse_filter = Control.MOUSE_FILTER_IGNORE
		_panel.add_child(_box)
		_title = SpellBar.caption("", SpellBar.CAPS, 30, SpellBar.GOLD)
		_box.add_child(_title)
		_elements = HBoxContainer.new()
		_elements.add_theme_constant_override("separation", 6)
		_elements.mouse_filter = Control.MOUSE_FILTER_IGNORE
		_box.add_child(_elements)
		var div := TextureRect.new()
		div.texture = SpellBar.tex(SpellBar.TITLE + "divider.png")
		div.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
		div.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_CENTERED
		div.custom_minimum_size = Vector2(0, 34)
		div.modulate = Color(1, 1, 1, 0.9)
		div.mouse_filter = Control.MOUSE_FILTER_IGNORE
		_box.add_child(div)
		_text = SpellBar.caption("", SpellBar.lining(SpellBar.SERIF), 22, SpellBar.STONE)
		_text.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
		_text.custom_minimum_size = Vector2(350, 0)
		_box.add_child(_text)
		_cost = SpellBar.caption("", SpellBar.numbers(), 22, Color(SpellBar.GOLD, 0.9))
		_box.add_child(_cost)
		_sources = VBoxContainer.new()
		_sources.add_theme_constant_override("separation", 0)
		_sources.mouse_filter = Control.MOUSE_FILTER_IGNORE
		_sources.visible = false
		_box.add_child(_sources)
		_pointer = TextureRect.new()
		_pointer.texture = SpellBar.tex(SpellBar.DIR + "tooltip_pointer.png")
		_pointer.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
		_pointer.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_CENTERED
		_pointer.size = Vector2(44, 30)
		_pointer.mouse_filter = Control.MOUSE_FILTER_IGNORE
		add_child(_pointer)

	func show_spell(id: StringName, cooldown := 0.0) -> void:
		var def: Dictionary = SpellDefs.def_of(id)
		_title.text = String(def["name"])
		for c in _elements.get_children():
			c.queue_free()
		_sources.visible = false
		if not def.has("elements"):
			# Totems and actions: a small italic line instead of the element gems.
			var kind := "An act of worship" if SpellDefs.is_action(id) else "Totem"
			_elements.add_child(SpellBar.caption(kind, SpellBar.SERIF_ITALIC, 24, Color(SpellBar.STONE, 0.75)))
			_elements.visible = true
			_text.text = String(def["text"])
			if SpellDefs.is_action(id):
				_cost.text = "Ready" if cooldown <= 0.0 else "Ready in %d:%02d" % [int(cooldown) / 60, int(cooldown) % 60]
			else:
				_cost.text = SpellBar.cost_line(id)
			_cost.visible = true
			_relayout()
			return
		var els: Array = def["elements"]
		for i in els.size():
			var g := TextureRect.new()
			g.texture = SpellBar.tex(SpellBar.DIR + String(SpellBar.GEM_FILES[els[i]]))
			g.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
			g.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_CENTERED
			g.custom_minimum_size = Vector2(20, 20)
			g.size_flags_vertical = Control.SIZE_SHRINK_CENTER
			g.mouse_filter = Control.MOUSE_FILTER_IGNORE
			_elements.add_child(g)
			var l := SpellBar.caption(String(SpellDefs.ELEMENT_NAMES[els[i]]), SpellBar.SERIF_ITALIC, 24,
					SpellDefs.ELEMENT_COLORS[els[i]].lerp(SpellBar.STONE, 0.45))
			_elements.add_child(l)
			if i < els.size() - 1:
				_elements.add_child(SpellBar.caption("·", SpellBar.SERIF, 24, Color(SpellBar.STONE, 0.6)))
		_elements.visible = true
		_text.text = String(def["text"])
		_cost.text = SpellBar.cost_line(id)
		_cost.visible = true
		_relayout()

	func show_mana(current: float, maximum: float, rates := {}) -> void:
		_title.text = "Mana"
		for c in _elements.get_children():
			c.queue_free()
		_elements.visible = false
		_text.text = "%d of %d. Devotion rises from your people as they pray and dance, and the living world adds a little." % [
				int(current), int(maximum)]
		_cost.visible = false
		# The inflow by source: a coloured dot, the source and its rate.
		for c in _sources.get_children():
			c.queue_free()
		for src in SpellDefs.SOURCES:
			var r := float(rates.get(src, 0.0))
			if src == &"wellspring" and r < 0.005:
				continue
			var row := HBoxContainer.new()
			row.add_theme_constant_override("separation", 8)
			row.mouse_filter = Control.MOUSE_FILTER_IGNORE
			var dot := TextureRect.new()
			dot.texture = SpellBar.tex(SpellBar.FX + "soft_glow.png")
			dot.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
			dot.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_CENTERED
			dot.custom_minimum_size = Vector2(18, 18)
			dot.size_flags_vertical = Control.SIZE_SHRINK_CENTER
			dot.material = SpellBar.additive()
			dot.modulate = SpellDefs.SOURCE_COLORS[src]
			dot.mouse_filter = Control.MOUSE_FILTER_IGNORE
			row.add_child(dot)
			var name_l := SpellBar.caption(String(SpellDefs.SOURCE_NAMES[src]), SpellBar.SERIF_ITALIC, 23,
					(SpellDefs.SOURCE_COLORS[src] as Color).lerp(SpellBar.STONE, 0.45))
			name_l.custom_minimum_size = Vector2(220, 0)
			row.add_child(name_l)
			var rate_l := SpellBar.caption(("+%.1f" % r) + " a second" if r >= 0.05 else "resting",
					SpellBar.numbers(), 22, Color(SpellBar.GOLD, 0.9 if r >= 0.05 else 0.55))
			row.add_child(rate_l)
			_sources.add_child(row)
		_sources.visible = true
		_relayout()

	func _relayout() -> void:
		_panel.reset_size()

	## Hangs the tooltip over `anchor` (local to the bar: the top of a medallion), kept on screen.
	func point_at(anchor: Vector2, bar_x: float, screen_w: float) -> void:
		_anchor = anchor
		_bar_x = bar_x
		_screen_w = screen_w
		_place()

	func _process(_delta: float) -> void:
		if visible:
			_place()

	## Placed every frame while shown: the wrapped text settles its height a frame after a change.
	func _place() -> void:
		var ms := _panel.get_combined_minimum_size()
		_panel.size = ms
		size = ms
		var x := clampf(_anchor.x - ms.x * 0.5, 16.0 - _bar_x, _screen_w - 16.0 - _bar_x - ms.x)
		position = Vector2(x, _anchor.y - ms.y - _pointer.size.y + 8.0 + _rise)
		_pointer.position = Vector2(_anchor.x - x - _pointer.size.x * 0.5, ms.y - 8.0)

	func appear() -> void:
		visible = true
		if _tween:
			_tween.kill()
		if not is_inside_tree() or Shot.active():
			modulate.a = 1.0
			return
		_tween = create_tween().set_parallel(true).set_trans(Tween.TRANS_SINE).set_ease(Tween.EASE_OUT)
		_rise = 6.0
		_tween.tween_property(self, "modulate:a", 1.0, 0.18)
		_tween.tween_property(self, "_rise", 0.0, 0.22)

	func disappear() -> void:
		if not visible:
			return
		if _tween:
			_tween.kill()
		if not is_inside_tree():
			visible = false
			return
		_tween = create_tween()
		_tween.tween_property(self, "modulate:a", 0.0, 0.12)
		_tween.tween_callback(func() -> void: visible = false)
