extends Node3D
## Dev: what a spell effect costs to create on the main thread, first time, after the last one was freed,
## and while another stays alive (godot --rendering-driver vulkan res://scenes/dev/perf_fx.tscn).
## ParticleProcessMaterial frees a generated shader when no material uses it any more, so an effect
## created after all of its kind were freed pays the shader again.

func _ready() -> void:
	var cam := Camera3D.new()
	add_child(cam)
	cam.position = Vector3(0, 405, 40)
	cam.look_at(Vector3(0, 400, 0))
	cam.make_current()
	await _frames(3)
	var pos := Vector3(0, 400, 0)
	var up := Vector3.UP
	for id in ["rain", "volcano"]:
		var a := await _make(id, pos, up, "first")
		a.queue_free()
		await _frames(3)
		var b := await _make(id, pos, up, "after the last was freed")
		var c := await _make(id, pos, up, "while another is alive")
		# The warm-up's way: free the effect but keep its materials (PerfWarmup._hold).
		PerfWarmup._hold(b)
		b.queue_free()
		c.queue_free()
		await _frames(3)
		var d := await _make(id, pos, up, "freed, materials kept")
		d.queue_free()
		await _frames(2)
	get_tree().quit()


func _make(id: String, pos: Vector3, up: Vector3, label: String) -> Node:
	var t0 := Time.get_ticks_usec()
	var fx: Node = SpellFx.rain(self, pos, up, 20.0, 5.0) if id == "rain" else SpellFx.volcano(self, pos, up, 5.0)
	var t1 := Time.get_ticks_usec()
	await RenderingServer.frame_post_draw
	var t2 := Time.get_ticks_usec()
	print("perf_fx: %-8s %-26s create %6.1f ms, next frame %6.1f ms" % [id, label, (t1 - t0) / 1000.0, (t2 - t1) / 1000.0])
	return fx


func _frames(n: int) -> void:
	for i in n:
		await get_tree().process_frame
