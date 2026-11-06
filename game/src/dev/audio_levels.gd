extends Node
## Dev: peak and RMS of sound files, decoded offline, so levels can be balanced on a machine nobody listens on.
## Run headless: godot_console --headless res://scenes/dev/audio_levels.tscn [-- --files=a.ogg,b.ogg --db=-3,0]
## Without --files it reports the opening's sounds with the dB they play at, and a sample of the echo's voice clips.

const WINDOW := 0.4  # seconds, for the loudest stretch


func _ready() -> void:
	print("%-44s %6s %7s %7s %8s %6s" % ["file", "secs", "peak", "rms", "loud0.4s", "gain"])
	if Shot.args.has("files"):
		var dbs := String(Shot.arg("db", "")).split(",", false)
		var files := String(Shot.arg("files")).split(",", false)
		for i in files.size():
			_report(files[i], float(dbs[i]) if i < dbs.size() else 0.0)
	else:
		for s in Opening.SOUNDS:
			_report("res://assets/audio/sfx/%s.ogg" % s[1], float(s[2]))
		var voices: Dictionary = JSON.parse_string(FileAccess.get_file_as_string("res://assets/audio/voices/voices.json"))
		var echo: Variant = voices.get("echo_voice", {})
		var n := 0
		if echo is Dictionary:
			for key: String in ["opening.1", "opening.2", "opening.3", "arrival.1"]:
				var v: Variant = echo.get(key)
				var f := String(v.get("file", v.get("path", ""))) if v is Dictionary else String(v) if v is String else ""
				if f != "":
					if not f.begins_with("res://"):
						f = "res://assets/audio/voices/" + f
					_report(f, 0.0)
					n += 1
		if n == 0:
			var d := DirAccess.open("res://assets/audio/voices/echo_voice")
			if d:
				for f in d.get_files().slice(0, 12):
					if f.ends_with(".ogg") or f.ends_with(".mp3"):
						_report("res://assets/audio/voices/echo_voice/" + f, 0.0)
	get_tree().quit()


func _report(path: String, gain_db: float) -> void:
	if not ResourceLoader.exists(path):
		print("%-44s missing" % path)
		return
	var stream := load(path) as AudioStream
	var pb := stream.instantiate_playback()
	pb.start(0.0)
	var peak := 0.0
	var sum := 0.0
	var count := 0
	var rate := 44100
	var win := int(WINDOW * rate)
	var win_sum := 0.0
	var win_n := 0
	var loud := 0.0
	while pb.is_playing() and count < rate * 300:
		var chunk := pb.mix_audio(1.0, 4096)
		if chunk.is_empty():
			break
		for f in chunk:
			var v := maxf(absf(f.x), absf(f.y))
			peak = maxf(peak, v)
			var e := (f.x * f.x + f.y * f.y) * 0.5
			sum += e
			win_sum += e
			win_n += 1
			if win_n >= win:
				loud = maxf(loud, win_sum / win_n)
				win_sum = 0.0
				win_n = 0
		count += chunk.size()
	var rms := sqrt(sum / maxf(count, 1.0))
	print("%-44s %6.1f %7.1f %7.1f %8.1f %6.1f" % [path.get_file().get_basename(), float(count) / rate,
		linear_to_db(peak) + gain_db, linear_to_db(rms) + gain_db, linear_to_db(sqrt(loud)) + gain_db, gain_db])
