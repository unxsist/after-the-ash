class_name RootsWind
extends RefCounted
## "Roots Against the Wind" (docs/story.md, Mission 2): right after the First Rain. The Stillness pushes back: an
## ash wind (AshWind) rises on the Pale Reach, the dead plain beyond the hill, and drifts toward the village fields.
## Liora binds the slope below the fields (Rootbind), raises a marsh across the wind's path (Wetland), and holds
## the fields through the storm (about 90 game seconds; they must keep 60 % of their life, rain helps). As it
## clears, Sela sees smoke across the water: wanderers who fled the ash. A root bridge brings them over (Nahla of
## the Tide and two children), a Build Here totem gives them a home, and the tribe celebrates at dusk.
##
## Places come from the generated world (MissionPlaces): the fields, the Pale Reach (the deadest land around
## them, preferably beyond the hill), the slope, the marsh band, and the water to cross (an island within one
## bridge of a reachable shore, else the nearest far shore across a strait; with no other land at all, the
## wanderers come out of the Pale Reach instead). They are saved with the mission (save_state), so a continued
## journey doesn't pick them again on the changed land.
##
## Lessons: Rootbind, Wetland, and the totems (Build Here). Spells beyond the Bloom's gifts (Uplift, Volcano) stay
## asleep until the end.

const TITLE := "Roots Against the Wind"
## The day runs slowly while the mission does (a full day is 8 minutes at speed 1).
const DAY_SPEED := 0.2
## The Pale Reach lies this far upwind of the fields (m); the front stands there and the storm starts from there.
const REACH_M := 100.0
## The storm runs on this far past the fields (m), and lasts this long (game seconds).
const STORM_PAST_M := 32.0
const STORM_SECONDS := 90.0
## The fields must keep this share of their life (the life they had when the storm began).
const KEEP_LIFE := 0.6
## The welcome starts when Nahla is this close to the village's heart (m).
const WELCOME_M := 36.0
## The bound slope: mean roots (cover .g) over 9 points within SLOPE_R m.
const SLOPE_R := 6.0
const SLOPE_ROOTS := 0.4
## The marsh band: this share of its points (land) needs marsh (cover .r) above WALL_MARSH.
const WALL_MARSH := 0.3
const WALL_SHARE := 0.6
## Game seconds the tribe takes to raise the newcomers' home once the site is begun (the whole village helps).
const HOME_SECONDS := 70.0
## Hour the celebration waits for (dusk at the village: the tribe gathers at the fire from 18:00), and how fast the
## day runs to get there.
const DUSK := 18.2
const DUSK_SPEED := 40.0
## The newcomers: Nahla of the Tide and two children (sea-washed undyed cloth and sage, no Bloom greens).
const NEWCOMERS := [
	{variant = "woman", name = "Nahla", age = 30.0, dyes = [12, 12, 9, 13]},  # undyed linen, a sage shawl, a Tide-teal headwrap
	{variant = "girl", name = "Noa", age = 9.0, dyes = [9, 12, 13, 9]},
	{variant = "boy", name = "Rii", age = 7.0, dyes = [12, 9, 13, 2]},
]

## Lines by key in the shared script (assets/narrative/lines.json); here key -> [speaker, fallback text].
const LINES := {
	"wind.rise.1": ["elder", "The grey comes back. It always comes back."],
	"wind.rise.2": ["echo", "My grief does not sleep as deeply as I do."],
	"wind.rise.3": ["echo", "Beyond the hill lies the Pale Reach, where nothing pushes back. A wind of ash is rising there, and it will come for your fields."],
	"wind.rise.4": ["gatherer", "Our fields? We only just got them green!"],
	"wind.slope.1": ["gatherer", "Liora, the slope under the fields is crumbling! The dry soil just blows away."],
	"wind.slope.2": ["echo", "Roots hold what the wind would take. Choose Rootbind, or press 5, and bind the slope below the fields."],
	"wind.slope.done.1": ["echo", "Yes. Roots remember how to hold."],
	"wind.slope.done.2": ["elder", "Hmph. Roots. My grandmother swore by roots."],
	"wind.wall.1": ["echo", "Ash cannot settle on water. Raise a marsh across the wind's path, where the brook spreads out. Choose Wetland, or press 3."],
	"wind.wall.done.1": ["gatherer", "Reeds! A whole wall of reeds and water!"],
	"wind.wall.done.2": ["echo", "It comes now. Hold fast, little flame."],
	"wind.storm.1": ["elder", "Here it comes. Children inside! Cover the wells!"],
	"wind.storm.break": ["echo", "See how it breaks on the reeds."],
	"wind.storm.wilt": ["echo", "The fields are drying out! Bring the rain. Wet ground does not take the ash."],
	"wind.storm.hurt": ["echo", "The wind has passed, but the fields are hurt. Rain on them, and sow again where they are bare."],
	"wind.storm.done.1": ["elder", "Hmph. The grey came, and the grey went, and the fields are still green. Well done, Liora."],
	"wind.storm.done.2": ["echo", "It will come again. But not today."],
	"wind.shore.1": ["gatherer", "Liora, look! Smoke, across the water. Someone is out there!"],
	"wind.shore.2": ["echo", "Wanderers, fleeing the ash. Roots can cross water too. Cast Rootbind on the water, and a bridge will grow from the shore where you stand."],
	"wind.shore.twice": ["echo", "One bridge won't reach so far. Walk out onto it, and cast again."],
	"wind.shore.land": ["echo", "On land the roots only bind the soil. Cast on the water, close to the other side."],
	"wind.shore.done.1": ["gatherer", "It holds! A bridge of roots! Come over, come over!"],
	"wind.plain.1": ["gatherer", "Liora, look! Someone is walking out of the grey!"],
	"wind.welcome.1": ["nahla", "We heard the singing. Across the water, all night long, we heard it."],
	"wind.welcome.2": ["nahla", "I am Nahla, of the Tide. Of what is left of the Tide. These are Noa and Rii."],
	"wind.welcome.3": ["nahla", "My people went away across the stars, long ago. They say the sea up there still sings."],
	"wind.welcome.4": ["elder", "Well, don't stand there dripping. Come in, come in. There's soup. Probably."],
	"wind.home.1": ["echo", "They will need a home. Raise a Build Here totem on good ground near the village, and your people will build there."],
	"wind.home.2": ["gatherer", "A new home! I'll fetch the poles!"],
	"wind.home.done.1": ["gatherer", "A new roof! Nahla, it's yours!"],
	"wind.home.done.2": ["nahla", "Thank you. All of you. We will not forget it."],
	"wind.dusk.1": ["echo", "You did not only heal the land, little flame. You gave them back to each other."],
	"wind.dusk.2": ["nahla", "Your people sing the way the sea used to."],
	"hint.wind.rootbind": ["echo", "Rootbind is the fifth gift on the vine. Press 5, then click the slope where the light stands."],
	"hint.wind.wetland": ["echo", "Wetland is the third gift on the vine. Press 3, then click the ground where the light stands."],
	"hint.wind.bridge": ["echo", "Choose Rootbind and click the water close to the other side. Liora walks to the shore first."],
	"hint.wind.totem": ["echo", "Build Here waits with the totems on the vine. Press 9, then click open ground near the village."],
	"hint.wind.mana": ["echo", "Your people's prayers fill your mana. Wait a breath, or call them to prayer."],
	"mission.wind.complete.text": ["", "The ash wind broke on roots and reeds, and wanderers of the Tide found a home among the Bloom."],
}

## The season a time-lapse holds (-1: none running).
var _lapse_season := -1.0
var title := TITLE
var d: MissionDirector
var main: Node
var data: PlanetData
var village: Node
var tribe: Node
var heroine: Node3D
var site: Node3D
var site_dir := Vector3.ZERO

## Places (saved).
var fields: Array[Dictionary] = []
var fields_c := Vector3.ZERO
var upwind := Vector3.ZERO  # tangent at the fields pointing toward the Pale Reach
var reach := Vector3.ZERO  # the Pale Reach (the wind's origin)
var slope := Vector3.ZERO
var wall: Dictionary = {}  # {centre, across, points}
var cross: Dictionary = {}  # MissionPlaces.crossing(), or {} (the wanderers come out of the Pale Reach)
var home_site := -1
var totem_dir := Vector3.ZERO
var joined := false

var wind: AshWind
var _cross_task := -1
var _cross_result := {}
var _places_ready := false
var _life0 := 0.0
var _life_low := 1.0
var _started_at := 0.0
var _totem_at := -1.0
var _smoke: Node
var _linked_path: Array[Vector3] = []
var _link_check := 0.0
var _broke_told := false
var _connections: Array = []  # [signal, callable] to undo in cleanup()


func _init(director: MissionDirector) -> void:
	d = director
	main = d.main
	data = d.data
	village = main.get("village")
	tribe = main.get("tribe")
	heroine = main.get("heroine")
	site = main.get("site")
	site_dir = main.get("site_dir")


# --- Places ----------------------------------------------------------------------------------------

func _find_places() -> void:
	if _places_ready:
		return
	_places_ready = true
	fields = MissionPlaces.fields_of(village, data)
	var cs: Array = []
	for f in fields:
		cs.append(f.center)
	fields_c = MissionPlaces.mean(cs) if not cs.is_empty() else _village_dir()
	var r := MissionPlaces.pale_reach(data, fields_c, site_dir, REACH_M)
	upwind = r.heading
	reach = r.centre
	slope = MissionPlaces.slope_spot(data, fields, fields_c, upwind)
	if slope == Vector3.ZERO:
		slope = MissionPlaces.move(data, fields_c, upwind, 16.0)
	wall = MissionPlaces.wall_band(data, fields_c, upwind, slope)
	d.note("mission", "places: %d fields; the Pale Reach %.0f m out (dead %.2f, land %.0f%%); slope %.0f m, marsh band %.0f m upwind (%d points)" % [
		fields.size(), REACH_M, r.get("dead", 0.0), r.get("land", 0.0) * 100.0, _dist(slope, fields_c),
		_dist(wall.centre, fields_c), (wall.points as Array).size()])
	# The crossing takes a moment (a grid search over the shore): on a worker thread, wanted at step five.
	var home := _village_dir()
	var result := _cross_result
	_cross_task = WorkerThreadPool.add_task(func() -> void: result.merge(MissionPlaces.crossing(data, home)), false, "crossing")


## The crossing, once its search is done (waits for it when it isn't).
func crossing() -> Dictionary:
	if _cross_task >= 0:
		WorkerThreadPool.wait_for_task_completion(_cross_task)
		_cross_task = -1
		cross = _cross_result.duplicate()
		if cross.is_empty():
			d.note("mission", "no other land across the water: the wanderers come out of the Pale Reach")
		else:
			d.note("mission", "crossing: %s, %.0f m of water (%d cast%s), %.0f m from the village" % [cross.kind, cross.gap_m,
				cross.casts, "" if cross.casts == 1 else "s", _dist(cross.near, _village_dir())])
	return cross


func _village_dir() -> Vector3:
	return (village.get("center") as Vector3).normalized() if village else (site_dir if site_dir != Vector3.ZERO else Vector3.UP)


func _ground(dir: Vector3, lift := 0.0) -> Vector3:
	return MissionPlaces.ground(data, dir, lift)


func _dist(a: Vector3, b: Vector3) -> float:
	return MissionPlaces.dist(data, a, b)


# --- World measures --------------------------------------------------------------------------------

## Mean of a surface channel (0 ash, 1 life, 2 moisture) over a small disc.
func mean_around(dir: Vector3, radius_m: float, channel: int) -> float:
	var acc: float = data.surface_at(dir)[channel]
	var tt := dir.cross(Vector3.UP if absf(dir.y) < 0.95 else Vector3.RIGHT).normalized()
	var b := dir.cross(tt)
	for k in 8:
		var a := k * TAU / 8.0
		acc += data.surface_at((dir + (tt * cos(a) + b * sin(a)) * radius_m / data.radius).normalized())[channel]
	return acc / 9.0


## The fields' life: the mean over every bed spot.
func fields_life() -> float:
	var acc := 0.0
	var n := 0
	for f in fields:
		for s: Vector3 in f.spots:
			acc += mean_around(s, 3.0, 1)
			n += 1
	return acc / n if n > 0 else mean_around(fields_c, 8.0, 1)


## The share of their life the fields kept since the storm began.
func life_kept() -> float:
	return fields_life() / maxf(_life0, 0.15)


## Mean roots over the slope (cover .g, the CPU copy).
func slope_roots() -> float:
	var acc := data.cover_at(slope).g
	var tt := slope.cross(Vector3.UP if absf(slope.y) < 0.95 else Vector3.RIGHT).normalized()
	var b := slope.cross(tt)
	for k in 8:
		var a := k * TAU / 8.0
		acc += data.cover_at((slope + (tt * cos(a) + b * sin(a)) * SLOPE_R / data.radius).normalized()).g
	return acc / 9.0


## Points of the marsh band with marsh (or open water on them).
func wall_marshed() -> int:
	var n := 0
	for p: Vector3 in wall.get("points", []):
		if data.cover_at(p).r >= WALL_MARSH or data.surface2_at(p).g >= 0.9:
			n += 1
	return n


func wall_needed() -> int:
	return maxi(int(ceil((wall.get("points", []) as Array).size() * WALL_SHARE)), 1)


## The other land is linked to the home shore (a root bridge); keeps the path over it for the walk.
func bridged() -> bool:
	if cross.is_empty():
		return true
	if not _linked_path.is_empty():
		return true
	if d.clock - _link_check < 1.5:
		return false
	_link_check = d.clock
	_linked_path = MissionPlaces.linked(data, cross.near, cross.far, cross.far_pts, cross.wait)
	return not _linked_path.is_empty()


func standing() -> bool:
	if heroine and heroine.has_method("is_moving"):
		return not heroine.call("is_moving")
	return true


# --- Steps -----------------------------------------------------------------------------------------

func build() -> Array[MissionStep]:
	_find_places()
	return [_wind_rises(), _bind_slope(), _green_wall(), _hold_storm(), _far_shore(), _bridge(), _walk_in(),
		_build_totem(), _new_home(), _celebration()]


func _make_wind() -> void:
	if wind and is_instance_valid(wind):
		return
	wind = AshWind.new()
	wind.name = "AshWind"
	wind.headless = not main.is_inside_tree() or Shot.args.has("no-wind-fx")
	d.add_child(wind)
	wind.setup(data, main.get("world"), reach, fields_c, STORM_PAST_M)
	wind.weakened.connect(func(_s: float) -> void:
		if _broke_told:
			return
		_broke_told = true
		# The reeds' line only where it broke on them (it can also break on wet fields or the green hill).
		if not wall.is_empty() and _dist(wind.centre(), wall.centre) < AshWind.P.half_width_m * 1.1:
			d.celebrate("The marsh breaks the wind")
			d.say(lines(["wind.storm.break"]))
		else:
			d.celebrate("Wet, living ground breaks the wind"))


func _wind_rises() -> MissionStep:
	var s := MissionStep.new(&"wind_rises")
	s.on_enter = func() -> void:
		_started_at = d.clock
		d.slow_day(DAY_SPEED)
		# The First Rain's gifts are hers (even where that mission had no hill for the spring); Rootbind and Wetland
		# wake in their steps, Build Here with the newcomers.
		for id in [&"rain", &"seed", &"spring"]:
			d.locked.erase(id)
		d.lock_spells([&"wetland", &"rootbind", &"uplift", &"volcano", &"totem_build"])
		if site and site.get("state") == &"dormant" and site.has_method("set_state"):
			site.call("set_state", &"awake")  # (a dev start at Mission 2: the hill woke in the First Rain)
		if d.resuming:
			return
		_make_wind()
		wind.gather(0.0)
		# M8 integration: Mission 2 has a day of its own. It comes after the First Rain's afternoon and the free play between
		# them, and it ran into the night long before its dusk at the fire. So a night passes, in a time-lapse.
		var sky_node: Object = main.get("sky")
		if sky_node and sky_node.has_method("local_hour") and not _morning():
			_lapse_season = float(sky_node.get("season"))
			sky_node.set("speed", DUSK_SPEED)
			GameUI.notify("A night passes", &"info")
		# Show the grey front on the horizon: from the fields, looking out toward the Pale Reach.
		var at := MissionPlaces.move(data, fields_c, upwind, -12.0)
		d.nudge_camera(at, 75.0, MissionDirector.heading_toward(at, reach), 1.0)
	s.intro = [{until = func() -> bool:
		var sky_node: Object = main.get("sky")
		if sky_node and _lapse_season >= 0.0:
			sky_node.set("season", _lapse_season)  # (a time-lapse is one night, not a month: the speed moves the year too)
		if _morning():
			if sky_node and float(sky_node.get("speed")) > DAY_SPEED:
				sky_node.set("speed", DAY_SPEED)
			d.note(&"wind_rises", "morning: hour %.1f, season %.2f" % [float(sky_node.call("local_hour", _village_dir())) if sky_node else 0.0, float(sky_node.get("season")) if sky_node else 0.0])
			_lapse_season = -1.0
			return true
		return false, max = 16.0}, {wait = 1.0}] + lines(["wind.rise.1", "wind.rise.2", "wind.rise.3", "wind.rise.4"])
	return s


func _bind_slope() -> MissionStep:
	var s := MissionStep.new(&"bind_slope")
	s.on_enter = func() -> void:
		d.unlock_spell(&"rootbind")
		if not d.resuming:
			_make_wind()
			if wind.state == &"idle":
				wind.gather(0.0)
	s.intro = lines(["wind.slope.1", "wind.slope.2"])
	s.objective = "Bind the slope below the fields with Rootbind"
	s.marker = func() -> Vector3: return _ground(slope, 3.0)
	s.marker_label = "Bind the slope"
	s.progress = func() -> float: return slope_roots() / SLOPE_ROOTS
	s.on_active = func() -> void: d.highlight_spell(&"rootbind")
	s.done = func() -> bool: return slope_roots() >= SLOPE_ROOTS
	s.hints = [
		{after = 14.0, when = func() -> bool: return d.caster.selected != &"rootbind", lines = lines(["hint.wind.rootbind"]),
			action = func() -> void: d.highlight_spell(&"rootbind")},
		{after = 30.0, idle = 6.0, when = func() -> bool: return d.caster.mana < SpellDefs.SPELLS[&"rootbind"].cost,
			lines = lines(["hint.wind.mana"])},
		{after = 50.0, idle = 15.0, repeat = 60.0, action = func() -> void:
			d.caster.select(&"rootbind")
			d.nudge_camera(slope, 70.0)},
	]
	s.on_done = func() -> void: d.clear_highlight(&"rootbind")
	s.toast = "The slope holds"
	s.outro = lines(["wind.slope.done.1", "wind.slope.done.2"])
	return s


func _green_wall() -> MissionStep:
	var s := MissionStep.new(&"green_wall")
	s.on_enter = func() -> void: d.unlock_spell(&"wetland")
	s.intro = lines(["wind.wall.1"])
	s.objective = "Raise a marsh across the wind's path"
	s.marker = func() -> Vector3: return _ground(wall.centre, 3.0)
	s.marker_label = "Green wall"
	s.progress = func() -> float: return float(wall_marshed()) / wall_needed()
	s.on_active = func() -> void:
		d.highlight_spell(&"wetland")
		d.nudge_camera(wall.centre, 80.0, MissionDirector.heading_toward(reach, fields_c))
	s.done = func() -> bool: return wall_marshed() >= wall_needed()
	s.hints = [
		{after = 14.0, when = func() -> bool: return d.caster.selected != &"wetland", lines = lines(["hint.wind.wetland"]),
			action = func() -> void: d.highlight_spell(&"wetland")},
		{after = 30.0, idle = 6.0, when = func() -> bool: return d.caster.mana < SpellDefs.SPELLS[&"wetland"].cost,
			lines = lines(["hint.wind.mana"])},
		{after = 55.0, idle = 15.0, repeat = 60.0, action = func() -> void:
			d.caster.select(&"wetland")
			d.nudge_camera(wall.centre, 70.0)},
	]
	s.on_done = func() -> void: d.clear_highlight(&"wetland")
	s.toast = "A green wall stands in the wind's path"
	s.outro = lines(["wind.wall.done.1", "wind.wall.done.2"])
	return s


func _hold_storm() -> MissionStep:
	var s := MissionStep.new(&"hold_storm")
	s.on_enter = func() -> void:
		if d.resuming:
			return
		_make_wind()
		_life0 = fields_life()
		_life_low = 1.0
		var to := wind.target_m() + STORM_PAST_M
		wind.speed = to / STORM_SECONDS
		wind.start_storm(0.0, to)
		d.note(&"hold_storm", "storm: %.0f m in %.0f s; the fields' life %.2f" % [to, STORM_SECONDS, _life0])
		# Watch it come: from behind the fields, looking out at the wall coming over the land toward them.
		var at := MissionPlaces.move(data, fields_c, upwind, -22.0)
		d.nudge_camera(at, 88.0, MissionDirector.heading_toward(at, reach), 1.0)
	s.intro = lines(["wind.storm.1"])
	s.objective = "Hold through the storm: keep the fields alive"
	s.progress = func() -> float:
		if wind and not wind.is_over():
			return wind.progress() * 0.999
		return clampf(life_kept() / KEEP_LIFE, 0.0, 1.0)
	s.marker = func() -> Vector3: return _ground(fields_c, 4.0)
	s.marker_label = "The fields"
	s.done = func() -> bool: return (wind == null or wind.is_over()) and life_kept() >= KEEP_LIFE
	s.on_update = func(_dt: float) -> void:
		var k := life_kept()
		_life_low = minf(_life_low, k)
		if wind and not wind.is_over() and k < 0.82:
			d.hint_now("wilting", {lines = lines(["wind.storm.wilt"]), action = func() -> void: d.caster.select(&"rain")}, 40.0)
	s.hints = [
		{after = 20.0, idle = 4.0, repeat = 45.0, when = func() -> bool: return (wind == null or wind.is_over()) and life_kept() < KEEP_LIFE,
			lines = lines(["wind.storm.hurt"]), action = func() -> void: d.caster.select(&"rain")},
	]
	s.on_done = func() -> void:
		if d.resuming:
			return
		d.note(&"hold_storm", "the fields kept %.0f%% of their life (lowest %.0f%%); the front lost %.0f%% of its strength" % [
			life_kept() * 100.0, _life_low * 100.0, (wind.absorbed if wind else 0.0) * 100.0])
	s.toast = "The fields held"
	s.outro = lines(["wind.storm.done.1", "wind.storm.done.2"])
	return s


## A story beat: smoke across the water (or someone walking out of the grey), the newcomers waiting there.
func _far_shore() -> MissionStep:
	var s := MissionStep.new(&"far_shore")
	s.on_enter = func() -> void:
		crossing()
		_spawn_newcomers()
		if cross.is_empty():
			s.intro = [{wait = 1.0}] + lines(["wind.plain.1"])
			return
		s.intro = [{wait = 1.5}] + lines(["wind.shore.1", "wind.shore.2"] + (["wind.shore.twice"] if int(cross.casts) > 1 else []))
		if not d.resuming:
			d.nudge_camera(MissionPlaces.mean([cross.near, cross.far]), clampf(float(cross.gap_m) * 2.2 + 40.0, 70.0, 150.0),
				MissionDirector.heading_toward(cross.near, cross.far))
	return s


func _bridge() -> MissionStep:
	var s := MissionStep.new(&"bridge")
	s.skip_if = func() -> bool: return crossing().is_empty()
	s.on_enter = func() -> void:
		s.objective = "Grow a root bridge to the island" if cross.get("kind", &"island") == &"island" else "Grow a root bridge to the far shore"
	s.objective = "Grow a root bridge to the island"
	s.marker = func() -> Vector3: return _ground(cross.far, 2.0) if not cross.is_empty() else Vector3.INF
	s.marker_label = "The wanderers"
	s.on_active = func() -> void: d.highlight_spell(&"rootbind")
	s.done = bridged
	s.hints = [
		{after = 16.0, when = func() -> bool: return d.caster.selected != &"rootbind", lines = lines(["hint.wind.bridge"]),
			action = func() -> void: d.highlight_spell(&"rootbind")},
		{after = 30.0, idle = 6.0, when = func() -> bool: return d.caster.mana < SpellDefs.SPELLS[&"rootbind"].cost,
			lines = lines(["hint.wind.mana"])},
		{after = 50.0, idle = 15.0, repeat = 70.0, action = _guide_bridge},
	]
	s.on_done = func() -> void: d.clear_highlight(&"rootbind")
	s.toast = "A bridge of roots"
	s.outro = lines(["wind.shore.done.1"])
	return s


func _walk_in() -> MissionStep:
	var s := MissionStep.new(&"walk_in")
	s.on_enter = func() -> void:
		if d.resuming or tribe == null or not tribe.has_method("walk_in"):
			return
		var path: Array[Vector3] = []
		if cross.is_empty():
			path = [MissionPlaces.move(data, fields_c, upwind, 30.0)]
		else:
			_link_check = -INF
			bridged()
			path = _linked_path.duplicate()
			if path.is_empty():
				path = [cross.far, cross.near]
			path.push_front(cross.wait)
		tribe.call("walk_in", path)
		var nahla: Vector3 = tribe.call("newcomer_pos", 0)
		if nahla != Vector3.ZERO:
			d.nudge_camera(nahla.normalized(), 55.0)
	s.objective = "Welcome the wanderers"
	s.marker = func() -> Vector3:
		var p: Vector3 = tribe.call("newcomer_pos", 0) if tribe and tribe.has_method("newcomer_pos") else Vector3.ZERO
		return p + p.normalized() * 3.0 if p != Vector3.ZERO else Vector3.INF
	s.marker_label = "Nahla"
	s.done = func() -> bool:
		if tribe == null or not tribe.has_method("newcomers_arrived") or bool(tribe.call("newcomers_arrived")) or d.step_clock > 240.0:
			return true
		# (M8 integration: the welcome begins as Nahla comes up into the village, not two and a half minutes later at the fire.)
		var p: Vector3 = tribe.call("newcomer_pos", 0)
		return p != Vector3.ZERO and _dist(p.normalized(), _village_dir()) < WELCOME_M
	s.on_done = func() -> void:
		joined = true
		_stop_smoke()
	s.toast = "The wanderers join the tribe"
	s.outro = lines(["wind.welcome.1", "wind.welcome.2", "wind.welcome.3", "wind.welcome.4"])
	return s


func _build_totem() -> MissionStep:
	var s := MissionStep.new(&"build_totem")
	s.on_enter = func() -> void: d.unlock_spell(&"totem_build")
	s.intro = lines(["wind.home.1"])
	s.objective = "Place a Build Here totem near the village"
	s.on_active = func() -> void:
		_totem_at = -1.0
		d.highlight_spell(&"totem_build")
		if not d.caster.totem_placed.is_connected(_on_totem):
			d.caster.totem_placed.connect(_on_totem)
			_connections.append([d.caster.totem_placed, _on_totem])
	s.done = func() -> bool: return _totem_at >= 0.0
	s.hints = [
		{after = 14.0, when = func() -> bool: return d.caster.selected != &"totem_build", lines = lines(["hint.wind.totem"]),
			action = func() -> void: d.highlight_spell(&"totem_build")},
		{after = 40.0, idle = 10.0, when = func() -> bool: return d.caster.mana < SpellDefs.TOTEMS[&"totem_build"].cost,
			lines = lines(["hint.wind.mana"])},
	]
	s.on_done = func() -> void: d.clear_highlight(&"totem_build")
	s.toast = "The totem marks good ground"
	s.outro = lines(["wind.home.2"])
	return s


func _new_home() -> MissionStep:
	var s := MissionStep.new(&"new_home")
	s.on_enter = func() -> void:
		if village == null or not village.has_method("begin_site"):
			return
		if home_site >= 0 and not _site(home_site).is_empty():
			return  # (a continued journey: the home is already going up)
		home_site = int(village.call("begin_site", &"home", totem_dir))
		if home_site < 0:
			home_site = int(village.call("begin_site", &"home", Vector3.ZERO))
		d.note(&"new_home", "home site %d%s" % [home_site, (" %.0f m from the totem" % _dist(_site(home_site).pos, totem_dir)) if home_site >= 0 and totem_dir != Vector3.ZERO else ""])
		if home_site >= 0 and not d.resuming:
			d.nudge_camera((_site(home_site).pos as Vector3).normalized(), 50.0)
	s.objective = "Raise a home for the newcomers"
	s.marker = func() -> Vector3:
		var st := _site(home_site)
		return (st.pos as Vector3) + (st.pos as Vector3).normalized() * 5.0 if not st.is_empty() else Vector3.INF
	s.marker_label = "New home"
	s.progress = func() -> float:
		var st := _site(home_site)
		return float(st.get("progress", 1.0)) if not st.is_empty() else 1.0
	s.on_update = func(dt: float) -> void:
		# The whole village pitches in (the builders the tribe sends come too).
		if home_site >= 0 and village.has_method("work_site"):
			village.call("work_site", home_site, 1400.0 * dt / HOME_SECONDS)
	s.done = func() -> bool: return home_site < 0 or _site(home_site).is_empty()
	s.toast = "A new home stands"
	s.outro = lines(["wind.home.done.1", "wind.home.done.2"])
	return s


func _celebration() -> MissionStep:
	var s := MissionStep.new(&"celebration")
	var sky: Object = main.get("sky")
	s.on_enter = func() -> void:
		if d.resuming:
			return
		if sky and not _dusk():
			_lapse_season = float(sky.get("season"))
			sky.set("speed", DUSK_SPEED)  # the day runs on to dusk, a time-lapse over the village
		var fire := _fire_dir()
		var c := _village_dir()
		d.frame_camera(MissionPlaces.move(data, fire, MissionPlaces.toward(fire, c), -14.0), 34.0,
			MissionDirector.heading_toward(MissionPlaces.move(data, fire, MissionPlaces.toward(fire, c), -14.0), fire), -14.0, 0.7)
		GameUI.set_hud_visible(false)
	s.intro = [{until = func() -> bool:
		if sky and _lapse_season >= 0.0:
			sky.set("season", _lapse_season)
		if _dusk():
			if sky and float(sky.get("speed")) > DAY_SPEED:
				sky.set("speed", DAY_SPEED)
			_lapse_season = -1.0
			return true
		return false, max = 40.0}, {wait = 4.0}] + lines(["wind.dusk.1", "wind.dusk.2"]) + [{wait = 2.0}]
	s.on_done = func() -> void:
		d.release_camera()
		GameUI.set_hud_visible(true)
	return s


## The morning Mission 2 begins in (it's also fine later in the morning).
func _morning() -> bool:
	var sky: Object = main.get("sky")
	if sky == null or not sky.has_method("local_hour"):
		return true
	var h: float = sky.call("local_hour", _village_dir())
	return h >= 8.6 and h < 10.6


func _dusk() -> bool:
	var sky: Object = main.get("sky")
	if sky == null or not sky.has_method("local_hour"):
		return true
	var h: float = sky.call("local_hour", _village_dir())
	return h >= DUSK and h < 21.0


func _fire_dir() -> Vector3:
	if village:
		var fires: Array = village.call("pois_of", TribeDefs.Poi.FIRE)
		if not fires.is_empty():
			return (fires[0].pos as Vector3).normalized()
	return _village_dir()


## A construction site by id (Village.sites()), or {} once it is finished (or never was).
func _site(id: int) -> Dictionary:
	if id < 0 or village == null or not village.has_method("sites"):
		return {}
	for st: Dictionary in village.call("sites"):
		if int(st.get("id", -1)) == id:
			return st
	return {}


func _on_totem(kind: StringName, dir: Vector3, _index: int) -> void:
	if kind == &"build" and d.current and d.current.id == &"build_totem":
		totem_dir = dir
		_totem_at = d.clock


# --- Guidance ---------------------------------------------------------------------------------------

func _guide_bridge() -> void:
	if cross.is_empty():
		return
	d.caster.select(&"rootbind")
	d.nudge_camera(cross.near, 70.0, MissionDirector.heading_toward(cross.near, cross.far))
	if heroine and standing() and _dist(heroine.get("dir"), cross.near) > 30.0:
		heroine.call("walk_to", cross.near, true)


# --- Newcomers and their smoke ------------------------------------------------------------------------

func _spawn_newcomers() -> void:
	if tribe == null or not tribe.has_method("spawn_newcomers") or joined:
		return
	if int(tribe.call("newcomer_count")) > 0:
		return
	var at: Vector3 = cross.wait if not cross.is_empty() else reach
	tribe.call("spawn_newcomers", at, NEWCOMERS)
	if not cross.is_empty() and main.is_inside_tree():
		_smoke = AshWindFx.campfire_smoke(main, _ground(at, 0.2), at)


func _stop_smoke() -> void:
	if _smoke and is_instance_valid(_smoke):
		_smoke.call("stop")
	_smoke = null


# --- Reactions to casts ------------------------------------------------------------------------------

func on_cast(id: StringName, pos: Vector3) -> void:
	var step := d.current.id if d.current else &""
	match step:
		&"bridge":
			if id == &"rootbind" and not cross.is_empty() and data.height_at(pos.normalized()) > 0.4 \
					and _dist(pos, cross.far) < 40.0:
				d.hint_now("bridge_land", {lines = lines(["wind.shore.land"])}, 30.0)
			_link_check = -INF


# --- Lines, summary, saving -------------------------------------------------------------------------

func lines(keys: Array) -> Array:
	var out: Array = []
	for k: String in keys:
		var def: Array = LINES.get(k, ["echo", k])
		out.append({speaker = StringName(def[0]), key = k, text = def[1], at = place_of})
	return out


## Where a villager's voice comes from: the fields during the wind, the newcomers' spot for Nahla, else the
## village heart. The echo is everywhere.
func place_of(speaker: StringName) -> Vector3:
	match speaker:
		&"echo", &"":
			return Vector3.INF
		&"nahla":
			var p: Vector3 = tribe.call("newcomer_pos", 0) if tribe and tribe.has_method("newcomer_pos") else Vector3.ZERO
			if p != Vector3.ZERO:
				return p + p.normalized() * 1.6
	var step := d.current.id if d.current else &""
	if step in [&"wind_rises", &"bind_slope", &"green_wall", &"hold_storm"]:
		return _ground(fields_c, 1.6)
	if step in [&"far_shore", &"bridge"] and not cross.is_empty():
		return _ground(cross.near, 1.6)
	return _ground(_village_dir(), 1.6)


func summary() -> Dictionary:
	var mins := maxi(int(round((d.clock - _started_at) / 60.0)), 1)
	var people: int = (tribe.get("_agents") as Array).size() if tribe and tribe.get("_agents") is Array else 0
	var rows: Array = ["Time: %d min" % mins, "Spells cast: %d" % d.casts.size()]
	if _life0 > 0.0:
		rows.append("Fields kept: %d%%" % int(round(clampf(_life_low, 0.0, 1.0) * 100.0)))
	if people > 0:
		rows.append("People: %d" % people)
	return {
		title = TITLE,
		subtitle = d.text_of({key = "mission.wind.complete.text", text = LINES["mission.wind.complete.text"][1]}),
		lines = rows,
		unlock_note = "Every gift is awake now: Uplift and Volcano too",
	}


func save_state() -> Dictionary:
	crossing()
	var c := cross.duplicate()
	return {version = 1, fields_c = fields_c, upwind = upwind, reach = reach, slope = slope, wall = wall.duplicate(true),
		cross = c, home_site = home_site, totem = totem_dir, joined = joined, life0 = _life0}


func load_state(st: Dictionary) -> void:
	if st.is_empty() or int(st.get("version", 0)) != 1:
		return
	fields = MissionPlaces.fields_of(village, data)
	fields_c = st.get("fields_c", fields_c)
	upwind = st.get("upwind", upwind)
	reach = st.get("reach", reach)
	slope = st.get("slope", slope)
	wall = st.get("wall", {})
	cross = st.get("cross", {})
	home_site = int(st.get("home_site", -1))
	totem_dir = st.get("totem", Vector3.ZERO)
	joined = bool(st.get("joined", false))
	_life0 = float(st.get("life0", 0.0))
	_places_ready = not wall.is_empty() and upwind != Vector3.ZERO
	if not _places_ready:
		_find_places()


## The mission ends or leaves: the wind and the smoke go, waiting newcomers too (if they never crossed).
func cleanup() -> void:
	if wind and is_instance_valid(wind):
		wind.stop()
		wind.queue_free()
	wind = null
	_stop_smoke()
	for c in _connections:
		if (c[0] as Signal).is_connected(c[1]):
			(c[0] as Signal).disconnect(c[1])
	_connections.clear()
	if _cross_task >= 0:
		WorkerThreadPool.wait_for_task_completion(_cross_task)
		_cross_task = -1
