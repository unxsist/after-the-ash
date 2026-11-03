extends Node3D
## Magic harness (Milestone 6, "Mana and magic"): the real Caster on a patch of a 400 m sphere centred on
## (0, 400, 0), with stand-ins for the world (MagicData: flat ground at sea level + 0; MagicWorld: brushes are
## recorded, timers run), the tribe (MagicTribe: a crowd that prays, and logs reactions) and the village
## (MagicVillage: accepts totems). Liora casts through the same path as in the game.
##
## Modes (user args after `--`):
##   --mode=spells  (default) Liora casts each spell; six frames through anticipation, flight, impact and the
##                  spell's signature make one contact sheet per spell: <shot>_<spell>.jpg (--spells=rain,...)
##   --mode=motes   a praying crowd streams motes to Liora, seen from --dists=16,45,95 m: <shot>_motes_<d>.jpg
##   --mode=totems  a prayer totem is placed, then a call to prayer: <shot>_totems.jpg (a sheet)
##   --mode=bar     the spell bar: the Totems group, a cooldown sweep, inflow glints, tooltips: <shot>_bar_*.jpg
##   --mode=reach   (M7) out of reach: the aim with its dotted path, Liora walking into range (the pending
##                  order's ghost), the cast from her stand point and the gentle rain: <shot>_reach.jpg
##   --mode=logic   checks without pictures (run it --headless): compile, mana and motes, totems and refunds,
##                  cooldown, reactions, save/load, prewarm. Prints PASS/FAIL and exits with the failure count.
## Common: --time=day|dusk|night, --step=0.1 (seconds per frame; pass --fixed-fps 4 before --).
##   godot --rendering-driver vulkan --fixed-fps 4 res://scenes/dev/magic_test.tscn -- --mode=spells \
##       --shot=the working notes --shot-size=640x360

const R := 400.0
const GALLERY := preload("res://src/dev/gallery.gd")
const CATALOG := "res://assets/models/catalog.json"
const TIMES := {
	"day": {"sun": Vector2(34, -60), "moon": Vector2(-30, 200)},
	"dusk": {"sun": Vector2(6, -150), "moon": Vector2(-10, 250)},
	"night": {"sun": Vector2(-35, 120), "moon": Vector2(42, 20)},
}
## Per spell: target distance (m, in front of Liora), camera distance, look height, and the capture times
## after the cast starts as [label, seconds] with W = the gather, T = the impact.
const SPELL_SETUPS := {
	&"rain": {"dist": 20.0, "cam": 95.0, "look": 40.0, "side": 0.75, "fov": 72.0},
	&"spring": {"dist": 11.0, "cam": 15.0, "look": 2.5, "side": 0.9},
	&"seed": {"dist": 11.0, "cam": 15.0, "look": 1.5, "side": 0.9},
	&"uplift": {"dist": 22.0, "cam": 62.0, "look": 5.0, "side": 0.8},
	&"volcano": {"dist": 26.0, "cam": 52.0, "look": 9.0, "side": 0.8},
	&"wetland": {"dist": 16.0, "cam": 34.0, "look": 2.0, "side": 0.85},
	&"rootbind": {"dist": 14.0, "cam": 28.0, "look": 2.0, "side": 0.85},
}

var mode := "spells"
var data: MagicData
var world: MagicWorld
var caster: Caster
var hero: Heroine
var tribe: MagicTribe
var village: MagicVillage
var cam: Camera3D
var crowd: Crowd
var _clock := 0.0
var _base := ""
var _caption: Label
var _fails := 0


func _ready() -> void:
	mode = String(Shot.arg("mode", "spells"))
	if mode == "logic":
		_logic.call_deferred()
		return
	Shot.hold()
	# The boot splash covers everything until someone says the world is ready.
	LoadingScreen.finish()
	_base = String(Shot.arg("shot", "the working notes")).get_basename()
	var fps := float(Shot.arg("fps", "4"))
	Engine.time_scale = float(Shot.arg("step", "0.1")) * fps
	var tod := String(Shot.arg("time", "dusk" if mode == "motes" else "day"))
	_lights(tod)
	_ground()
	_props()
	_setup_world()
	cam = Camera3D.new()
	cam.fov = 50.0
	cam.near = 0.1
	cam.far = 4000.0
	add_child(cam)
	cam.current = true
	_caption = Label.new()
	_caption.add_theme_font_override("font", SpellBar.CAPS)
	_caption.add_theme_font_size_override("font_size", 34)
	_caption.add_theme_color_override("font_color", Color(1.0, 0.9, 0.7))
	_caption.add_theme_color_override("font_shadow_color", Color(0, 0, 0, 0.8))
	_caption.add_theme_constant_override("shadow_offset_y", 2)
	_caption.add_theme_constant_override("shadow_outline_size", 6)
	_caption.position = Vector2(28, 18)
	var layer := CanvasLayer.new()
	layer.layer = 20
	Shot.ui_parent().add_child.call_deferred(layer)
	layer.add_child(_caption)
	await _frames(3)
	match mode:
		"motes":
			await _run_motes()
		"totems":
			await _run_totems()
		"bar":
			await _run_bar()
		"reach":
			await _run_reach()
		_:
			await _run_spells()
	print("magic_test: done")
	# Exit hard like Shot does: a normal quit on lavapipe can spin in cleanup for a long time.
	OS.kill(OS.get_process_id())


func _process(delta: float) -> void:
	_clock += delta


# --- The world, the tribe and the caster ---------------------------------------------------------

func _setup_world() -> void:
	data = MagicData.new()
	data.life_fraction = 0.3
	world = MagicWorld.new()
	world.data = data
	add_child(world)
	village = MagicVillage.new()
	village.center = Vector3.UP * R
	add_child(village)
	tribe = MagicTribe.new()
	add_child(tribe)
	hero = Heroine.new()
	add_child(hero)
	hero.setup(null)
	hero.sun_direction = _dir(TIMES.get(String(Shot.arg("time", "day")), TIMES.day).sun)
	hero.place(Vector3.UP, Vector3.FORWARD)
	caster = Caster.new()
	caster.data = data
	caster.world = world
	caster.fx_parent = self
	add_child(caster)
	caster.hero = hero
	caster.village = village
	caster.tribe = tribe


func _clear_fx() -> void:
	for n in get_children():
		if n is FxEffect or n is HeroineStreak:
			n.queue_free()
	await _frames(1)


func _surface(east: float, south: float) -> Vector3:
	return Vector3(east, R, south).normalized() * R


# --- Spells ------------------------------------------------------------------------------------------

func _run_spells() -> void:
	var ids := String(Shot.arg("spells", "rain,spring,wetland,seed,rootbind,uplift,volcano")).split(",", false)
	for sid in ids:
		var id := StringName(sid)
		if not SPELL_SETUPS.has(id):
			continue
		await _clear_fx()
		var st: Dictionary = SPELL_SETUPS[id]
		var target := _surface(0.0, -float(st.dist))
		hero.place(Vector3.UP, (target - Vector3.UP * R).normalized())
		await _frames(1)
		_frame_arc(target, float(st.cam), float(st.look), float(st.side))
		var feel := SpellDefs.feel(id)
		var w := Heroine.CAST_RELEASE * float(feel.windup)
		var travel := clampf(0.3 + (hero.staff_tip().distance_to(target)) / 42.0, 0.35, 1.5)
		var t_hit := w + travel
		var times: Array = []
		match id:
			&"rain":
				times = [["gathering the storm", w * 0.7], ["the light flies", w + travel * 0.45], ["impact", t_hit + 0.22],
					["clouds gather", t_hit + 1.6], ["the gust", t_hit + 2.5], ["rain", t_hit + 9.0]]
			&"spring":
				times = [["gathering", w * 0.7], ["the light flies", w + travel * 0.45], ["impact", t_hit + 0.22],
					["the spring bursts", t_hit + 0.55], ["spray", t_hit + 1.3], ["the spring", t_hit + 3.5]]
			&"seed":
				times = [["gathering", w * 0.7], ["the light flies", w + travel * 0.45], ["impact", t_hit + 0.2],
					["bursting into green", t_hit + 0.45], ["sparkles", t_hit + 1.1], ["afterglow", t_hit + 2.6]]
			&"uplift":
				times = [["gathering", w * 0.7], ["the light flies", w + travel * 0.45], ["impact", t_hit + 0.22],
					["the ground cracks", t_hit + 1.0], ["rising", t_hit + 3.0], ["dust", t_hit + 6.0]]
			&"volcano":
				times = [["gathering", w * 0.7], ["the light flies", w + travel * 0.45], ["impact", t_hit + 0.25],
					["the ground wakes", t_hit + 2.0], ["molten cracks", t_hit + 3.7], ["eruption", t_hit + 6.5]]
			&"wetland":
				times = [["gathering", w * 0.7], ["the light flies", w + travel * 0.45], ["impact", t_hit + 0.22],
					["water wells up", t_hit + 1.2], ["pools and reeds", t_hit + 3.5], ["the marsh", t_hit + 8.0]]
			&"rootbind":
				times = [["gathering", w * 0.7], ["the light flies", w + travel * 0.45], ["impact", t_hit + 0.22],
					["roots spread", t_hit + 0.9], ["the soil binds", t_hit + 1.7], ["bound", t_hit + 5.0]]
		caster.mana = SpellDefs.MANA_MAX
		_clock = 0.0
		caster.try_cast(id, target)
		var frames: Array[Image] = []
		for i in times.size():
			var entry: Array = times[i]
			# The gather close on Liora (the glyph, the swirl, the ember), the rest framed on the spell.
			if i == 0:
				cam.fov = 50.0
				_frame_near(target)
			else:
				cam.fov = float(st.get("fov", 50.0))
				_frame_arc(target, float(st.cam), float(st.look), float(st.side))
			await _wait_until(float(entry[1]))
			_caption.text = "%s  ·  %s  ·  %.1f s" % [String(SpellDefs.SPELLS[id].name), entry[0], _clock]
			await _frames(1)
			frames.append(await _grab())
		_save_sheet(frames, 3, "%s_%s.jpg" % [_base, sid])
		print("magic_test: %s reactions so far %s" % [sid, tribe.reaction_kinds()])


## M7: a rain beyond Liora's reach. The aim keeps the area and adds a faint dotted path to where she will
## stand; the click sends her (the pending order's dimmer area stays on the target), she casts from inside
## her reach, and the soft rain falls.
func _run_reach() -> void:
	await _clear_fx()
	var target := _surface(8.0, -64.0)
	hero.place(Vector3.UP, (target - Vector3.UP * R).normalized())
	caster._bar_script = null  # no spell bar in these pictures
	caster.enabled = true
	await _frames(1)
	var m: TargetMarker = caster._marker
	caster.select(&"rain")  # (no camera here: the caster leaves the aim where this puts it)
	m.visible = true
	m.place(target, target.normalized())
	m.set_valid(true)
	var stand := caster._plan_stand(&"rain", target)
	m.set_walk(hero.global_position, stand.pos)
	var mid := (Vector3.UP * R).lerp(target, 0.55)
	cam.fov = 55.0
	_frame_arc(mid, 58.0, 4.0, 0.9)
	_clock = 0.0
	var frames: Array[Image] = []
	await _wait_until(0.8)
	_caption.text = "Rain, out of reach  ·  the aim and her path"
	await _frames(1)
	frames.append(await _grab())
	caster.mana = SpellDefs.MANA_MAX
	caster.order_cancelled.connect(func(id: StringName) -> void: print("magic_test: order cancelled: ", id, " at ", _clock))
	caster.cast.connect(func(id: StringName, _p: Vector3) -> void: print("magic_test: cast ", id, " at ", _clock))
	caster.try_cast(&"rain", target)
	m.clear_walk()
	m.visible = false
	await _wait_until(4.0)
	_caption.text = "Rain  ·  she goes in reach  ·  %.0f s" % _clock
	await _frames(1)
	frames.append(await _grab())
	while caster.has_order() and _clock < 90.0:
		await _frames(1)
	var t_cast := _clock
	_frame_arc(target.lerp(hero.global_position, 0.3), 62.0, 14.0, 0.8)
	for e in [["she casts", 0.5], ["the clouds gather", 3.2], ["a gentle rain", 8.0], ["soaking in", 14.0]]:
		await _wait_until(t_cast + float(e[1]))
		_caption.text = "Rain  ·  %s  ·  %.0f s" % [e[0], _clock]
		await _frames(1)
		frames.append(await _grab())
	_save_sheet(frames, 3, "%s_reach.jpg" % _base)


## Close on Liora from the front and a little to the side, looking down at the glyph under her.
func _frame_near(target: Vector3) -> void:
	var a := Vector3.UP * R
	var along := (target - a).normalized()
	var side := along.cross(Vector3.UP).normalized()
	cam.look_at_from_position(a + along * 5.5 + side * 3.0 + Vector3.UP * 3.4, a + Vector3.UP * 1.0, Vector3.UP)


## Side-on to the line from Liora to the target, both in frame.
func _frame_arc(target: Vector3, dist: float, look_h: float, side_k: float) -> void:
	var a := Vector3.UP * R
	var mid := (a + target) * 0.5
	var along := (target - a).normalized()
	var side := along.cross(Vector3.UP).normalized()
	var eye := mid + side * dist * side_k - along * dist * 0.45 + Vector3.UP * dist * 0.32
	cam.look_at_from_position(eye, mid + Vector3.UP * look_h, Vector3.UP)


# --- Motes -------------------------------------------------------------------------------------------

func _run_motes() -> void:
	_caption.text = ""
	var center := _surface(0.0, -16.0)
	_spawn_crowd(center, 22, &"pray")
	hero.place(Vector3.UP, (center - Vector3.UP * R).normalized())
	caster.mana = 10.0
	# Let the stream settle (motes take a few seconds to fly).
	_clock = 0.0
	await _wait_until(float(Shot.arg("settle", "7")))
	for d in _floats(String(Shot.arg("dists", "16,45,95"))):
		var mid := (Vector3.UP * R + center) * 0.5
		var eye := mid + Vector3(d * 0.75, d * 0.55, d * 0.35)
		cam.look_at_from_position(eye, mid + Vector3.UP * 3.0, Vector3.UP)
		_caption.text = "Worship · motes from %d praying villagers · %d m" % [tribe.spots.size(), int(d)]
		await _frames(2)
		await _capture("%s_motes_%03d.jpg" % [_base, int(d)])
	print("magic_test: motes in flight %d, mana %.1f, worship rate %.2f/s" % [caster._motes.in_flight(), caster.mana,
		caster.mana_rates().get(&"worship", 0.0)])


## A ring of villagers around `center` playing `clip`; their positions feed MagicTribe.worshippers().
func _spawn_crowd(center: Vector3, n: int, clip: StringName) -> void:
	crowd = Crowd.new()
	add_child(crowd)
	crowd.setup(64)
	crowd.follow_camera = true
	var rng := RandomNumberGenerator.new()
	rng.seed = 7
	var names := crowd.variant_names
	var up := center.normalized()
	var e := up.cross(Vector3.FORWARD).normalized()
	var s := up.cross(e)
	for i in n:
		var ring := 4.0 if i < 10 else 6.5
		var a := TAU * float(i) / (10.0 if i < 10 else float(n - 10)) + (0.3 if i >= 10 else 0.0)
		var p := (center + (e * cos(a) + s * sin(a)) * ring).normalized() * R
		var pu := p.normalized()
		var to_c := (center - p)
		var fwd := (to_c - pu * to_c.dot(pu)).normalized()
		var v: StringName = names[i % names.size()]
		var h := crowd.spawn(v)
		crowd.set_xform(h, Transform3D(Basis(pu.cross(fwd), pu, fwd), p))
		crowd.set_look(h, Crowd.random_look(v, rng))
		crowd.play(h, clip, 1.0, rng.randf())
		tribe.spots.append(p)


# --- Totems and the call to prayer ---------------------------------------------------------------

func _run_totems() -> void:
	var spot := _surface(6.0, -12.0)
	var center := _surface(-4.0, -18.0)
	_spawn_crowd(center, 14, &"idle")
	tribe.praying = false
	hero.place(Vector3.UP, (spot - Vector3.UP * R).normalized())
	await _frames(1)
	_frame_arc(spot, 30.0, 2.5, 0.9)
	village.post_scene = load("res://assets/models/village/carved_post.glb")
	village.parent = self
	caster.mana = SpellDefs.MANA_MAX
	var frames: Array[Image] = []
	_clock = 0.0
	caster.try_cast(&"totem_prayer", spot)
	var w := Heroine.CAST_RELEASE * float(SpellDefs.feel(&"totem_prayer").windup)
	var t_hit := w + clampf(0.3 + hero.staff_tip().distance_to(spot) / 42.0, 0.35, 1.5)
	for entry in [["raising a prayer totem", w * 0.75], ["the totem stands", t_hit + 0.35], ["", t_hit + 1.5]]:
		await _wait_until(float(entry[1]))
		_caption.text = "Prayer Totem  ·  %s" % entry[0] if entry[0] != "" else "Prayer Totem"
		await _frames(1)
		frames.append(await _grab())
	# The call to prayer: the crowd gathers (MagicTribe switches them to praying) and the motes surge.
	await _wait_until(_clock + 1.0)
	var t0 := _clock
	caster.trigger(&"call_prayer")
	var mid := (Vector3.UP * R + center) * 0.5
	cam.look_at_from_position(mid + Vector3(30.0, 26.0, 22.0), mid + Vector3.UP * 2.0, Vector3.UP)
	for entry in [["the bell rings out", t0 + 0.8], ["a ring of light", t0 + 2.2], ["a surge of worship", t0 + 7.0]]:
		await _wait_until(float(entry[1]))
		_caption.text = "Call to Prayer  ·  %s" % entry[0]
		await _frames(1)
		frames.append(await _grab())
	_save_sheet(frames, 3, "%s_totems.jpg" % _base)
	print("magic_test: totems %s, calls %d, cooldown %.0f s, reactions %s" % [village.totems.size(), tribe.calls.size(),
		caster.cooldown_left(&"call_prayer"), tribe.reaction_kinds()])


# --- The spell bar ---------------------------------------------------------------------------------

func _run_bar() -> void:
	var center := _surface(0.0, -16.0)
	_spawn_crowd(center, 16, &"pray")
	cam.look_at_from_position(Vector3.UP * R + Vector3(28.0, 30.0, 26.0), center + Vector3.UP * 2.0, Vector3.UP)
	caster.enabled = true
	caster.mana = 62.0
	caster.cooldowns[&"call_prayer"] = 150.0
	_clock = 0.0
	await _wait_until(6.0)
	var bar: SpellBar = caster._bar
	_caption.text = ""
	bar.show_tooltip(&"mana")
	await _frames(3)
	await _capture("%s_bar_mana.jpg" % _base)
	bar.show_tooltip(&"call_prayer")
	await _frames(3)
	await _capture("%s_bar_call.jpg" % _base)
	caster.select(&"totem_prayer")
	bar.show_tooltip(&"totem_prayer")
	await _frames(3)
	await _capture("%s_bar_totem.jpg" % _base)


# --- Logic checks ------------------------------------------------------------------------------------

func _check(ok: bool, what: String) -> void:
	print("magic_test: %s  %s" % ["ok  " if ok else "FAIL", what])
	if not ok:
		_fails += 1


func _logic() -> void:
	# Compile: every script this part owns, with the autoloads present.
	for p in ["res://src/fx/spell_fx.gd", "res://src/fx/worship_motes.gd", "res://src/fx/fx_effect.gd",
			"res://src/spells/caster.gd", "res://src/spells/spell_defs.gd", "res://src/audio/sfx.gd",
			"res://src/ui/spell_bar.gd", "res://src/ui/target_marker.gd", "res://src/heroine/heroine.gd",
			"res://src/heroine/heroine_streak.gd", "res://src/main.gd"]:
		var s: Script = load(p)
		_check(s != null and s.can_instantiate(), "compiles: " + p)
	_setup_world()
	for n in [caster, tribe, world]:
		n.set_process(false)
	var motes: WorshipMotes = caster._motes
	_check(motes != null, "worship motes exist once there is a tribe")
	motes.set_process(false)
	motes.chimes = false
	var gained := {}
	caster.mana_gained.connect(func(a: float, src: StringName) -> void: gained[src] = float(gained.get(src, 0.0)) + a)
	# Ten worshippers of strength 1 for 60 s, Liora far away (no presence bonus): 10 x 0.3 x 60 = 180 mana,
	# less what is still in flight.
	hero.place(Vector3(0.0, 0.0, 1.0), Vector3.UP)
	for i in 10:
		tribe.spots.append(_surface(float(i) * 2.0, 10.0))
	caster.mana = 0.0
	var dt := 0.05
	for i in int(60.0 / dt):
		_step(dt)
	var in_flight := 0.0
	for i in motes._amount.size():
		in_flight += motes._amount[i]
	var worship := float(gained.get(&"worship", 0.0))
	_check(absf(worship + in_flight - 180.0) < 6.0, "worship: %.1f delivered + %.1f in flight = %.1f (expected 180)" % [
		worship, in_flight, worship + in_flight])
	_check(motes.in_flight() > 10, "motes in flight: %d" % motes.in_flight())
	var rates := caster.mana_rates()
	_check(absf(float(rates.get(&"worship", 0.0)) - 3.0) < 0.9, "worship rate %.2f/s (3.0 expected)" % float(rates.get(&"worship", 0.0)))
	# The living world: 0.15 + 1.5 x 0.3 = 0.6 per second while the orb isn't full.
	caster.mana = 0.0
	tribe.spots.clear()
	gained.clear()
	for i in int(20.0 / dt):
		_step(dt)
		caster.mana = minf(caster.mana, 50.0)
	_check(absf(float(gained.get(&"life", 0.0)) - 12.0) < 1.5, "living world: %.1f in 20 s (12 expected)" % float(gained.get(&"life", 0.0)))
	# Liora's presence: a worshipper next to her counts 1.5x.
	hero.place(Vector3.UP, Vector3.FORWARD)
	tribe.spots.append(_surface(3.0, 0.0))
	motes._poll()
	_check(absf(motes.strength() - WorshipMotes.PRESENCE_BONUS) < 0.01, "presence bonus: strength %.2f" % motes.strength())
	tribe.spots.clear()
	motes._poll()
	# Totems: placed through the village (no Liora busy check: free=false, hero path is async, so cast without her).
	caster.hero = null
	caster.mana = 100.0
	var spot := _surface(5.0, -8.0)
	_check(caster.try_cast(&"totem_prayer", spot), "prayer totem cast")
	_check(village.totems.size() == 1 and village.totems[0][0] == &"prayer", "village.add_totem(&\"prayer\") called")
	_check(absf(caster.mana - 60.0) < 0.01, "totem cost 40 mana (left %.1f)" % caster.mana)
	village.accept = false
	_check(caster.try_cast(&"totem_build", spot), "build totem cast")
	_check(absf(caster.mana - 60.0) < 0.01, "refused spot gives the mana back (left %.1f)" % caster.mana)
	village.accept = true
	_check(not caster.try_cast(&"totem_prayer", Vector3(R, 0.0, 0.0)), "no totem on the sea")
	# Call to prayer: an action with a cooldown.
	_check(caster.trigger(&"call_prayer"), "call to prayer")
	_check(tribe.calls.size() == 1 and absf(float(tribe.calls[0][1]) - 60.0) < 0.01, "tribe.call_to_prayer(pos, 60)")
	_check(not caster.trigger(&"call_prayer"), "cooling down")
	_check(absf(caster.cooldown_left(&"call_prayer") - 240.0) < 0.5, "cooldown 240 s")
	caster.select(&"call_prayer")
	_check(caster.selected == &"", "selecting an action triggers it instead of aiming")
	# Reactions: a miracle at the impact, rain after the clouds gathered, flee at the eruption.
	tribe.reactions.clear()
	caster.try_cast(&"seed", spot, true)
	_check(tribe.reaction_kinds().has(&"miracle"), "seed: miracle reaction")
	caster.try_cast(&"rain", spot, true)
	for i in int((Caster.RAIN_GATHER + 0.5) / dt):
		_step(dt)
	_check(tribe.reaction_kinds().has(&"rain"), "rain: rain reaction after the clouds gather")
	_check(world.effects.any(func(e: Array) -> bool: return e[0] == SpellPhysics.RAIN.brush), "rain: water brush after the gather")  # M7 dynamics: RAIN soaks
	caster.try_cast(&"volcano", spot, true)
	for i in int((Caster.VOLCANO_WAKE + 0.5) / dt):
		_step(dt)
	_check(tribe.reaction_kinds().has(&"flee"), "volcano: flee reaction at the eruption")
	_check(world.effects.any(func(e: Array) -> bool: return e[0] == WorldSim.Brush.LAVA), "volcano: lava after the wake")
	# Watch: when Liora starts a cast.
	caster.hero = hero
	hero.place(Vector3.UP, Vector3.FORWARD)
	caster.mana = 100.0
	tribe.reactions.clear()
	caster.try_cast(&"seed", _surface(0.0, -10.0))
	_check(tribe.reaction_kinds().has(&"watch"), "watch reaction when Liora starts a cast")
	_check(caster.mana < 100.0, "mana spent on a cast through Liora")
	# Save and load.
	caster.mana = 42.0
	caster.cooldowns[&"call_prayer"] = 100.0
	var saved := caster.save_state()
	var json := JSON.stringify(saved)
	var back: Dictionary = JSON.parse_string(json)
	var c2 := Caster.new()
	c2.data = data
	c2.world = world
	c2.fx_parent = self
	add_child(c2)
	c2.load_state(back)
	_check(absf(c2.mana - 42.0) < 0.01, "load: mana")
	_check(absf(c2.cooldown_left(&"call_prayer") - 100.0) < 0.01, "load: cooldown")
	_check(c2._storms.size() == caster._storms.size() and c2._storms.size() > 0, "load: storms (%d)" % c2._storms.size())
	_check(c2._volcanoes.size() == caster._volcanoes.size(), "load: eruptions (%d)" % c2._volcanoes.size())
	var springs_before := caster._springs.size()
	caster.try_cast(&"spring", spot, true)
	var s3 := Caster.new()
	s3.data = data
	s3.world = world
	s3.fx_parent = self
	add_child(s3)
	s3.load_state(JSON.parse_string(JSON.stringify(caster.save_state())))
	_check(s3._springs.size() == springs_before + 1, "load: springs (%d)" % s3._springs.size())
	var reg: Variant = get_node("/root/SaveGame").get("_systems")
	_check(reg is Dictionary and (reg as Dictionary).has("caster"), "SaveGame.register(\"caster\")")
	# Prewarm and the bar API.
	var before := get_children().size()
	SpellFx.prewarm(self)
	_check(get_children().size() - before >= 16, "prewarm built %d effects" % (get_children().size() - before))
	var bar := SpellBar.new()
	add_child(bar)
	bar.set_mana(50.0, 100.0)
	bar.mana_inflow(1.0, &"worship")
	bar.set_mana_sources({worship = 3.0, life = 0.6})
	bar.set_cooldown(&"call_prayer", 0.4, 96.0)
	bar.show_tooltip(&"mana")
	bar.show_tooltip(&"call_prayer")
	bar.show_tooltip(&"totem_prayer")
	_check(bar._slots.has(&"totem_prayer") and bar._slots.has(&"call_prayer"), "bar: Totems group")
	_check(bar._slots.has(&"wetland") and bar._slots.has(&"rootbind"), "bar: Wetland and Rootbind")
	_logic_m7()
	await get_tree().process_frame
	print("magic_test: %s (%d failed)" % ["PASS" if _fails == 0 else "FAIL", _fails])
	get_tree().quit(_fails)


## Milestone 7: reach, walk-into-range orders and how they end, mana at the click and at the cast, locked
## spells, stand points around water, the spirit glide's routing, Rootbind's bridge and its fallback, and the
## world side of the new spells through SpellPhysics. Liora walks for real (her _process is stepped here).
func _logic_m7() -> void:
	var river := RiverData.new()
	caster.data = river
	caster.hero = hero
	caster.locked_spells = {}
	caster.enabled = true
	hero.place(Vector3.UP, Vector3.FORWARD)
	# Reach (along the surface from Liora).
	_check(caster.in_reach(&"seed", _surface(0.0, -20.0)), "m7: seed in reach at 20 m")
	_check(not caster.in_reach(&"seed", _surface(0.0, -30.0)), "m7: seed out of reach at 30 m (reach 25)")
	_check(caster.in_reach(&"uplift", _surface(0.0, -55.0)), "m7: uplift in reach at 55 m (reach 60)")
	_check(caster.in_reach(&"call_prayer", _surface(0.0, -300.0)), "m7: call to prayer has no reach")
	# An order: she hurries to a stand point inside reach, then casts; the mana goes at the cast.
	var casts: Array = []
	caster.cast.connect(func(id: StringName, _p: Vector3) -> void: casts.append(id))
	var target := _surface(0.0, -60.0)
	caster.mana = 50.0
	_check(caster.try_cast(&"rain", target), "m7: a far rain is accepted as an order")
	_check(caster.has_order() and caster.order_id() == &"rain", "m7: the order is pending")
	_check(absf(caster.mana - 50.0) < 0.01, "m7: no mana spent at the order (%.1f)" % caster.mana)
	_check(hero.is_moving(), "m7: Liora sets off")
	var stand: Vector3 = caster._order.stand
	var sd := stand.angle_to(target.normalized()) * R
	_check(sd > 30.0 and sd < 40.0, "m7: stand point %.1f m from the target (reach 40)" % sd)
	_check(not casts.has(&"rain"), "m7: no cast before she gets there")
	_run_hero(hero, 90.0, func() -> bool: return not caster.has_order())
	_check(casts.has(&"rain"), "m7: she casts once she is in reach")
	_check(absf(caster.mana - 38.0) < 0.01, "m7: mana spent at the cast (%.1f, rain costs 12)" % caster.mana)
	_check(caster._hero_dist(target) <= SpellDefs.reach_of(&"rain") + Caster.REACH_SLACK, "m7: cast from within reach (%.1f m)" % caster._hero_dist(target))
	_check((hero.get("_idle_spot") as Vector3).angle_to(hero.dir) < 0.01, "m7: she stays where she cast")
	_run_hero(hero, 3.0)
	# Cancelling.
	hero.place(Vector3.UP, Vector3.FORWARD)
	caster.mana = 50.0
	caster.select(&"rain")
	caster.try_cast(&"rain", target)
	caster.select(&"rain")
	_check(caster.has_order(), "m7: choosing the same spell keeps the order")
	caster.select(&"seed")
	_check(not caster.has_order(), "m7: choosing another spell cancels it")
	caster.select(&"rain")
	caster.try_cast(&"rain", target)
	_run_hero(hero, 1.0)
	caster.cancel_order()
	_run_hero(hero, 0.5)
	_check(not caster.has_order() and not hero.is_moving(), "m7: a right click or Esc cancels it and she stops")
	caster.try_cast(&"rain", target)
	caster._walk_click(_surface(5.0, -5.0), false)
	_check(not caster.has_order() and hero.is_moving(), "m7: a click elsewhere cancels it; she walks there")
	_check(casts.count(&"rain") == 1, "m7: no cast from cancelled orders")
	# Mana: refused at the click; short again by the cast.
	hero.place(Vector3.UP, Vector3.FORWARD)
	caster.mana = 5.0
	_check(not caster.try_cast(&"rain", target), "m7: unaffordable at the click: refused")
	caster.mana = 50.0
	var cancelled: Array = []
	caster.order_cancelled.connect(func(id: StringName) -> void: cancelled.append(id))
	caster.try_cast(&"rain", target)
	caster.mana = 3.0
	_run_hero(hero, 90.0, func() -> bool: return not caster.has_order())
	_check(casts.count(&"rain") == 1 and cancelled.has(&"rain"), "m7: short of mana when she gets there: denied")
	# Locked spells stay refused, in reach or not.
	caster.locked_spells = {&"wetland": true}
	caster.mana = 100.0
	_check(not caster.try_cast(&"wetland", _surface(0.0, -5.0)), "m7: a locked spell is refused")
	_check(not caster.try_cast(&"wetland", _surface(0.0, -80.0)) and not caster.has_order(), "m7: no order for a locked spell")
	caster.locked_spells = {}
	# Stand points stay out of the river (10-30 m south); they slide toward the target instead.
	hero.place(Vector3.UP, Vector3.FORWARD)
	var st := caster._plan_stand(&"rain", _surface(0.0, 55.0))
	_check(not st.is_empty() and not river.is_water(st.dir), "m7: stand point on land past the river")
	_check(st.dir.angle_to(_surface(0.0, 55.0).normalized()) * R <= 40.0, "m7: and still within reach")
	_check(caster._plan_stand(&"rain", _surface(0.0, -250.0)).is_empty(), "m7: no stand point across open sea")
	# Rootbind on water: a bridge from the shore near Liora; without one, a plain rootbind.
	world.bridges.clear()
	world.effects.clear()
	world.bridge_ok = true
	caster.try_cast(&"rootbind", _surface(0.0, 20.0), true)
	_check(world.bridges.size() == 1, "m7: rootbind on water grows a bridge")
	if world.bridges.size() == 1:
		var sm: float = (world.bridges[0][0] as Vector3).angle_to(Vector3.UP) * R
		_check(sm > 8.0 and sm < 10.5, "m7: the bridge starts at the shore near Liora (%.1f m out)" % sm)
	world.bridge_ok = false
	caster.try_cast(&"rootbind", _surface(0.0, 20.0), true)
	_check(world.effects.any(func(e: Array) -> bool: return e[0] == SpellPhysics.ROOTBIND.brush), "m7: no bridge (-1): a plain rootbind")
	world.effects.clear()
	caster.try_cast(&"rootbind", _surface(-5.0, -5.0), true)
	_check(world.bridges.size() == 1 and world.effects.any(func(e: Array) -> bool: return e[0] == SpellPhysics.ROOTBIND.brush),
			"m7: rootbind on land binds the soil")
	# Wetland and the gentle rain go through SpellPhysics.
	caster.try_cast(&"wetland", _surface(5.0, -5.0), true)
	_check(world.effects.any(func(e: Array) -> bool: return e[0] == SpellPhysics.WETLAND.brush and absf(e[2] - 16.0) < 0.01),
			"m7: wetland brush over its 16 m")
	caster._storms.clear()
	world.effects.clear()
	caster.try_cast(&"rain", _surface(0.0, -10.0), true)
	_check(caster._storms.size() == 1 and absf(float(caster._storms[0].strength) - Caster.RAIN_STORM) < 0.01, "m7: a light storm over the rain")
	for i in int((Caster.RAIN_GATHER + 0.5) / 0.05):
		world.tick(0.05)
	_check(world.effects.any(func(e: Array) -> bool: return e[0] == SpellPhysics.RAIN.brush and absf(e[2] - 20.0) < 0.01 \
			and absf(e[4] - 15.0) < 0.01), "m7: rain brush: 20 m for 15 s")
	# The spirit glide: a double click spends GLIDE_COST and glides; otherwise she walks.
	var gh := GlideHero.new()
	add_child(gh)
	gh.setup(null)
	gh.place(Vector3.UP, Vector3.FORWARD)
	caster.hero = gh
	caster.mana = 20.0
	caster._walk_click(_surface(30.0, -10.0), true)
	_check(gh.glides.size() == 1 and absf(caster.mana - 14.0) < 0.01, "m7: double click glides for %.0f mana (left %.1f)" % [caster.glide_cost(), caster.mana])
	gh.allow = false
	caster._walk_click(_surface(-30.0, -10.0), true)
	_check(gh.glides.size() == 1 and gh.is_moving(), "m7: can't glide yet: she walks instead")
	gh.allow = true
	caster.mana = 2.0
	caster._walk_click(_surface(-20.0, -5.0), true)
	_check(gh.glides.size() == 1 and absf(caster.mana - 2.0) < 0.01, "m7: no mana for a glide: she walks")
	caster.mana = 20.0
	caster._walk_click(_surface(10.0, -12.0), false)
	_check(gh.glides.size() == 1, "m7: a single click walks")
	caster.hero = hero
	gh.queue_free()
	caster.data = data


## Steps Liora (and the caster's order) for up to `seconds`, or until `until` says stop.
func _run_hero(h: Node3D, seconds: float, until := Callable()) -> void:
	var dt := 0.05
	var t := 0.0
	while t < seconds:
		h._process(dt)
		caster._update_order(dt)
		t += dt
		if until.is_valid() and bool(until.call()):
			break


## One manual step of the caster, its motes, the tribe and the fake world.
func _step(dt: float) -> void:
	tribe.clock += dt
	world.tick(dt)
	caster._process(dt)
	caster._motes._process(dt)


# --- Capture -----------------------------------------------------------------------------------------

func _wait_until(t: float) -> void:
	var step := float(Shot.arg("step", "0.1"))
	while _clock + step * 2.0 < t - 0.001:
		await get_tree().process_frame


func _frames(n: int) -> void:
	for i in n:
		await get_tree().process_frame


func _grab() -> Image:
	await RenderingServer.frame_post_draw
	return Shot._vp.get_texture().get_image()


func _capture(path: String) -> void:
	var img := await _grab()
	_save(img, path)


func _save(img: Image, path: String) -> void:
	var abs_path := ProjectSettings.globalize_path("res://").path_join("..").path_join(path).simplify_path()
	DirAccess.make_dir_recursive_absolute(abs_path.get_base_dir())
	img.save_jpg(abs_path, 0.9)
	print("magic_test: saved ", abs_path)


## A contact sheet: frames in a grid of `cols`, with a thin dark gutter.
func _save_sheet(frames: Array[Image], cols: int, path: String) -> void:
	if frames.is_empty():
		return
	var w := frames[0].get_width()
	var h := frames[0].get_height()
	var rows := int(ceil(frames.size() / float(cols)))
	var gap := 6
	var sheet := Image.create(cols * w + (cols + 1) * gap, rows * h + (rows + 1) * gap, false, Image.FORMAT_RGB8)
	sheet.fill(Color(0.05, 0.06, 0.08))
	for i in frames.size():
		var f := frames[i]
		f.convert(Image.FORMAT_RGB8)
		sheet.blit_rect(f, Rect2i(0, 0, w, h), Vector2i(gap + (i % cols) * (w + gap), gap + (i / cols) * (h + gap)))
	_save(sheet, path)


static func _floats(csv: String) -> Array[float]:
	var out: Array[float] = []
	for v in csv.split(",", false):
		out.append(float(v))
	return out


# --- The set -------------------------------------------------------------------------------------------

func _ground() -> void:
	var mesh := SphereMesh.new()
	mesh.radius = R
	mesh.height = R * 2.0
	mesh.radial_segments = 512
	mesh.rings = 256
	var mi := MeshInstance3D.new()
	mi.mesh = mesh
	var mat := ShaderMaterial.new()
	mat.shader = Shader.new()
	mat.shader.code = GALLERY.GROUND_SHADER
	var tex := "res://assets/textures/vegetation/"
	mat.set_shader_parameter("moss_tex", load(tex + "moss_surface.png"))
	mat.set_shader_parameter("ash_tex", load(tex + "ash_dust.png"))
	mat.set_shader_parameter("ash_from_x", 14.0)
	mi.material_override = mat
	add_child(mi)


## Trees and rocks around the set for scale.
func _props() -> void:
	var catalog := {}
	for a in JSON.parse_string(FileAccess.get_file_as_string(CATALOG)):
		catalog[a.id] = a
	var spots := [
		["bloom_oak", -26, -10], ["bloom_cypress", -18, -34], ["bloom_beech", 34, 18], ["bloom_thuja", -30, 16],
		["rock_boulder_round", 10, 6], ["bloom_bush_round", -9, 9], ["rock_medium_a", 6, -4],
		["ash_stilled_tall", 26, -40], ["bloom_cypress", -40, -30], ["rock_boulder_flat", 30, -20],
		["bloom_willow", -46, 0], ["bloom_olive", 20, 34],
	]
	var rng := RandomNumberGenerator.new()
	rng.seed = 3
	for s in spots:
		if not catalog.has(s[0]):
			continue
		var inst: Node3D = load(catalog[s[0]].scene).instantiate()
		add_child(inst)
		var pos := _surface(s[1], s[2])
		var up := pos.normalized()
		var fwd := up.cross(Vector3.RIGHT).normalized()
		inst.global_transform = Transform3D(Basis(up.cross(fwd), up, -fwd).rotated(up, rng.randf() * TAU), pos - up * 0.05)


func _lights(time_of_day: String) -> void:
	var t: Dictionary = TIMES.get(time_of_day, TIMES.day)
	var sun_dir := _dir(t.sun)
	var moon_dir := _dir(t.moon)
	RenderingServer.global_shader_parameter_set("sun_direction", sun_dir)
	RenderingServer.global_shader_parameter_set("moon_direction", moon_dir)
	SpellFx.wind = Vector3(1.2, 0.0, 0.4)
	RenderingServer.global_shader_parameter_set("wind", SpellFx.wind)
	var black := Image.create(4, 4, false, Image.FORMAT_RGBA8)
	var cube := Cubemap.new()
	cube.create_from_images([black, black, black, black, black, black])
	RenderingServer.global_shader_parameter_set("weather_map", cube)
	var dusk := time_of_day == "dusk"
	var sun_col := Color(1.0, 0.62, 0.36) if dusk else Color(1.0, 0.96, 0.9)
	RenderingServer.global_shader_parameter_set("sun_color", sun_col)
	var sun := DirectionalLight3D.new()
	sun.basis = Basis.looking_at(-sun_dir, Vector3.UP if absf(sun_dir.y) < 0.99 else Vector3.FORWARD)
	sun.light_color = sun_col
	sun.light_energy = 1.2 if dusk else 1.7
	sun.visible = sun_dir.y > -0.05
	sun.shadow_enabled = true
	sun.shadow_blur = 1.0
	sun.directional_shadow_max_distance = 160.0
	add_child(sun)
	var moon := DirectionalLight3D.new()
	moon.basis = Basis.looking_at(-moon_dir, Vector3.UP)
	moon.light_color = Color(0.6, 0.72, 1.0)
	moon.light_energy = 0.25
	moon.visible = sun_dir.y < 0.0 and moon_dir.y > 0.0
	add_child(moon)
	var env := Environment.new()
	var sky := Sky.new()
	var sm := ProceduralSkyMaterial.new()
	match time_of_day:
		"dusk":
			sm.sky_top_color = Color(0.07, 0.11, 0.28)
			sm.sky_horizon_color = Color(0.92, 0.5, 0.28)
			sm.sky_curve = 0.08
		"night":
			sm.sky_top_color = Color(0.004, 0.007, 0.018)
			sm.sky_horizon_color = Color(0.02, 0.03, 0.06)
		_:
			sm.sky_top_color = Color(0.22, 0.42, 0.75)
			sm.sky_horizon_color = Color(0.68, 0.78, 0.9)
	sm.ground_horizon_color = sm.sky_horizon_color
	sm.ground_bottom_color = sm.sky_horizon_color.lerp(sm.sky_top_color, 0.3)
	sky.sky_material = sm
	env.background_mode = Environment.BG_SKY
	env.sky = sky
	env.ambient_light_source = Environment.AMBIENT_SOURCE_COLOR
	env.ambient_light_color = Color.BLACK
	env.reflected_light_source = Environment.REFLECTION_SOURCE_DISABLED
	env.tonemap_mode = Environment.TONE_MAPPER_AGX
	env.glow_enabled = true
	env.glow_intensity = 0.65
	env.glow_bloom = 0.06
	env.glow_hdr_threshold = 0.9
	env.fog_enabled = true
	env.fog_mode = Environment.FOG_MODE_EXPONENTIAL
	env.fog_density = 0.0018 if dusk else 0.0016
	env.fog_aerial_perspective = 0.6
	env.fog_sky_affect = 0.0
	env.fog_light_color = sm.sky_horizon_color
	var we := WorldEnvironment.new()
	we.environment = env
	add_child(we)


func _dir(elev_azi: Vector2) -> Vector3:
	var e := deg_to_rad(elev_azi.x)
	var a := deg_to_rad(elev_azi.y)
	return Vector3(cos(e) * sin(a), sin(e), cos(e) * cos(a)).normalized()


# --- Stand-ins ---------------------------------------------------------------------------------------

## Land half a metre above the sea over the set (the sphere), deep sea far from it; ready at once.
class MagicData extends PlanetData:
	func is_ready() -> bool:
		return true

	func height_at(d: Vector3) -> float:
		return 0.5 if d.normalized().y > 0.9 else -30.0


## Records brushes and runs `after` timers on its own clock (no GPU simulation).
class MagicWorld extends WorldSim:
	var effects: Array = []  # [type, dir, radius, amount, duration]
	var bridges: Array = []  # [from_dir, to_dir, width, duration]
	var bridge_ok := true

	func add_bridge(from_dir: Vector3, to_dir: Vector3, width_m: float, duration_s: float) -> int:
		if not bridge_ok:
			return -1
		bridges.append([from_dir, to_dir, width_m, duration_s])
		return bridges.size()

	func add_effect(type: Brush, dir: Vector3, radius_m: float, amount: float, duration: float) -> int:
		effects.append([type, dir, radius_m, amount, duration])
		return super(type, dir, radius_m, amount, duration)

	func _process(delta: float) -> void:
		tick(delta)

	func tick(delta: float) -> void:
		sim_clock += delta
		var due := _timers.filter(func(t: Dictionary) -> bool: return t.at <= sim_clock)
		_timers = _timers.filter(func(t: Dictionary) -> bool: return t.at > sim_clock)
		for t in due:
			(t.fn as Callable).call()
		for e in _effects:
			if not e.forever:
				e.time_left -= delta
		_effects = _effects.filter(func(e: Dictionary) -> bool: return e.forever or e.time_left > 0.0)


## M7: land with a river from 10 to 30 m south of the set's centre (deep sea beyond the set, as MagicData).
class RiverData extends MagicData:
	func height_at(d: Vector3) -> float:
		var n := d.normalized()
		if n.y <= 0.9:
			return -30.0
		var south := n.z * 400.0
		return -2.0 if south > 10.0 and south < 30.0 else 0.5

	func is_water(d: Vector3) -> bool:
		return height_at(d) < 0.0


## M7: a Liora who can glide (the liora part fills the real one): it records glides and lands at once.
class GlideHero extends Heroine:
	var allow := true
	var glides: Array = []

	func can_glide() -> bool:
		return allow

	func glide_to(to_dir: Vector3) -> bool:
		if not allow:
			return false
		glides.append(to_dir)
		place(to_dir, facing)
		return true


## A crowd that prays (strength 1, 2 during a call to prayer) and remembers how it was asked to react.
class MagicTribe extends Node:
	var spots: Array[Vector3] = []
	var praying := true
	var reactions: Array = []
	var calls: Array = []
	var clock := 0.0
	var _called_until := -1.0

	func _process(delta: float) -> void:
		clock += delta

	func worshippers() -> Array:
		if not praying and clock >= _called_until:
			return []
		var s := 2.0 if clock < _called_until else 1.0
		return spots.map(func(p: Vector3) -> Dictionary: return {pos = p, strength = s})

	func react(kind: StringName, pos: Vector3, radius := 30.0) -> void:
		reactions.append([kind, pos, radius])

	func call_to_prayer(pos: Vector3, duration := 60.0) -> void:
		calls.append([pos, duration])
		_called_until = clock + duration

	func reaction_kinds() -> Array:
		var out := []
		for r in reactions:
			if not out.has(r[0]):
				out.append(r[0])
		return out


## Accepts totems (or refuses them with `accept = false`); in pictures a carved post stands in for one.
class MagicVillage extends Node:
	var center := Vector3.UP * 400.0
	var totems: Array = []
	var accept := true
	var post_scene: PackedScene
	var parent: Node3D

	func add_totem(kind: StringName, dir: Vector3) -> int:
		if not accept:
			return -1
		totems.append([kind, dir])
		if post_scene and parent:
			var post: Node3D = post_scene.instantiate()
			parent.add_child(post)
			var up := dir.normalized()
			var fwd := up.cross(Vector3.RIGHT).normalized()
			post.global_transform = Transform3D(Basis(up.cross(fwd), up, -fwd), up * 400.0)
		return totems.size() - 1
