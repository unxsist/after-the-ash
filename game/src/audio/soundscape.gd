class_name Soundscape
extends Node
## The living planet's soundscape: ambience layers and the two music themes, crossfaded from four
## parameters. Add one to the main scene and feed it every frame (or whenever the values change):
##   set_altitude(t)  0 = at the ground, 1 = orbit
##   set_night(t)     0 = day, 1 = deep night
##   set_coast(t)     0 = far from the sea, 1 = on the shore
##   set_life(t)      0 = dead ash, 1 = lush; ash_theme blends into bloom_theme as it rises
##   set_rain(t)      0 = dry, 1 = pouring around the camera (also adds a little wind)
##   set_river(t)     0 = no flowing water nearby, 1 = standing by a stream
##   set_lava(t)      0 = no lava nearby, 1 = beside a lava flow
## Everything is silent when the Shot autoload is active (screenshots) or `--mute` is a user arg.
## Needs buses Music and Ambience (game/default_bus_layout.tres); missing ones are created at runtime.

const AUDIO := "res://assets/audio/"
const BUS_MUSIC := &"Music"
const BUS_AMBIENCE := &"Ambience"
const SILENT_DB := -60.0

@export var music_db := -6.0  ## level of the music at full mix
@export var ambience_db := 0.0  ## level of the ambience layers at full mix
@export var ambience_tau := 1.5  ## seconds, smoothing of ambience gains
@export var music_tau := 4.0  ## seconds, smoothing of the music blend

# Layer id -> {path, bus}. `gain` is the current smoothed linear gain, `target` where it is heading.
var _layers := {
	"wind_ash": {"path": "ambience/wind_ash.ogg", "bus": BUS_AMBIENCE},
	"wind_orbit": {"path": "ambience/wind_orbit.ogg", "bus": BUS_AMBIENCE},
	"surf": {"path": "ambience/surf.ogg", "bus": BUS_AMBIENCE},
	"night": {"path": "ambience/night.ogg", "bus": BUS_AMBIENCE},
	"oasis": {"path": "ambience/oasis.ogg", "bus": BUS_AMBIENCE},
	"rain": {"path": "ambience/rain.ogg", "bus": BUS_AMBIENCE},
	"river": {"path": "ambience/river.ogg", "bus": BUS_AMBIENCE},
	"lava": {"path": "ambience/lava.ogg", "bus": BUS_AMBIENCE},
	"ash_theme": {"path": "music/ash_theme.ogg", "bus": BUS_MUSIC},
	"bloom_theme": {"path": "music/bloom_theme.ogg", "bus": BUS_MUSIC},
	"tribe_theme": {"path": "music/tribe_theme.ogg", "bus": BUS_MUSIC},
	"village_day": {"path": "ambience/village_day.ogg", "bus": BUS_AMBIENCE},
	"village_fire": {"path": "ambience/village_fire.ogg", "bus": BUS_AMBIENCE},
}
var _altitude := 0.0
var _night := 0.0
var _coast := 0.0
var _life := 0.0
var _village := 0.0
var _rain := 0.0
var _river := 0.0
var _lava := 0.0
var _muted := false
## M8 opening: multipliers on the music and the ambience (the opening is music-free and starts in near silence).
var music_duck := 1.0:
	set(v):
		music_duck = clampf(v, 0.0, 1.0)
		_update_targets()
var ambience_duck := 1.0:
	set(v):
		ambience_duck = clampf(v, 0.0, 1.0)
		_update_targets()


func _ready() -> void:
	_muted = _is_muted()
	if _muted:
		set_process(false)
		return
	_ensure_buses()
	for id: String in _layers:
		var layer: Dictionary = _layers[id]
		layer["gain"] = 0.0
		layer["target"] = 0.0
		var path: String = AUDIO + String(layer["path"])
		if not ResourceLoader.exists(path):
			push_warning("Soundscape: missing %s" % path)
			continue
		var stream := load(path) as AudioStreamOggVorbis
		if stream == null:
			continue
		stream.loop = true
		var player := AudioStreamPlayer.new()
		player.name = id.to_pascal_case()
		player.stream = stream
		player.bus = layer["bus"]
		player.volume_db = SILENT_DB
		player.stream_paused = true
		add_child(player)
		# Start at a random point so the ambience layers never line up into an obvious pattern.
		player.play(randf() * stream.get_length())
		player.stream_paused = true
		layer["player"] = player
	_update_targets()
	for id: String in _layers:  # no fade-in from silence on the first frame
		_layers[id]["gain"] = _layers[id]["target"]
	_apply(0.0)


func set_altitude(t: float) -> void:
	_altitude = clampf(t, 0.0, 1.0)
	_update_targets()


func set_night(t: float) -> void:
	_night = clampf(t, 0.0, 1.0)
	_update_targets()


func set_coast(t: float) -> void:
	_coast = clampf(t, 0.0, 1.0)
	_update_targets()


func set_life(t: float) -> void:
	_life = clampf(t, 0.0, 1.0)
	_update_targets()


## How close the camera is to the village (0..1): village life by day, the fire at night, the tribe theme.
func set_village(t: float) -> void:
	_village = clampf(t, 0.0, 1.0)
	_update_targets()


func set_rain(t: float) -> void:
	_rain = clampf(t, 0.0, 1.0)
	_update_targets()


func set_river(t: float) -> void:
	_river = clampf(t, 0.0, 1.0)
	_update_targets()


func set_lava(t: float) -> void:
	_lava = clampf(t, 0.0, 1.0)
	_update_targets()


func is_muted() -> bool:
	return _muted


func _process(delta: float) -> void:
	_apply(delta)


func _update_targets() -> void:
	if _muted:
		return
	var near_ground := 1.0 - smoothstep(0.1, 0.65, _altitude)  # ground-level layers fade out going up
	var space := smoothstep(0.3, 0.95, _altitude)
	var day := 1.0 - _night
	# The ash wind thins out where there is life and under the night insects.
	# Rain brings a little wind of its own, even over lush ground.
	_set_target("wind_ash", near_ground * ((1.0 - 0.75 * _life) * (1.0 - 0.4 * _night) + 0.25 * _rain))
	_set_target("wind_orbit", space)
	# The sea stays faintly audible from a bit higher than the other ground layers.
	_set_target("surf", _coast * (1.0 - smoothstep(0.2, 0.8, _altitude)) * 0.9)
	_set_target("night", _night * near_ground)
	_set_target("oasis", _life * (0.35 + 0.65 * day) * near_ground * (1.0 - 0.6 * _rain))  # birds shelter
	# Rain is heard from a little higher up (it falls from the clouds); water and lava only near the ground.
	_set_target("rain", _rain * (1.0 - smoothstep(0.15, 0.75, _altitude)) * 0.9)
	_set_target("river", _river * near_ground)
	_set_target("lava", _lava * near_ground)
	# Music: equal-power blend from ash to bloom as life rises, a touch quieter close to the ground.
	var bloom := smoothstep(0.15, 0.85, _life)
	var music := lerpf(0.8, 1.0, _altitude)
	# Near the village its own theme takes over the music.
	var home := smoothstep(0.2, 0.8, _village)
	_set_target("ash_theme", cos(bloom * PI * 0.5) * music * (1.0 - home))
	_set_target("bloom_theme", sin(bloom * PI * 0.5) * music * (1.0 - home))
	_set_target("tribe_theme", home * music * 0.9)
	var dusk := smoothstep(0.25, 0.7, _night)
	_set_target("village_day", _village * near_ground * (1.0 - dusk) * (1.0 - 0.5 * _rain))
	_set_target("village_fire", _village * near_ground * dusk * (1.0 - 0.6 * _rain))


func _set_target(id: String, value: float) -> void:
	var duck := music_duck if _layers[id]["bus"] == BUS_MUSIC else ambience_duck  # M8 opening
	_layers[id]["target"] = clampf(value * duck, 0.0, 1.0)


func _apply(delta: float) -> void:
	for id: String in _layers:
		var layer: Dictionary = _layers[id]
		var player := layer.get("player") as AudioStreamPlayer
		if player == null:
			continue
		var tau := music_tau if layer["bus"] == BUS_MUSIC else ambience_tau
		var k := 1.0 if delta <= 0.0 else 1.0 - exp(-delta / tau)
		var gain: float = layer["gain"]
		gain += (float(layer["target"]) - gain) * k
		layer["gain"] = gain
		var audible := gain > 0.002
		# A paused player keeps its position, so a layer fading back in picks up where it left off.
		if player.stream_paused == audible:
			player.stream_paused = not audible
		if audible:
			var base := music_db if layer["bus"] == BUS_MUSIC else ambience_db
			player.volume_db = maxf(base + linear_to_db(gain), SILENT_DB)


func _is_muted() -> bool:
	if "--mute" in OS.get_cmdline_user_args() or "--mute" in OS.get_cmdline_args():
		return true
	var shot := get_node_or_null("/root/Shot")
	return shot != null and shot.has_method("active") and shot.active()


func _ensure_buses() -> void:
	for bus_name: StringName in [BUS_MUSIC, BUS_AMBIENCE]:
		if AudioServer.get_bus_index(bus_name) != -1:
			continue
		AudioServer.add_bus()
		var idx := AudioServer.bus_count - 1
		AudioServer.set_bus_name(idx, bus_name)
		AudioServer.set_bus_send(idx, &"Master")
		if bus_name == BUS_AMBIENCE:
			var reverb := AudioEffectReverb.new()
			reverb.room_size = 0.55
			reverb.damping = 0.65
			reverb.wet = 0.12
			AudioServer.add_bus_effect(idx, reverb)
