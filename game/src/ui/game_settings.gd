class_name GameSettings
extends RefCounted
## Player settings, stored in user://settings.cfg and applied at startup and whenever they change.

const PATH := "user://settings.cfg"

static var fullscreen := false
static var music := 0.8      ## 0..1
static var ambience := 0.9   ## 0..1
static var cloud_quality := 1  ## 0 low, 1 medium, 2 high

static var _loaded := false


static func load_settings() -> void:
	if _loaded:
		return
	_loaded = true
	var cfg := ConfigFile.new()
	if cfg.load(PATH) != OK:
		return
	fullscreen = cfg.get_value("video", "fullscreen", fullscreen)
	cloud_quality = cfg.get_value("video", "cloud_quality", cloud_quality)
	music = cfg.get_value("audio", "music", music)
	ambience = cfg.get_value("audio", "ambience", ambience)


static func save_settings() -> void:
	var cfg := ConfigFile.new()
	cfg.set_value("video", "fullscreen", fullscreen)
	cfg.set_value("video", "cloud_quality", cloud_quality)
	cfg.set_value("audio", "music", music)
	cfg.set_value("audio", "ambience", ambience)
	cfg.save(PATH)


static func cloud_steps() -> int:
	return [48, 96, 160][clampi(cloud_quality, 0, 2)]


## Applies window and audio settings (cloud quality is read by Main each frame).
static func apply() -> void:
	if not Shot.active():
		var mode := DisplayServer.WINDOW_MODE_FULLSCREEN if fullscreen else DisplayServer.WINDOW_MODE_WINDOWED
		if DisplayServer.window_get_mode() != mode:
			DisplayServer.window_set_mode(mode)
	_bus_volume(&"Music", music)
	_bus_volume(&"Ambience", ambience)


static func _bus_volume(bus: StringName, v: float) -> void:
	var i := AudioServer.get_bus_index(bus)
	if i >= 0:
		AudioServer.set_bus_volume_db(i, linear_to_db(maxf(v, 0.0001)))
		AudioServer.set_bus_mute(i, v <= 0.001)
