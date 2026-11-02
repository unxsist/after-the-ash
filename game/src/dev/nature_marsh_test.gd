extends Node
## Dev (M7 nature): Scatter's marsh rule without the dynamics part. A PlanetData whose cover state
## reports marsh in a disc beside the first oasis; counts reeds and willows there with and without it.
##   godot --rendering-driver vulkan res://scenes/dev/nature_marsh_test.tscn   (no 3D; world generation
##   needs the GPU device)

class MarshData extends PlanetData:
	var marsh_center := Vector3.UP
	var marsh_cos := 1.0
	var on := false

	func cover_at(dir: Vector3) -> Color:
		return Color(1, 0, 0, 0) if on and dir.normalized().dot(marsh_center) > marsh_cos else Color(0, 0, 0, 0)

var _data: MarshData


func _ready() -> void:
	_data = MarshData.new()
	_data.seed = 7.0
	_data.generated.connect(_run)
	_data.generate()


func _run() -> void:
	var o := _data.oases[0]
	var c := Vector3(o.x, o.y, o.z).normalized()
	# a marsh 40 m across, 25 m from the oasis centre, on land
	var side := c.cross(Vector3.UP).normalized()
	_data.marsh_center = (c + side * (25.0 / _data.radius)).normalized()
	_data.marsh_cos = cos(20.0 / _data.radius)
	for on in [false, true]:
		_data.on = on
		var sc := Scatter.new()
		sc._marsh_at_setup = true
		add_child(sc)
		sc.setup(_data)
		var counts := {}
		for key in sc._tiles:
			for slot in sc._tiles[key].slots:
				if slot == null or not slot.kind.id in ["bloom_reeds", "bloom_willow"]:
					continue
				for ch in slot.chunks:
					if ch == null:
						continue
					for i in ch.cand.size():
						var p := Vector3(ch.buf[i * 16 + 3], ch.buf[i * 16 + 7], ch.buf[i * 16 + 11]).normalized()
						if p.dot(_data.marsh_center) > _data.marsh_cos:
							counts[slot.kind.id] = counts.get(slot.kind.id, 0) + 1
		print("nature_marsh_test: marsh %s -> in the disc: %s" % ["on" if on else "off", counts])
		sc.free()
	get_tree().quit()
