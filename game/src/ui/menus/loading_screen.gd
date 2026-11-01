extends CanvasLayer
## LoadingScreen (autoload): covers the screen from the first frame until Main has built the world.
## A painted illustration (art/inbox/menu_loading_art), the logo, a gold vine that grows leaves toward an
## ember as the world is made, the stage Main reports, and rotating lore and tips. finish() lets the
## first frames of the world settle behind it, then fades out into the title (art/mockups/menu5_loading.png).
##
## Main's generation blocks whole frames, so nothing here counts frames: every animation is a function of
## wall-clock time (a frame after a stall shows exactly where the animation should be), and the vine eases
## toward each new stage over the frames that follow instead of jumping. While a stage runs, the vine keeps
## creeping a little so it never looks stuck.
##
## API: set_progress(t, text), finish(), cover() (back over the world, e.g. quitting to the title),
## is_covering(), signals fading and faded_out. Dev flags: --loading=T (hold at T, for shots), --loading-art=ridge|planet,
## --loading-hold (ignore finish()).

## The fade into the world begins (the title starts its intro here).
signal fading
signal faded_out

const M := preload("res://src/ui/menus/menu_style.gd")
const ART := {
	&"ridge": "res://assets/ui/menus/loading_ridge.jpg",
	&"planet": "res://assets/ui/menus/loading_planet.jpg",
}
const LINES: Array[String] = [
	"The ash remembers what it was.",
	"Rain on high ground: the water finds the valleys on its own.",
	"A god fell here, and the world went grey with grief.",
	"Liora's name means \u201cmy light\u201d. The Bloom gave it to her.",
	"Seeds take best on damp ground, close to running water.",
	"Where water runs, life follows.",
	"The greener the world, the faster Liora's strength returns.",
	"Under the ash, the old roots are only sleeping.",
	"Click the land to walk Liora there. Drag to cross the world.",
	"Every ember wants to be a seed.",
	"Liora hears the echo of the fallen god. No one else does.",
	"V starts a cinematic tour. F12 keeps a picture.",
	"The Bloom kept one spring alive through the long dusk.",
	"Esc pauses the world and opens the menu.",
]
const LINE_SECONDS := 7.5
const VINE_W := 900.0
const VINE_H := 76.0
## The amber jewels at the centre of vine_track.png's end scrolls (fractions of its width): the ember
## sets out from the left one and blooms on the right one; the scrolls reach to SCROLL_U.
const STEM_U0 := 0.105
const STEM_U1 := 0.894
const SCROLL_U := 0.155

var _layer: CanvasLayer
var _root: Control
var _art: TextureRect
var _logo: TextureRect
var _stage: Label
var _lore: Label
var _vine_box: Control
var _vine_lit: TextureRect
var _vine_mat: ShaderMaterial
var _ahead_mat: ShaderMaterial
var _ember: Control
var _ember_glow: TextureRect
var _ember_flame: TextureRect
var _sparks: GPUParticles2D
var _bloom: TextureRect
var _leaves: Array[Dictionary] = []

var _covering := false
var _finishing := false
var _target := 0.0
var _shown := 0.0
var _stage_at := 0.0
var _shown_at := 0.0
var _last_t := 0.0
var _line := 0
var _line_at := 0.0
var _art_id := &"ridge"
var _stage_text := ""
var _calm_frames := 0
var _bloom_at := -1.0
var _fade_at := -1.0
var _cover_from := -1.0
var _hold := -1.0


func _ready() -> void:
	layer = 100
	process_mode = Node.PROCESS_MODE_ALWAYS
	# Fullscreen (and the rest) from the very first frame, not after the world has been generated.
	GameSettings.load_settings()
	GameSettings.apply()
	_hold = float(Shot.arg("loading", "-1"))
	_art_id = StringName(Shot.arg("loading-art", "ridge"))
	_line = randi() % LINES.size() if not Shot.active() else 0
	_layer = M.host(self)
	_build()
	_show(true)
	if _hold >= 0.0:
		set_progress(_hold, String(Shot.arg("loading-text", "Shaping the world")))
		_shown = _hold


## Main reports each startup stage: t in 0..1 and what is happening ("Shaping the world").
func set_progress(t: float, text := "") -> void:
	print("[Loading] %d%% %s" % [int(t * 100.0), text])
	if not _covering:
		_show(true)
	if _hold >= 0.0 and t != _hold:
		return
	_target = maxf(_target, clampf(t, 0.0, 1.0))
	_stage_at = _now()
	if text != "" and text != _stage_text:
		_stage_text = text
		_set_stage(text)


## The world is ready: complete the vine, let the first frames settle, then fade into the game.
func finish() -> void:
	if _hold >= 0.0 or Shot.args.has("loading-hold") or not _covering:
		return
	if Shot.active():
		fading.emit()
		_hide()
		return
	_finishing = true
	_target = 1.0
	_calm_frames = 0


func is_covering() -> bool:
	return _covering


## Fades the loading screen back in over whatever is showing (quitting to the title); await it.
func cover(text := "") -> void:
	_art_id = &"planet" if _art_id == &"ridge" else &"ridge"
	_art.texture = M.tex(ART[_art_id])
	_show(false)
	_target = 0.0
	_shown = 0.0
	if text != "":
		_stage_text = text
		_set_stage(text)
	_cover_from = _now()
	_root.modulate.a = 0.0
	await get_tree().create_timer(0.75, true).timeout
	_root.modulate.a = 1.0


# --- Building --------------------------------------------------------------------------------------

func _build() -> void:
	_root = M.full_rect()
	_root.mouse_filter = Control.MOUSE_FILTER_STOP  # nothing behind it takes clicks while it covers
	_layer.add_child(_root)

	var black := ColorRect.new()
	black.color = Color(0.02, 0.025, 0.04)
	black.set_anchors_preset(Control.PRESET_FULL_RECT)
	black.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_root.add_child(black)
	_art = TextureRect.new()
	_art.texture = M.tex(ART[_art_id])
	_art.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	_art.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_COVERED
	_art.set_anchors_preset(Control.PRESET_FULL_RECT)
	_art.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_root.add_child(_art)

	var ash := M.particles(M.FX + "ash_flakes.png", 26, 24.0)
	ash.position = Vector2(-80, 560)
	var am := ash.process_material as ParticleProcessMaterial
	am.emission_shape = ParticleProcessMaterial.EMISSION_SHAPE_BOX
	am.emission_box_extents = Vector3(40, 600, 0)
	am.direction = Vector3(1, 0.1, 0)
	am.spread = 14.0
	am.initial_velocity_min = 30.0
	am.initial_velocity_max = 75.0
	am.gravity = Vector3(0, 4, 0)
	am.angular_velocity_min = -40.0
	am.angular_velocity_max = 40.0
	am.scale_min = 0.06
	am.scale_max = 0.12
	am.turbulence_enabled = true
	am.turbulence_noise_strength = 5.0
	ash.modulate = Color(1, 1, 1, 0.4)
	_root.add_child(ash)

	_logo = TextureRect.new()
	_logo.texture = M.tex("res://assets/ui/logo.png")
	_logo.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	_logo.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT
	_logo.position = Vector2(84, 54)
	_logo.size = Vector2(600, 600.0 * M.aspect(_logo.texture))
	_logo.material = M.sheen_material(9.0)
	_logo.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_root.add_child(_logo)

	# The bottom band: stage, vine, lore; centred whatever the window's aspect.
	var band := Control.new()
	band.anchor_left = 0.5
	band.anchor_right = 0.5
	band.anchor_top = 1.0
	band.anchor_bottom = 1.0
	band.offset_left = -600
	band.offset_right = 600
	band.offset_top = -250
	band.offset_bottom = 0
	band.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_root.add_child(band)

	_stage = M.label("", M.caps_spaced(), 29, Color(1.0, 0.88, 0.62))
	_stage.add_theme_color_override("font_outline_color", Color(0.04, 0.03, 0.02, 0.6))
	_stage.add_theme_constant_override("outline_size", 7)
	_stage.add_theme_constant_override("shadow_outline_size", 14)
	_stage.add_theme_color_override("font_shadow_color", Color(0.02, 0.015, 0.01, 0.45))
	_stage.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_stage.position = Vector2(0, 16)
	_stage.size = Vector2(1200, 46)
	band.add_child(_stage)

	_vine_box = Control.new()
	_vine_box.position = Vector2(600 - VINE_W * 0.5, 72)
	_vine_box.size = Vector2(VINE_W, VINE_H)
	_vine_box.mouse_filter = Control.MOUSE_FILTER_IGNORE
	band.add_child(_vine_box)
	var vine_tex := M.tex(M.MENUS + "vine_track.png")
	var ahead := TextureRect.new()
	ahead.texture = vine_tex
	ahead.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	ahead.stretch_mode = TextureRect.STRETCH_SCALE
	ahead.size = _vine_box.size
	ahead.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_ahead_mat = _vine_material(true)
	ahead.material = _ahead_mat
	_vine_box.add_child(ahead)
	_vine_lit = TextureRect.new()
	_vine_lit.texture = vine_tex
	_vine_lit.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	_vine_lit.stretch_mode = TextureRect.STRETCH_SCALE
	_vine_lit.size = _vine_box.size
	_vine_lit.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_vine_mat = _vine_material(false)
	_vine_lit.material = _vine_mat
	_vine_box.add_child(_vine_lit)
	_place_leaves()

	_ember = Control.new()
	_ember.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_vine_box.add_child(_ember)
	_ember_glow = M.image(M.FX + "soft_glow.png", Vector2(150, 150), Vector2(-75, -75))
	_ember_glow.material = M.additive()
	_ember_glow.modulate = Color(1.0, 0.6, 0.25, 0.75)
	_ember.add_child(_ember_glow)
	_ember_flame = M.image(M.MENUS + "ember_tip.png", Vector2(46, 46), Vector2(-23, -27))
	_ember_flame.pivot_offset = Vector2(23, 34)
	_ember_flame.material = M.additive()
	_ember.add_child(_ember_flame)
	_sparks = M.particles(M.FX + "embers.png", 14, 2.2, true)
	var sm := _sparks.process_material as ParticleProcessMaterial
	sm.emission_shape = ParticleProcessMaterial.EMISSION_SHAPE_SPHERE
	sm.emission_sphere_radius = 6.0
	sm.direction = Vector3(-0.3, -1, 0)
	sm.spread = 40.0
	sm.initial_velocity_min = 14.0
	sm.initial_velocity_max = 38.0
	sm.gravity = Vector3(-6, -10, 0)
	sm.scale_min = 0.04
	sm.scale_max = 0.08
	sm.turbulence_enabled = true
	sm.turbulence_noise_strength = 2.0
	_sparks.local_coords = false
	_sparks.preprocess = 0.0
	_ember.add_child(_sparks)

	_bloom = M.image(M.MENUS + "bloom.png", Vector2(92, 92))
	_bloom.pivot_offset = Vector2(46, 80)
	_bloom.position = Vector2(VINE_W * STEM_U1 - 46, VINE_H * 0.5 - 80)
	_bloom.scale = Vector2.ZERO
	_vine_box.add_child(_bloom)

	_lore = M.label(LINES[_line], M.SERIF_ITALIC, 34, Color(0.95, 0.92, 0.86, 0.94))
	_lore.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_lore.position = Vector2(0, 156)
	_lore.size = Vector2(1200, 44)
	band.add_child(_lore)


func _vine_material(ahead: bool) -> ShaderMaterial:
	var sh := Shader.new()
	sh.code = """shader_type canvas_item;
uniform float tip = 0.0;      // the growing tip, in UV.x
uniform bool ahead = false;   // draw the part not grown yet, faint and cool
void fragment() {
	vec4 c = texture(TEXTURE, UV) * COLOR;
	float grown = 1.0 - smoothstep(tip - 0.006, tip + 0.002, UV.x);
	if (ahead) {
		float l = dot(c.rgb, vec3(0.3, 0.59, 0.11));
		c.rgb = mix(vec3(l), c.rgb, 0.35) * 0.8;
		c.a *= 0.3 * (1.0 - grown * 0.98);
	} else {
		c.a *= grown;
		// The newest stretch is still warm from the ember.
		float near = exp(-pow((tip - UV.x) / 0.04, 2.0));
		c.rgb += vec3(1.0, 0.55, 0.18) * near * 0.9;
	}
	COLOR = c;
}"""
	var m := ShaderMaterial.new()
	m.shader = sh
	m.set_shader_parameter("ahead", ahead)
	return m


## Leaves along the stem, alternating above and below, each unfurling as the vine reaches it.
func _place_leaves() -> void:
	var pair := M.tex(M.MENUS + "leaf_pair.png")
	var x0 := VINE_W * SCROLL_U + 12.0
	var x1 := VINE_W * (1.0 - SCROLL_U) - 8.0
	var rng := RandomNumberGenerator.new()
	rng.seed = 11
	var x := x0
	var i := 0
	while x < x1:
		var up := i % 2 == 0
		var r := TextureRect.new()
		r.texture = pair
		r.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
		r.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_CENTERED
		var s := rng.randf_range(28.0, 38.0) * (0.8 if i % 3 == 1 else 1.0)
		r.size = Vector2(s, s)
		r.pivot_offset = Vector2(s * 0.5, s)
		r.position = Vector2(x - s * 0.5, VINE_H * 0.5 - s + 2.0)
		r.rotation = rng.randf_range(-0.35, 0.1) + (PI if not up else 0.0)
		r.flip_h = rng.randf() < 0.5
		r.scale = Vector2.ZERO
		r.mouse_filter = Control.MOUSE_FILTER_IGNORE
		_vine_box.add_child(r)
		_leaves.append({node = r, u = x / VINE_W, born = -1.0})
		x += rng.randf_range(30.0, 42.0)
		i += 1


# --- Behaviour -------------------------------------------------------------------------------------

func _now() -> float:
	return Time.get_ticks_usec() / 1e6


func _show(fresh: bool) -> void:
	_covering = true
	_finishing = false
	_bloom_at = -1.0
	_fade_at = -1.0
	_layer.visible = true
	visible = true
	_root.modulate.a = 1.0
	_shown_at = _now()
	_last_t = _shown_at
	_line_at = _shown_at
	if fresh:
		_logo.modulate.a = 0.0
	_bloom.scale = Vector2.ZERO
	for l in _leaves:
		l.born = -1.0
		(l.node as Control).scale = Vector2.ZERO
	set_process(true)


func _hide() -> void:
	_covering = false
	_finishing = false
	_layer.visible = false
	visible = false
	set_process(false)
	faded_out.emit()


func _set_stage(text: String) -> void:
	_stage.text = text.to_upper()
	_stage.modulate.a = 0.0


func _process(_delta: float) -> void:
	var now := _now()
	# Smoothing uses a capped step: after a long stalled frame the vine still grows visibly.
	var dt := clampf(now - _last_t, 0.0, 1.0 / 20.0)
	_last_t = now
	var age := now - _shown_at

	# The vine: ease toward the stage, creep a little while the stage runs.
	var creep := 0.0 if _finishing or _hold >= 0.0 else 0.07 * (1.0 - exp(-(now - _stage_at) / 6.0))
	var goal := minf(_target + creep, 1.0 if _finishing else 0.97)
	_shown = minf(_shown + (goal - _shown) * (1.0 - exp(-dt * (6.0 if _finishing else 4.0))), goal)
	if _finishing and _shown > 0.995:
		_shown = 1.0
	var tip := lerpf(STEM_U0, STEM_U1, _shown)
	_vine_mat.set_shader_parameter("tip", tip)
	_ahead_mat.set_shader_parameter("tip", tip)
	_ember.position = Vector2(VINE_W * tip, VINE_H * 0.5)
	var flick := 0.86 + 0.1 * sin(now * 9.0) + 0.06 * sin(now * 23.0 + 1.3)
	_ember_flame.scale = Vector2(1.0, 1.0 + 0.08 * sin(now * 7.0)) * flick
	_ember_glow.modulate.a = 0.55 + 0.25 * flick
	for l in _leaves:
		var node := l.node as Control
		if l.born < 0.0 and tip > float(l.u) + 0.008:
			l.born = now
		if l.born >= 0.0:
			var k := clampf((now - float(l.born)) / 0.7, 0.0, 1.0)
			node.scale = Vector2.ONE * _back_out(k)

	# Text: the stage fades in, the lore turns every few seconds.
	_stage.modulate.a = minf(_stage.modulate.a + dt * 2.5, 1.0)
	_logo.modulate.a = clampf(age / 1.2, 0.0, 1.0) if not Shot.active() else 1.0
	if not Shot.active():
		var phase := now - _line_at
		if phase > LINE_SECONDS:
			_line = (_line + 1) % LINES.size()
			_lore.text = LINES[_line]
			_line_at = now
			phase = 0.0
		_lore.modulate.a = smoothstep(0.0, 0.9, phase) * (1.0 - smoothstep(LINE_SECONDS - 0.9, LINE_SECONDS, phase))
	# A slow push in on the painting.
	_art.pivot_offset = _art.size * Vector2(0.55, 0.5)
	_art.scale = Vector2.ONE * (1.0 + 0.045 * (1.0 - exp(-age / 30.0)))

	if _cover_from >= 0.0:
		_root.modulate.a = clampf((now - _cover_from) / 0.7, 0.0, 1.0)
		if _root.modulate.a >= 1.0:
			_cover_from = -1.0
	if _finishing:
		_finish_step(now)


## After finish(): wait for the vine to complete and the world's first frames to stop stalling (shader
## compiles happen behind the cover), bloom the ember, then fade out.
func _finish_step(now: float) -> void:
	_calm_frames = _calm_frames + 1 if get_process_delta_time() < 0.1 else 0
	if _bloom_at < 0.0 and _shown >= 1.0 and (_calm_frames >= 6 or now - _stage_at > 5.0) and now - _shown_at > 1.2:
		_bloom_at = now
		_ember.visible = false
	if _bloom_at >= 0.0:
		var k := clampf((now - _bloom_at) / 0.6, 0.0, 1.0)
		_bloom.scale = Vector2.ONE * _back_out(k)
		_bloom.rotation = sin(now * 1.6) * 0.04
		if _fade_at < 0.0 and k >= 1.0:
			_fade_at = now + 0.2
			fading.emit()
	if _fade_at >= 0.0 and now >= _fade_at:
		var f := clampf((now - _fade_at) / 1.3, 0.0, 1.0)
		_root.modulate.a = 1.0 - f * f * (3.0 - 2.0 * f)
		if f >= 1.0:
			_ember.visible = true
			_hide()


static func _back_out(k: float) -> float:
	var c1 := 1.70158
	var c3 := c1 + 1.0
	return 1.0 + c3 * pow(k - 1.0, 3.0) + c1 * pow(k - 1.0, 2.0)
