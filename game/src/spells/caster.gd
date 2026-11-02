class_name Caster
extends Node
## Casting spells from the god camera: pick a spell (spell bar or keys 1-5), aim with the cursor (a
## ring follows the ground), click to cast. Dragging still turns the world. Right click or Esc
## cancels.
##
## Each spell becomes simulation effects (WorldSim brushes) plus visuals and sound. Effects, sounds,
## the spell bar and the target marker come from their own parts (SpellFx, Sfx, SpellBar,
## TargetMarker) and are picked up when present.
##
## Milestone 6 (the plan of milestone 6, "Worship and mana", "Feel: spells"):
## - Mana: worship is the main source. Motes of light rise from Tribe.worshippers() and fly to Liora's
##   staff (WorshipMotes); each brings its share as add_mana(amount, &"worship"). The living world is a
##   trickle (&"life"). Without a tribe the living world alone feeds mana, at the old rate.
## - Totems (keys 6-7) are aimed and cast like spells, then Village.add_totem(kind, dir); a refused spot
##   gives the mana back. Call to Prayer (key 8) is an action: Tribe.call_to_prayer(pos, duration) at once,
##   then a cooldown.
## - Feel: Liora's anticipation (SpellDefs.FEEL windup), a wind-up, a whoosh and an impact sound per
##   element, an impact flash with a camera shake scaled to the spell, and each spell's signature (clouds
##   gather before the rain, the spring bursts, seeds burst into green, uplift cracks the ground, the
##   volcano rumbles and glows before it erupts).
## - The crowd reacts: Tribe.react(&"watch") when she starts a cast, &"miracle" at the impact, &"flee"
##   around lava and &"rain" under a storm.
## - Save: save_state()/load_state() for mana, cooldowns, storms, springs and eruptions (SaveGame "caster").

signal cast(id: StringName, pos: Vector3)
## Milestone 6: mana arrived (source: &"worship" | &"life" | &"wellspring"); the HUD and motes listen.
signal mana_gained(amount: float, source: StringName)
## Milestone 6: a totem stands (kind &"prayer" | &"build", its direction, the village's POI index).
signal totem_placed(kind: StringName, dir: Vector3, index: int)
## Milestone 6: Liora called the village to prayer.
signal prayer_called(pos: Vector3, duration: float)

const CLICK_SLOP := 6.0
const MAX_SPRINGS := 3
## The living world's trickle of mana per second: LIFE_BASE + LIFE_RATE * life fraction. Without a tribe
## (tests, --no-settlement) it's the only source, at the old M2 rate.
const LIFE_BASE := 0.15
const LIFE_RATE := 1.5
const LIFE_BASE_ALONE := 2.0
const LIFE_RATE_ALONE := 40.0
## Mana per second for each unit of worship strength (a praying villager is about 1).
const WORSHIP_RATE := 0.3
## Seconds between two batches of the living world's mana (and the source rates the bar shows).
const TRICKLE_EVERY := 1.0
## Crowd reactions (Tribe.react): radii in metres, and how often people under a storm are told.
const WATCH_RADIUS := 25.0
const MIRACLE_RADIUS := 35.0
const RAIN_REACT_EVERY := 3.0
## Seconds the clouds gather before the rain falls.
const RAIN_GATHER := 2.6
## Seconds the ground smoulders before the volcano erupts.
const VOLCANO_WAKE := 4.0

var data: PlanetData
var world: WorldSim
var camera: PlanetCamera
var atmosphere: AtmosphereEffect
var fx_parent: Node3D
## The heroine (optional): casts are animated through her.
var hero: Node3D:
	set(v):
		hero = v
		if _motes:
			_motes.hero = v
## Milestone 6: the tribe (worship motes, crowd reactions, call to prayer) and the village (totems).
## Optional; Main sets them when the settlement exists.
var tribe: Node:
	set(v):
		tribe = v
		if is_inside_tree():
			_setup_motes()
var village: Node
## When the player last sent the heroine somewhere (msec): she wanders on her own only after a while.
var last_order_msec := -1000000
var enabled := false:
	set(v):
		enabled = v
		if v and _bar == null and _bar_script:
			_make_bar()
		if _bar:
			_bar.visible = v
		if not v and is_inside_tree():
			select(&"")

var mana := SpellDefs.MANA_MAX
var selected: StringName = &""
## Seconds left before an action can be used again (id -> seconds).
var cooldowns := {}

var _bar: Control
var _marker: Node3D
var _motes: WorshipMotes
var _press_pos := Vector2.ZERO
var _press_button := 0
var _target := Vector3.ZERO
var _target_ok := false
var _storms: Array[Dictionary] = []   # {dir, radius, intensity, hold, fade, flash, next_flash}
var _springs: Array[Dictionary] = []  # {effect, node, dir}
var _volcanoes: Array[Dictionary] = []  # {up, until (msec), erupt_left (s)}
var _fx_script: Script
var _sfx_script: Script
var _bar_script: Script
var _fx_methods := {}
var _trickle := 0.0
var _trickle_left := TRICKLE_EVERY
var _gained := {}  # source -> mana gained since the last rate update
var _rates := {}  # source -> mana per second (smoothed), for the bar's breakdown
var _rain_react_left := RAIN_REACT_EVERY


func _ready() -> void:
	_fx_script = _script("res://src/fx/spell_fx.gd")
	if _fx_script:
		for m in _fx_script.get_script_method_list():
			_fx_methods[m.name] = true
	_sfx_script = _script("res://src/audio/sfx.gd")
	_bar_script = _script("res://src/ui/spell_bar.gd")
	if enabled and _bar_script:
		_make_bar()
	data.refreshed.connect(_on_world_refreshed)
	var marker_script := _script("res://src/ui/target_marker.gd")
	if marker_script:
		_marker = marker_script.new()
		_marker.visible = false
		add_child(_marker)
	for s in SpellDefs.SOURCES:
		_rates[s] = 0.0
		_gained[s] = 0.0
	_setup_motes()
	var saves := get_node_or_null("/root/SaveGame")
	if saves and saves.has_method("register"):
		saves.call("register", "caster", self)


## The spell bar appears (and fades itself in) the first time casting is enabled.
func _make_bar() -> void:
	var layer := CanvasLayer.new()
	layer.layer = 8
	Shot.ui_parent().add_child.call_deferred(layer)
	_bar = _bar_script.new()
	layer.add_child(_bar)
	_bar.spell_selected.connect(select)
	_bar.spell_cleared.connect(select.bind(&""))
	if _bar.has_signal("action_pressed"):
		_bar.connect("action_pressed", trigger)


## The worship motes, once there is a tribe to worship.
func _setup_motes() -> void:
	if tribe == null or _motes != null or fx_parent == null:
		return
	_motes = WorshipMotes.new()
	_motes.name = "WorshipMotes"
	_motes.tribe = tribe
	_motes.hero = hero
	_motes.mana_rate = WORSHIP_RATE
	if village and village.get("center") is Vector3:
		var c: Vector3 = village.get("center")
		_motes.fallback_target = c.normalized() * (data.radius + maxf(data.height_at(c.normalized()), 0.0) + 30.0)
	_motes.absorbed.connect(func(amount: float) -> void: add_mana(amount, &"worship"))
	fx_parent.add_child(_motes)


static func _script(path: String) -> Script:
	return load(path) if ResourceLoader.exists(path) else null


## Spells the player can't use yet (id -> true), set by the mission.
var locked_spells := {}


func select(id: StringName) -> void:
	if id != &"" and not SpellDefs.has(id):
		return
	if SpellDefs.is_action(id):
		trigger(id)
		return
	if id != &"" and locked_spells.has(id):
		if _bar:
			_bar.flash_denied(id)
		_sfx(&"spell_denied")
		return
	selected = id
	if _bar:
		_bar.set_selected(id)
	if _marker:
		_marker.set_spell(id)
	if id != &"":
		_sfx(&"spell_select")


func _unhandled_input(event: InputEvent) -> void:
	if not enabled:
		return
	if event is InputEventKey and event.pressed and not event.echo:
		var k := (event as InputEventKey).physical_keycode
		if k == KEY_ESCAPE and selected != &"":
			select(&"")
			get_viewport().set_input_as_handled()
		elif _bar == null:
			# No spell bar (yet): number keys pick spells, totems and actions directly.
			for id in SpellDefs.ORDER + SpellDefs.TOTEM_ORDER:
				if SpellDefs.def_of(id).hotkey == k:
					select(&"" if selected == id else id)
	elif event is InputEventMouseButton:
		var mb := event as InputEventMouseButton
		if mb.button_index in [MOUSE_BUTTON_LEFT, MOUSE_BUTTON_RIGHT]:
			if mb.pressed:
				_press_pos = mb.position
				_press_button = mb.button_index
			elif mb.button_index == _press_button and mb.position.distance_to(_press_pos) < CLICK_SLOP:
				if mb.button_index == MOUSE_BUTTON_LEFT and selected != &"":
					try_cast(selected, _target)
				elif mb.button_index == MOUSE_BUTTON_LEFT and hero and is_instance_valid(hero):
					# No spell chosen: the heroine walks there (onto land only).
					var hit := _ground_under_mouse()
					if not hit.is_empty() and data.height_at(hit.pos.normalized()) > 0.4:
						hero.call("walk_to", hit.pos.normalized())
						GameUI.walk_marker(hit.pos)
						last_order_msec = Time.get_ticks_msec()
						_fx("cast", [fx_parent, hit.pos, hit.pos.normalized(), Color(1.0, 0.86, 0.55), 2.5])
				elif mb.button_index == MOUSE_BUTTON_RIGHT and selected != &"":
					select(&"")


func _process(delta: float) -> void:
	_update_mana(delta)
	for id in cooldowns.keys():
		cooldowns[id] = maxf(float(cooldowns[id]) - delta, 0.0)
		if cooldowns[id] <= 0.0:
			cooldowns.erase(id)
	if _bar:
		_bar.set_mana(mana, SpellDefs.MANA_MAX)
		for id in SpellDefs.ORDER + SpellDefs.TOTEM_ORDER:
			_bar.set_affordable(id, mana >= float(SpellDefs.def_of(id).cost) and cooldown_left(id) <= 0.0 \
					and not locked_spells.has(id))
		if _bar.has_method("set_cooldown"):
			for id in SpellDefs.TOTEM_ORDER:
				var cd := float(SpellDefs.def_of(id).get("cooldown_s", 0.0))
				if cd > 0.0:
					_bar.call("set_cooldown", id, cooldown_left(id) / cd, cooldown_left(id))
	if enabled and selected != &"" and camera:
		var hit := _ground_under_mouse()
		_target_ok = not hit.is_empty() and _valid_target(selected, hit.pos)
		if not hit.is_empty():
			_target = hit.pos
			if _marker:
				_marker.place(hit.pos, hit.pos.normalized())
				_marker.set_valid(_target_ok)
		if _marker:
			# No ring while pointing at space or at the spell bar.
			var over_bar := false
			var hov := get_viewport().gui_get_hovered_control()
			if _bar and hov and (hov == _bar or _bar.is_ancestor_of(hov)):
				over_bar = true
			_marker.visible = not hit.is_empty() and not over_bar
	_update_storms(delta)


# --- Mana ------------------------------------------------------------------------------------------

## Mana from a source (worship motes reaching Liora, the living world, wellsprings).
func add_mana(amount: float, source: StringName) -> void:
	if amount <= 0.0:
		return
	mana = minf(mana + amount, SpellDefs.MANA_MAX)
	_gained[source] = float(_gained.get(source, 0.0)) + amount
	if _bar and _bar.has_method("mana_inflow"):
		_bar.call("mana_inflow", amount, source)
	mana_gained.emit(amount, source)


## Mana per second from each source lately (smoothed): {worship, life, wellspring}.
func mana_rates() -> Dictionary:
	return _rates.duplicate()


## The living world's trickle (in one batch a second), and the smoothed rates for the bar.
func _update_mana(delta: float) -> void:
	var alone := tribe == null
	var per_s := (LIFE_BASE_ALONE + LIFE_RATE_ALONE * data.life_fraction) if alone \
			else (LIFE_BASE + LIFE_RATE * data.life_fraction)
	_trickle += per_s * delta
	_trickle_left -= delta
	if _trickle_left > 0.0:
		return
	_trickle_left += TRICKLE_EVERY
	var amount := _trickle
	_trickle = 0.0
	if mana < SpellDefs.MANA_MAX:
		add_mana(amount, &"life")
	else:
		_gained[&"life"] = float(_gained.get(&"life", 0.0)) + amount
	for s in _gained:
		_rates[s] = lerpf(float(_rates.get(s, 0.0)), float(_gained[s]) / TRICKLE_EVERY, 0.35)
		_gained[s] = 0.0
	if _bar and _bar.has_method("set_mana_sources"):
		_bar.call("set_mana_sources", _rates)


# --- Casting ---------------------------------------------------------------------------------------

## Casts a spell or places a totem at a world position (also used by demos and tests). Actions go to
## trigger(). Returns false if refused. `free` skips the mana, the target check and Liora.
func try_cast(id: StringName, pos: Vector3, free := false) -> bool:
	var def := SpellDefs.def_of(id)
	if def.is_empty():
		return false
	if not free and locked_spells.has(id):
		return false
	if SpellDefs.is_action(id):
		return trigger(id, free)
	if not free and (mana < float(def.cost) or not _valid_target(id, pos)):
		if _bar:
			_bar.flash_denied(id)
		_sfx(&"spell_denied")
		return false
	if not free:
		mana -= float(def.cost)
	# With the heroine on the land, she gathers the spell (the anticipation), the light leaves her staff
	# and the spell lands when it arrives.
	if not free and hero and is_instance_valid(hero) and not bool(hero.get("busy")):
		var feel := SpellDefs.feel(id)
		var el := SpellDefs.element_of(id)
		hero.call("play_cast", pos, SpellDefs.color_of(id),
				{windup = feel.windup, power = feel.power, element = el if SpellDefs.SPELLS.has(id) else SpellDefs.Element.BLOOM})
		_sfx(_element_sfx("spell_windup", id))
		_react(&"watch", hero.global_position, WATCH_RADIUS)
		if hero.has_signal("cast_released"):
			hero.connect("cast_released", func(_t: Vector3) -> void: _sfx(_element_sfx("spell_whoosh", id)), CONNECT_ONE_SHOT)
		hero.connect("cast_arrived", func(_t: Vector3) -> void: _apply(id, pos), CONNECT_ONE_SHOT)
		cast.emit(id, pos)
		return true
	_apply(id, pos)
	cast.emit(id, pos)
	return true


## Milestone 6: an action from the bar (Call to Prayer): it happens at once, then cools down. Returns false
## while cooling down (or without the mana).
func trigger(id: StringName, free := false) -> bool:
	var def := SpellDefs.def_of(id)
	if def.is_empty() or not SpellDefs.is_action(id):
		return false
	if not free and (cooldown_left(id) > 0.0 or mana < float(def.cost)):
		if _bar:
			_bar.flash_denied(id)
		_sfx(&"spell_denied")
		return false
	if not free:
		mana -= float(def.cost)
	match id:
		&"call_prayer":
			_call_to_prayer(def)
	var cd := float(def.get("cooldown_s", 0.0))
	if cd > 0.0:
		cooldowns[id] = cd
	cast.emit(id, _prayer_pos())
	return true


func cooldown_left(id: StringName) -> float:
	return float(cooldowns.get(id, 0.0))


## Where the call to prayer goes out from: Liora, or the heart of the village without her.
func _prayer_pos() -> Vector3:
	if hero and is_instance_valid(hero):
		return hero.global_position
	if village and village.get("center") is Vector3:
		var c: Vector3 = (village.get("center") as Vector3).normalized()
		return c * (data.radius + maxf(data.height_at(c), 0.0))
	return Vector3.UP * data.radius


func _call_to_prayer(def: Dictionary) -> void:
	var pos := _prayer_pos()
	var up := pos.normalized()
	var dur := float(def.get("duration_s", 60.0))
	if tribe and tribe.has_method("call_to_prayer"):
		tribe.call("call_to_prayer", pos, dur)
	# Liora raises her staff and holds it while the bell rings out over the village.
	if hero and is_instance_valid(hero) and not bool(hero.get("busy")) and hero.has_method("set_channeling"):
		hero.call("set_channeling", true)
		_later(4.5, func() -> void:
			if is_instance_valid(hero):
				hero.call("set_channeling", false))
	_fx("call_ring", [fx_parent, pos, up, SpellDefs.color_of(&"call_prayer"), 60.0])
	_sfx(&"call_prayer")
	_shake(0.04)
	if is_instance_valid(GameUI) and GameUI.has_method("notify"):
		GameUI.notify("Liora calls the village to prayer")
	prayer_called.emit(pos, dur)


## The spell's effects at a point: simulation brushes, storm, visuals and sounds.
func _apply(id: StringName, pos: Vector3) -> void:
	if SpellDefs.is_totem(id):
		_place_totem(id, pos)
		return
	var def: Dictionary = SpellDefs.SPELLS[id]
	var up := pos.normalized()
	var r: float = def.radius_m
	var color := SpellDefs.color_of(id)
	var feel := SpellDefs.feel(id)
	# The impact: a flash, a shockwave, dust and a lingering glow, layered sound and a shake.
	if _fx_methods.has("impact"):
		_fx("impact", [fx_parent, pos, up, color, minf(r, 24.0), feel.power])
	else:
		_fx("cast", [fx_parent, pos, up, color, minf(r, 24.0)])
	var impact := _element_sfx("spell_impact", id)
	if _has_sfx(impact):
		_sfx(impact, pos)
	else:
		_sfx(StringName("cast_" + String(SpellDefs.ELEMENT_NAMES[SpellDefs.element_of(id)]).to_lower()), pos)
	_shake(float(feel.shake))
	_react(&"miracle", pos, MIRACLE_RADIUS)
	match id:
		&"rain":
			# The clouds gather first (the storm thickens overhead, scud rolls in, a gust), then it pours.
			var dur: float = def.duration_s
			_add_storm(up, r * 1.6, dur + RAIN_GATHER)
			_fx("gather", [fx_parent, pos, up, r, RAIN_GATHER])
			_sfx(&"rain_gather", pos)
			_after(RAIN_GATHER, func() -> void:
				world.add_effect(SpellPhysics.RAIN.brush, up, r, SpellPhysics.RAIN.amount, dur)
				_fx("rain", [fx_parent, pos, up, r, dur])
				_react(&"rain", pos, r * 1.6))
			_later(RAIN_GATHER + 1.5, func() -> void: _sfx(&"thunder", pos + up * 60.0))
		&"spring":
			_fx("spring_burst", [fx_parent, pos, up])
			_sfx(&"spring_burst" if _has_sfx(&"spring_burst") else &"spring_open", pos)
			_add_spring(up, pos)
		&"seed":
			world.add_effect(SpellPhysics.SEED.brush, up, r, SpellPhysics.SEED.amount, SpellPhysics.SEED.duration)
			_fx("sprout", [fx_parent, pos, up, r * 0.5])
			_fx("seed_burst", [fx_parent, pos, up, r])
			_sfx(&"seed_burst" if _has_sfx(&"seed_burst") else &"sprout", pos)
		&"uplift":
			var dur: float = def.duration_s
			world.add_effect(SpellPhysics.UPLIFT.brush, up, r, SpellPhysics.UPLIFT.amount, dur)
			var u: Node = _fx("uplift", [fx_parent, pos, up, r, dur])
			if u and u.has_signal("shake"):
				u.connect("shake", _on_shake)
			_fx("cracks", [fx_parent, pos, up, r * 0.6, dur, Color(1.0, 0.78, 0.45), 1.2])
			_sfx(&"uplift_crack", pos)
			_sfx(&"uplift_rumble", pos)
		&"volcano":
			# The ground wakes first: a deep rumble, molten cracks, a glow and a growing shake.
			var dur: float = def.duration_s
			world.add_effect(SpellPhysics.VOLCANO_CONE.brush, up, r, SpellPhysics.VOLCANO_CONE.amount, SpellPhysics.VOLCANO_CONE.duration)
			_fx("uplift", [fx_parent, pos, up, r, 5.0])
			var w: Node = _fx("smolder", [fx_parent, pos, up, r * 0.5, VOLCANO_WAKE])
			if w and w.has_signal("shake"):
				w.connect("shake", _on_shake)
			_sfx(&"volcano_rumble" if _has_sfx(&"volcano_rumble") else &"uplift_rumble", pos)
			_after(VOLCANO_WAKE, func() -> void: _erupt(up, dur))


func _erupt(up: Vector3, dur: float) -> void:
	var vent := up * (data.radius + maxf(data.height_at(up), 0.0) + 1.0)
	world.add_effect(SpellPhysics.VOLCANO_LAVA.brush, up, SpellPhysics.VOLCANO_LAVA.radius_m, SpellPhysics.VOLCANO_LAVA.amount, dur)
	_volcanoes.append({up = up, until = Time.get_ticks_msec() + int((dur + 90.0) * 1000.0), erupt_left = dur})
	var v: Node = _fx("volcano", [fx_parent, vent, up, dur])
	if v and v.has_signal("shake"):
		v.connect("shake", _on_shake)
	_sfx(&"volcano_erupt", vent)
	_shake(0.6)
	_react(&"flee", vent, 70.0)


func _add_spring(up: Vector3, pos: Vector3, effect := -1) -> void:
	var r := maxf(float(SpellDefs.SPELLS[&"spring"].radius_m), 5.0)
	var eff := effect if effect >= 0 else world.add_effect(WorldSim.Brush.WATER, up, r, 0.22, -1.0)
	var node: Node = _fx("spring", [fx_parent, pos, up])
	_springs.append({effect = eff, node = node, dir = up})
	if _springs.size() > MAX_SPRINGS:
		var old: Dictionary = _springs.pop_front()
		world.stop_effect(old.effect)
		if old.node is Node and is_instance_valid(old.node):
			if (old.node as Node).has_method("stop"):
				old.node.call("stop")
			else:
				(old.node as Node).queue_free()


## A totem lands where the light did: the village raises it, or refuses the spot (the mana comes back).
func _place_totem(id: StringName, pos: Vector3) -> void:
	var def := SpellDefs.def_of(id)
	var up := pos.normalized()
	var idx := -1
	if village and village.has_method("add_totem"):
		idx = int(village.call("add_totem", def.kind, up))
	if idx < 0:
		mana = minf(mana + float(def.cost), SpellDefs.MANA_MAX)
		_sfx(&"spell_denied")
		if _bar:
			_bar.flash_denied(id)
		if is_instance_valid(GameUI) and GameUI.has_method("notify"):
			GameUI.notify("The totem can't stand here")
		return
	var color := SpellDefs.color_of(id)
	_fx("totem_rise", [fx_parent, pos, up, color])
	_sfx(&"totem_place" if _has_sfx(&"totem_place") else &"cast_bloom", pos)
	_shake(float(SpellDefs.feel(id).shake))
	_react(&"miracle", pos, 20.0)
	totem_placed.emit(def.kind, up, idx)


## Where lava meets the sea or running water: billowing steam and a hiss (from the fresh readback).
## People near the flowing lava run from it.
func _on_world_refreshed(_regions: Array) -> void:
	var now := Time.get_ticks_msec()
	_volcanoes = _volcanoes.filter(func(v: Dictionary) -> bool: return v.until > now)
	for v in _volcanoes:
		var up: Vector3 = v.up
		v.erupt_left = maxf(float(v.get("erupt_left", 0.0)) - 2.0, 0.0)
		var t := up.cross(Vector3.UP if absf(up.y) < 0.95 else Vector3.RIGHT).normalized()
		var b := up.cross(t)
		var puffs := 0
		var reach := 0.0
		for i in 48:
			var a := i * 2.399963
			var r := (8.0 + 90.0 * fmod(i * 0.618, 1.0)) / data.radius
			var d := (up + (t * cos(a) + b * sin(a)) * r).normalized()
			var s2 := data.surface2_at(d)
			if s2.a < 0.15:
				continue
			reach = maxf(reach, r * data.radius)
			if puffs < 2 and (data.height_at(d) < 0.6 or s2.g > 0.3):
				var pos := d * (data.radius + maxf(data.height_at(d), 0.0))
				_fx("steam", [fx_parent, pos, d, 1.0])
				_sfx(&"lava_hiss", pos)
				puffs += 1
		if reach > 0.0:
			_react(&"flee", up * (data.radius + maxf(data.height_at(up), 0.0)), reach + 20.0)


## How strongly it is raining at a direction (0..1), from the storms overhead.
func rain_at(dir: Vector3) -> float:
	var r := 0.0
	for s in _storms:
		var ang := dir.angle_to(s.dir)
		r = maxf(r, s.intensity * (1.0 - smoothstep(s.radius * 0.5, s.radius * 1.4, ang)) * (1.0 if s.hold > 0.0 else 0.5))
	return r


func _valid_target(id: StringName, pos: Vector3) -> bool:
	var h := data.height_at(pos.normalized())
	if SpellDefs.is_totem(id):
		return h > 0.4
	match id:
		&"spring", &"seed":
			return h > 0.4
		&"uplift", &"volcano":
			return h > -18.0
		_:
			return true


## The ground (or sea surface) under the mouse: {pos} or {} when pointing at space.
func _ground_under_mouse() -> Dictionary:
	var cam := camera
	var mp := cam.get_viewport().get_mouse_position()
	if Shot.active():
		# No mouse in screenshots: aim at a point a little below the centre of the view.
		mp = cam.get_viewport().get_visible_rect().size * Vector2(0.5, 0.56)
	var o := cam.project_ray_origin(mp)
	var d := cam.project_ray_normal(mp)
	var r0 := data.radius
	var t := 0.0
	var prev_t := 0.0
	for i in 400:
		var p := o + d * t
		var rr := p.length()
		var ground := r0 + maxf(data.height_at(p / rr), 0.0)
		if rr <= ground:
			# Refine between the last point above and this one.
			var a := prev_t
			var b := t
			for k in 10:
				var m := (a + b) * 0.5
				var pm := o + d * m
				if pm.length() <= r0 + maxf(data.height_at(pm.normalized()), 0.0):
					b = m
				else:
					a = m
			var hit := o + d * b
			return {pos = hit.normalized() * (r0 + maxf(data.height_at(hit.normalized()), 0.0))}
		if rr > r0 + 400.0 and d.dot(-p / rr) < 0.0:
			return {}
		prev_t = t
		t += maxf((rr - (r0 + 60.0)) * 0.6, 0.8)
	return {}


# --- Storms ----------------------------------------------------------------------------------------

func _add_storm(up: Vector3, radius_m: float, duration: float) -> void:
	_storms.append({dir = up, radius = radius_m / data.radius, intensity = 0.0, hold = duration, fade = 0.0,
		flash = 0.0, next_flash = randf_range(2.0, 5.0)})
	if _storms.size() > 4:
		_storms.pop_front()


func _update_storms(delta: float) -> void:
	# People under a storm look up (or dance in the first rain after a drought: the tribe decides).
	_rain_react_left -= delta
	if _rain_react_left <= 0.0:
		_rain_react_left = RAIN_REACT_EVERY
		for s in _storms:
			if s.hold > 0.0 and s.intensity > 0.4:
				var d: Vector3 = s.dir
				_react(&"rain", d * (data.radius + maxf(data.height_at(d), 0.0)), s.radius * data.radius)
	if atmosphere == null:
		return
	var out: Array = []
	for s in _storms:
		if s.hold > 0.0:
			s.hold -= delta
			s.intensity = minf(s.intensity + delta / 3.0, 1.0)
		else:
			s.intensity -= delta / 6.0
		# Lightning: a bright double flicker now and then, thunder a moment later.
		s.next_flash -= delta
		if s.next_flash <= 0.0 and s.intensity > 0.6:
			s.flash = 1.0
			s.next_flash = randf_range(3.0, 9.0)
			var strike: Vector3 = s.dir * (data.radius + 70.0)
			_later(randf_range(0.4, 1.6), func() -> void: _sfx(&"thunder", strike))
		s.flash = maxf(s.flash - delta * 5.0, 0.0)
		var flick: float = s.flash * (0.6 + 0.4 * sin(s.flash * 40.0))
		if s.intensity > 0.0 or s.hold > 0.0:
			out.append({dir = s.dir, radius = s.radius, intensity = maxf(s.intensity, 0.0), flash = flick})
	_storms = _storms.filter(func(s: Dictionary) -> bool: return s.intensity > 0.0 or s.hold > 0.0)
	atmosphere.storms = out


# --- Save ------------------------------------------------------------------------------------------

## Mana, cooldowns, storms (with their rain), springs and eruptions in progress. Plain data.
func save_state() -> Dictionary:
	var storms := []
	for s in _storms:
		var d: Vector3 = s.dir
		storms.append({dir = [d.x, d.y, d.z], radius = s.radius, intensity = s.intensity, hold = s.hold})
	var springs := []
	for sp in _springs:
		var d: Vector3 = sp.dir
		springs.append([d.x, d.y, d.z])
	var volcanoes := []
	var now := Time.get_ticks_msec()
	for v in _volcanoes:
		var u: Vector3 = v.up
		volcanoes.append({up = [u.x, u.y, u.z], left = maxf((v.until - now) / 1000.0, 0.0),
			erupt_left = float(v.get("erupt_left", 0.0))})
	return {version = 1, mana = mana, cooldowns = cooldowns.duplicate(), storms = storms, springs = springs,
		volcanoes = volcanoes}


## Restores save_state(). Springs: their WorldSim effects come back here unless WorldSim already restored
## its permanent effects (effect_count). Storms bring back their rain for the time it had left.
func load_state(d: Dictionary) -> void:
	mana = clampf(float(d.get("mana", mana)), 0.0, SpellDefs.MANA_MAX)
	cooldowns.clear()
	var cds: Dictionary = d.get("cooldowns", {})
	for id in cds:
		cooldowns[StringName(id)] = float(cds[id])
	# Storms: the sky, and the rain still to fall.
	_storms.clear()
	for s: Dictionary in d.get("storms", []):
		var dir := _vec3(s.get("dir", [0, 1, 0]))
		var hold := float(s.get("hold", 0.0))
		_storms.append({dir = dir, radius = float(s.get("radius", 0.1)), intensity = float(s.get("intensity", 0.0)),
			hold = hold, fade = 0.0, flash = 0.0, next_flash = randf_range(2.0, 5.0)})
		if hold > 1.0 and world:
			var r := float(SpellDefs.SPELLS[&"rain"].radius_m)
			var pos := dir * (data.radius + maxf(data.height_at(dir), 0.0))
			world.add_effect(SpellPhysics.RAIN.brush, dir, r, SpellPhysics.RAIN.amount, hold)
			_fx("rain", [fx_parent, pos, dir, r, hold])
	# Springs.
	for sp in _springs:
		if sp.node is Node and is_instance_valid(sp.node):
			(sp.node as Node).queue_free()
	_springs.clear()
	var saved: Array = d.get("springs", [])
	var restored := world.effect_count(WorldSim.Brush.WATER) >= saved.size() if world else true
	for a in saved:
		var up := _vec3(a)
		var pos := up * (data.radius + maxf(data.height_at(up), 0.0))
		if restored:
			# WorldSim brought the water back itself: only the visuals.
			_springs.append({effect = -1, node = _fx("spring", [fx_parent, pos, up]), dir = up})
		else:
			_add_spring(up, pos)
	# Eruptions still running.
	_volcanoes.clear()
	var now := Time.get_ticks_msec()
	for v: Dictionary in d.get("volcanoes", []):
		var up := _vec3(v.get("up", [0, 1, 0]))
		var erupt := float(v.get("erupt_left", 0.0))
		_volcanoes.append({up = up, until = now + int(float(v.get("left", 0.0)) * 1000.0), erupt_left = erupt})
		if erupt > 3.0 and world:
			var vent := up * (data.radius + maxf(data.height_at(up), 0.0) + 1.0)
			world.add_effect(SpellPhysics.VOLCANO_LAVA.brush, up, SpellPhysics.VOLCANO_LAVA.radius_m, SpellPhysics.VOLCANO_LAVA.amount, erupt)
			var fx: Node = _fx("volcano", [fx_parent, vent, up, erupt])
			if fx and fx.has_signal("shake"):
				fx.connect("shake", _on_shake)


static func _vec3(a: Variant) -> Vector3:
	if a is Vector3:
		return a
	var arr: Array = a
	return Vector3(float(arr[0]), float(arr[1]), float(arr[2])).normalized()


# --- Helpers ---------------------------------------------------------------------------------------

func _on_shake(strength: float) -> void:
	# Scale by distance: a far-off eruption is a tremor, not an earthquake.
	if camera and camera.has_method("shake"):
		camera.shake(strength * 1.5 * (1.0 - smoothstep(60.0, 400.0, camera.altitude)))


## A one-off camera shake (an impact), scaled by distance like _on_shake.
func _shake(strength: float) -> void:
	if strength > 0.0:
		_on_shake(strength)


## Tells the crowd (Tribe.react: &"watch", &"miracle", &"flee", &"rain").
func _react(kind: StringName, pos: Vector3, radius: float) -> void:
	if tribe and is_instance_valid(tribe) and tribe.has_method("react"):
		tribe.call("react", kind, pos, radius)


## `base`_<element> for a spell (spell_windup_tide, spell_impact_stone, ...).
func _element_sfx(base: String, id: StringName) -> StringName:
	return StringName(base + "_" + String(SpellDefs.ELEMENT_NAMES[SpellDefs.element_of(id)]).to_lower())


func _later(seconds: float, fn: Callable) -> void:
	get_tree().create_timer(seconds).timeout.connect(fn)


## After `seconds` of simulation (WorldSim.after) when there is a world, else of game time.
func _after(seconds: float, fn: Callable) -> void:
	if world:
		world.after(seconds, fn)
	else:
		_later(seconds, fn)


func _fx(method: String, args: Array) -> Variant:
	if _fx_methods.has(method):
		return _fx_script.callv(method, args)
	return null


func _sfx(id: StringName, pos := Vector3.INF) -> void:
	if _sfx_script:
		_sfx_script.call("play", id, pos)


func _has_sfx(id: StringName) -> bool:
	return _sfx_script != null and _sfx_script.has_method("has") and bool(_sfx_script.call("has", id))
