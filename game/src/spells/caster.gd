class_name Caster
extends Node
## Casting spells from the god camera: pick a spell (spell bar or keys 1-5), aim with the cursor (a
## ring follows the ground), click to cast. Dragging still turns the world. Right click or Esc
## cancels. Mana refills faster the more of the world lives.
##
## Each spell becomes simulation effects (WorldSim brushes) plus visuals and sound. Effects, sounds,
## the spell bar and the target marker come from their own parts (SpellFx, Sfx, SpellBar,
## TargetMarker) and are picked up when present.

signal cast(id: StringName, pos: Vector3)
## Milestone 6: mana arrived (source: &"worship" | &"life" | &"wellspring"); the HUD and motes listen.
signal mana_gained(amount: float, source: StringName)

const CLICK_SLOP := 6.0
const MAX_SPRINGS := 3

var data: PlanetData
var world: WorldSim
var camera: PlanetCamera
var atmosphere: AtmosphereEffect
var fx_parent: Node3D
## The heroine (optional): casts are animated through her.
var hero: Node3D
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

var _bar: Control
var _marker: Node3D
var _press_pos := Vector2.ZERO
var _press_button := 0
var _target := Vector3.ZERO
var _target_ok := false
var _storms: Array[Dictionary] = []   # {dir, radius, intensity, hold, fade}
var _springs: Array[Dictionary] = []  # {effect, node}
var _volcanoes: Array[Dictionary] = []  # {up, until (msec)}
var _fx_script: Script
var _sfx_script: Script
var _bar_script: Script
var _fx_methods := {}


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


## The spell bar appears (and fades itself in) the first time casting is enabled.
func _make_bar() -> void:
	var layer := CanvasLayer.new()
	layer.layer = 8
	Shot.ui_parent().add_child.call_deferred(layer)
	_bar = _bar_script.new()
	layer.add_child(_bar)
	_bar.spell_selected.connect(select)
	_bar.spell_cleared.connect(select.bind(&""))


static func _script(path: String) -> Script:
	return load(path) if ResourceLoader.exists(path) else null


## Spells the player can't use yet (id -> true), set by the mission.
var locked_spells := {}


func select(id: StringName) -> void:
	if id != &"" and not SpellDefs.SPELLS.has(id):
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
			# No spell bar (yet): number keys pick spells directly.
			for id in SpellDefs.ORDER:
				if SpellDefs.SPELLS[id].hotkey == k:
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
	mana = minf(mana + delta * (2.0 + 40.0 * data.life_fraction), SpellDefs.MANA_MAX)
	if _bar:
		_bar.set_mana(mana, SpellDefs.MANA_MAX)
		for id in SpellDefs.ORDER:
			_bar.set_affordable(id, mana >= SpellDefs.SPELLS[id].cost and not locked_spells.has(id))
	if enabled and selected != &"":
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


## Casts a spell at a world position (also used by demos and tests). Returns false if refused.
## Milestone 6: mana from a source (worship motes reaching Liora, the living world, wellsprings).
func add_mana(amount: float, source: StringName) -> void:
	mana = minf(mana + amount, SpellDefs.MANA_MAX)
	mana_gained.emit(amount, source)


func try_cast(id: StringName, pos: Vector3, free := false) -> bool:
	var def: Dictionary = SpellDefs.SPELLS[id]
	if not free and (mana < def.cost or locked_spells.has(id) or not _valid_target(id, pos)):
		if _bar:
			_bar.flash_denied(id)
		_sfx(&"spell_denied")
		return false
	if not free:
		mana -= def.cost
	# With the heroine on the land, she raises her staff and the spell lands when her light arrives.
	if not free and hero and is_instance_valid(hero) and not bool(hero.get("busy")):
		hero.call("play_cast", pos, SpellDefs.color_of(id))
		hero.connect("cast_arrived", func(_t: Vector3) -> void: _apply(id, pos), CONNECT_ONE_SHOT)
		cast.emit(id, pos)
		return true
	_apply(id, pos)
	cast.emit(id, pos)
	return true


## The spell's effects at a point: simulation brushes, storm, visuals and sounds.
func _apply(id: StringName, pos: Vector3) -> void:
	var def: Dictionary = SpellDefs.SPELLS[id]
	var up := pos.normalized()
	var r: float = def.radius_m
	var color := SpellDefs.color_of(id)
	_fx("cast", [fx_parent, pos, up, color, minf(r, 24.0)])
	var els: Array = def.elements
	_sfx(StringName("cast_" + String(SpellDefs.ELEMENT_NAMES[els[0]]).to_lower()), pos)
	match id:
		&"rain":
			var dur: float = def.duration_s
			world.add_effect(WorldSim.Brush.WATER, up, r, 0.005, dur)
			_add_storm(up, r * 1.6, dur)
			_fx("rain", [fx_parent, pos, up, r, dur])
			_later(2.5, func() -> void: _sfx(&"thunder", pos + up * 60.0))
		&"spring":
			var eff := world.add_effect(WorldSim.Brush.WATER, up, maxf(r, 5.0), 0.22, -1.0)
			var node: Node = _fx("spring", [fx_parent, pos, up])
			_springs.append({effect = eff, node = node})
			if _springs.size() > MAX_SPRINGS:
				var old: Dictionary = _springs.pop_front()
				world.stop_effect(old.effect)
				if old.node is Node and is_instance_valid(old.node):
					if (old.node as Node).has_method("stop"):
						old.node.call("stop")
					else:
						(old.node as Node).queue_free()
			_sfx(&"spring_open", pos)
		&"seed":
			world.add_effect(WorldSim.Brush.LIFE, up, r, 0.7, 0.4)
			_fx("sprout", [fx_parent, pos, up, r * 0.5])
			_sfx(&"sprout", pos)
		&"uplift":
			var dur: float = def.duration_s
			world.add_effect(WorldSim.Brush.UPLIFT, up, r, 0.08, dur)
			var u: Node = _fx("uplift", [fx_parent, pos, up, r, dur])
			if u and u.has_signal("shake"):
				u.connect("shake", _on_shake)
			_sfx(&"uplift_rumble", pos)
		&"volcano":
			var dur: float = def.duration_s
			world.add_effect(WorldSim.Brush.CONE, up, r, 0.5, 5.0)
			_fx("uplift", [fx_parent, pos, up, r, 5.0])
			_sfx(&"uplift_rumble", pos)
			world.after(4.0, func() -> void:
				var vent := up * (data.radius + maxf(data.height_at(up), 0.0) + 1.0)
				world.add_effect(WorldSim.Brush.LAVA, up, 7.0, 0.3, dur)
				_volcanoes.append({up = up, until = Time.get_ticks_msec() + int((dur + 90.0) * 1000.0)})
				var v: Node = _fx("volcano", [fx_parent, vent, up, dur])
				if v and v.has_signal("shake"):
					v.connect("shake", _on_shake)
				_sfx(&"volcano_erupt", vent))


## Where lava meets the sea or running water: billowing steam and a hiss (from the fresh readback).
func _on_world_refreshed(_regions: Array) -> void:
	var now := Time.get_ticks_msec()
	_volcanoes = _volcanoes.filter(func(v: Dictionary) -> bool: return v.until > now)
	for v in _volcanoes:
		var up: Vector3 = v.up
		var t := up.cross(Vector3.UP if absf(up.y) < 0.95 else Vector3.RIGHT).normalized()
		var b := up.cross(t)
		var puffs := 0
		for i in 48:
			var a := i * 2.399963
			var r := (8.0 + 90.0 * fmod(i * 0.618, 1.0)) / data.radius
			var d := (up + (t * cos(a) + b * sin(a)) * r).normalized()
			var s2 := data.surface2_at(d)
			if s2.a < 0.15:
				continue
			if data.height_at(d) < 0.6 or s2.g > 0.3:
				var pos := d * (data.radius + maxf(data.height_at(d), 0.0))
				_fx("steam", [fx_parent, pos, d, 1.0])
				_sfx(&"lava_hiss", pos)
				puffs += 1
				if puffs >= 2:
					break


## How strongly it is raining at a direction (0..1), from the storms overhead.
func rain_at(dir: Vector3) -> float:
	var r := 0.0
	for s in _storms:
		var ang := dir.angle_to(s.dir)
		r = maxf(r, s.intensity * (1.0 - smoothstep(s.radius * 0.5, s.radius * 1.4, ang)) * (1.0 if s.hold > 0.0 else 0.5))
	return r


func _valid_target(id: StringName, pos: Vector3) -> bool:
	var h := data.height_at(pos.normalized())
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


func _add_storm(up: Vector3, radius_m: float, duration: float) -> void:
	_storms.append({dir = up, radius = radius_m / data.radius, intensity = 0.0, hold = duration, fade = 0.0,
		flash = 0.0, next_flash = randf_range(2.0, 5.0)})
	if _storms.size() > 4:
		_storms.pop_front()


func _update_storms(delta: float) -> void:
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


func _on_shake(strength: float) -> void:
	# Scale by distance: a far-off eruption is a tremor, not an earthquake.
	camera.shake(strength * 1.5 * (1.0 - smoothstep(60.0, 400.0, camera.altitude)))


func _later(seconds: float, fn: Callable) -> void:
	get_tree().create_timer(seconds).timeout.connect(fn)


func _fx(method: String, args: Array) -> Variant:
	if _fx_methods.has(method):
		return _fx_script.callv(method, args)
	return null


func _sfx(id: StringName, pos := Vector3.INF) -> void:
	if _sfx_script:
		_sfx_script.call("play", id, pos)
