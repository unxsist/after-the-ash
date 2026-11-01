extends Control
## The info cluster at the top left (art/mockups/hud5_a.png): a small round dial (a painted sky
## wheel that turns with the hour inside a gold ring, the ember bud on top marking now, the sun or
## the moon in the middle), the season beside it, and two quiet counts: people and life in the world.
## Fed by GameUI.set_world_info about once a second; the dial turns smoothly in between.

const Kit := preload("res://src/ui/hud/hud_kit.gd")

const ORIGIN := Vector2(30, 22)
const DIAL := 150.0           # the frame's canvas; the sky wheel fills 0.73 of it
const SEASONS := ["Spring", "Summer", "Autumn", "Winter"]
const SEASON_FILES := ["season_spring.png", "season_summer.png", "season_autumn.png", "season_winter.png"]

var _root: Control
var _haze: TextureRect
var _dial: Control
var _sky: TextureRect
var _sun: TextureRect
var _moon: TextureRect
var _season_icon: TextureRect
var _season: Label
var _people: Label
var _life: Label
var _life_icon: TextureRect
var _people_icon: TextureRect
var _hour := 9.0
var _hour_target := 9.0
var _life_shown := -1.0
var _life_target := 0.0
var _people_n := -1
var _season_i := -1
var _shown := false
var _tip: PanelContainer
var _tip_label: Label
var _tip_key := &""


func _init() -> void:
	name = "Info"
	set_anchors_preset(Control.PRESET_FULL_RECT)
	mouse_filter = Control.MOUSE_FILTER_IGNORE
	_root = Control.new()
	_root.position = ORIGIN
	_root.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_root.modulate.a = 0.0
	add_child(_root)

	_haze = TextureRect.new()
	_haze.texture = Kit.hud_tex("echo_haze.png")
	_haze.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	_haze.stretch_mode = TextureRect.STRETCH_SCALE
	_haze.modulate = Color(0.01, 0.015, 0.035, 0.5)
	_haze.size = Vector2(640, 300)
	_haze.position = Vector2(DIAL * 0.5 + 110, DIAL * 0.5) - _haze.size * 0.5
	_haze.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_root.add_child(_haze)

	_dial = Control.new()
	_dial.size = Vector2(DIAL, DIAL)
	_dial.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_root.add_child(_dial)
	var c := _dial.size * 0.5
	_sky = Kit.sprite(Kit.DIR + "dial_sky.png", c, Vector2(DIAL, DIAL) * 0.74)
	var sm := ShaderMaterial.new()
	sm.shader = Kit.shader("dial_sky", SKY_SHADER)
	_sky.material = sm
	_dial.add_child(_sky)
	_sun = Kit.sprite(Kit.DIR + "dial_sun.png", c, Vector2(DIAL, DIAL) * 0.5)
	_dial.add_child(_sun)
	_moon = Kit.sprite(Kit.DIR + "dial_moon.png", c, Vector2(DIAL, DIAL) * 0.36)
	_dial.add_child(_moon)
	_dial.add_child(Kit.sprite(Kit.DIR + "dial_frame.png", c, Vector2(DIAL, DIAL)))

	var x := DIAL + 8.0
	_season_icon = Kit.sprite("", Vector2(x + 16, 50), Vector2(34, 34))
	_root.add_child(_season_icon)
	_season = Kit.soft_label("", Kit.lining(Kit.SERIF_ITALIC), 32, Kit.STONE)
	_season.position = Vector2(x + 38, 30)
	_root.add_child(_season)

	_people_icon = Kit.sprite(Kit.DIR + "icon_people.png", Vector2(x + 16, 100), Vector2(28, 28))
	_root.add_child(_people_icon)
	_people = Kit.soft_label("", Kit.numbers(), 28, Kit.STONE)
	_people.position = Vector2(x + 36, 82)
	_root.add_child(_people)
	_life_icon = Kit.sprite(Kit.DIR + "icon_life.png", Vector2(x + 112, 100), Vector2(30, 30))
	_root.add_child(_life_icon)
	_life = Kit.soft_label("", Kit.numbers(), 28, Kit.STONE)
	_life.position = Vector2(x + 132, 82)
	_root.add_child(_life)

	# Hovering a piece explains it in a small painted glass tooltip (the spell bar's).
	_hover_zone(&"time", Rect2(Vector2.ZERO, Vector2(DIAL, DIAL)))
	_hover_zone(&"season", Rect2(x, 28, 150, 44))
	_hover_zone(&"people", Rect2(x, 80, 90, 40))
	_hover_zone(&"life", Rect2(x + 94, 80, 100, 40))
	_tip = PanelContainer.new()
	_tip.mouse_filter = Control.MOUSE_FILTER_IGNORE
	var t := Kit.tex(Kit.SPELLS + "tooltip.png")
	if t:
		var sb := StyleBoxTexture.new()
		sb.texture = t
		# One line of words: tall enough for the painted corners (48 px each).
		sb.set_texture_margin_all(48)
		sb.content_margin_left = 58
		sb.content_margin_right = 46
		sb.content_margin_top = 20
		sb.content_margin_bottom = 22
		_tip.add_theme_stylebox_override("panel", sb)
	_tip.custom_minimum_size = Vector2(0, 98)
	_tip_label = Kit.caption("", Kit.lining(Kit.SERIF_ITALIC), 25, Kit.STONE)
	_tip_label.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	_tip.add_child(_tip_label)
	_tip.position = Vector2(DIAL * 0.5, DIAL + 8.0)
	_tip.visible = false
	_root.add_child(_tip)


func _hover_zone(key: StringName, r: Rect2) -> void:
	var z := Control.new()
	z.position = r.position
	z.size = r.size
	z.mouse_filter = Control.MOUSE_FILTER_PASS
	z.mouse_entered.connect(func() -> void: _show_tip(key))
	z.mouse_exited.connect(func() -> void: _show_tip(&""))
	_root.add_child(z)


func _show_tip(key: StringName) -> void:
	_tip_key = key
	_tip.visible = key != &""
	_update_tip()
	_tip.reset_size()


func _update_tip() -> void:
	match _tip_key:
		&"time":
			_tip_label.text = "%s, %d:%02d" % [_part_of_day(_hour), int(_hour), int(fposmod(_hour, 1.0) * 60.0)]
		&"season":
			_tip_label.text = "%s on this little world" % (SEASONS[_season_i] if _season_i >= 0 else "Spring")
		&"people":
			_tip_label.text = "%d of the Bloom live here" % maxi(_people_n, 0)
		&"life":
			_tip_label.text = "%d%% of the land lives again" % roundi(maxf(_life_shown, 0.0) * 100.0)


static func _part_of_day(h: float) -> String:
	if h < 5.0 or h >= 21.0:
		return "Night"
	if h < 7.0:
		return "Dawn"
	if h < 11.0:
		return "Morning"
	if h < 14.0:
		return "Midday"
	if h < 18.0:
		return "Afternoon"
	return "Dusk"


func set_info(info: Dictionary) -> void:
	var hour := float(info.get("hour", _hour_target))
	_hour_target = hour
	if not _shown:
		_hour = hour
	var s := int(floor(fposmod(float(info.get("season", 0.0)), 1.0) * 4.0)) % 4
	if s != _season_i:
		_season_i = s
		_season.text = SEASONS[s]
		_season_icon.texture = Kit.hud_tex(SEASON_FILES[s])
	var n := int(info.get("people", 0))
	if n != _people_n:
		if _people_n >= 0 and not Kit.quick() and is_inside_tree():
			_pop(_people_icon)
		_people_n = n
		_people.text = str(n)
	_life_target = clampf(float(info.get("life", 0.0)), 0.0, 1.0)
	if _life_shown < 0.0 or Kit.quick():
		_life_shown = _life_target
	if not _shown:
		_shown = true
		if Kit.quick() or not is_inside_tree():
			_root.modulate.a = 1.0
		else:
			var t := create_tween().set_trans(Tween.TRANS_SINE)
			t.tween_property(_root, "modulate:a", 1.0, 1.6)
	_update_dial()


## Hidden until the next set_info (back at the title).
func reset() -> void:
	_shown = false
	_show_tip(&"")
	_root.modulate.a = 0.0
	_people_n = -1
	_life_shown = -1.0


func _pop(c: Control) -> void:
	c.pivot_offset = c.size * 0.5
	var t := create_tween()
	t.tween_property(c, "scale", Vector2.ONE * 1.25, 0.15)
	t.tween_property(c, "scale", Vector2.ONE, 0.4).set_trans(Tween.TRANS_BACK)


func _process(delta: float) -> void:
	if not _shown:
		return
	# The hour moves on between updates; follow it the short way round the clock.
	var d := fposmod(_hour_target - _hour + 12.0, 24.0) - 12.0
	_hour = fposmod(_hour + d * (1.0 - exp(-delta * 2.0)), 24.0)
	var old := _life_shown
	_life_shown = move_toward(_life_shown, _life_target, delta * 0.05)
	if _life_shown != old or _life.text == "":
		_life.text = "%d%%" % roundi(_life_shown * 100.0)
	_update_dial()
	if _tip.visible:
		_update_tip()


## The sky wheel has noon at the top, dawn at the left, dusk at the right and midnight at the bottom;
## the dial is a window onto the part of it at the current hour (as if the wheel turned under the
## ember bud), so it shows the colour of the sky right now.
func _update_dial() -> void:
	(_sky.material as ShaderMaterial).set_shader_parameter("angle", deg_to_rad((_hour - 12.0) * 15.0))
	var day := smoothstep(5.2, 6.8, _hour) * (1.0 - smoothstep(17.6, 19.2, _hour))
	_sun.modulate.a = day
	_moon.modulate.a = 1.0 - day
	var breathe := 1.0 + 0.03 * sin(Time.get_ticks_msec() * 0.0015)
	_sun.scale = Vector2.ONE * breathe
	_sun.rotation = Time.get_ticks_msec() * 0.00008


## The window onto the sky wheel: a clean circle showing the wheel near its rim at the current hour
## (`angle`), a little darker toward the gold ring so the sun or moon reads.
const SKY_SHADER := """shader_type canvas_item;
uniform float angle = 0.0;
uniform float zoom = 0.5;
uniform float lift = 0.22;
void fragment() {
	vec2 p = UV - 0.5;
	float r = length(p);
	vec2 q = p * zoom + vec2(0.0, -lift);
	float c = cos(angle);
	float s = sin(angle);
	q = vec2(c * q.x - s * q.y, s * q.x + c * q.y);
	vec4 col = texture(TEXTURE, q + 0.5);
	col.a = smoothstep(0.5, 0.49, r);
	col.rgb *= mix(0.72, 1.0, smoothstep(0.5, 0.12, r));
	COLOR = col * COLOR;
}"""
