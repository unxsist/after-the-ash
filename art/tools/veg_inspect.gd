extends SceneTree
## Prints the meshes, surfaces, materials and vertex-colour ranges of imported models.
## godot --headless --path game --script ../art/tools/veg_inspect.gd -- res://assets/models/x.tscn ...

func _init() -> void:
	for path in OS.get_cmdline_user_args():
		var res = load(path)
		if res == null:
			print("FAILED ", path)
			continue
		var node: Node = res.instantiate() if res is PackedScene else null
		var mi := _first_mesh(node)
		if mi == null:
			print(path, ": no MeshInstance3D")
			continue
		var mesh := mi.mesh
		var tris := 0
		var line := "%s  node=%s  aabb=%s" % [path, mi.name, mesh.get_aabb()]
		print(line)
		for s in mesh.get_surface_count():
			var arr := mesh.surface_get_arrays(s)
			var idx: PackedInt32Array = arr[Mesh.ARRAY_INDEX]
			var n: int = (idx.size() if idx.size() > 0 else (arr[Mesh.ARRAY_VERTEX] as PackedVector3Array).size()) / 3
			tris += n
			var cols = arr[Mesh.ARRAY_COLOR]
			var crange := ""
			if cols != null and cols.size() > 0:
				var lo := Color(9, 9, 9, 9)
				var hi := Color(-9, -9, -9, -9)
				for c in cols:
					lo = Color(minf(lo.r, c.r), minf(lo.g, c.g), minf(lo.b, c.b), minf(lo.a, c.a))
					hi = Color(maxf(hi.r, c.r), maxf(hi.g, c.g), maxf(hi.b, c.b), maxf(hi.a, c.a))
				crange = " col %s..%s" % [lo, hi]
			var mat := mi.get_active_material(s)
			print("  surface %d: %d tris, mat=%s%s" % [s, n, mat.resource_path if mat else "none", crange])
		print("  total tris: ", tris)
		node.free()
	quit()


func _first_mesh(n: Node) -> MeshInstance3D:
	if n == null:
		return null
	if n is MeshInstance3D:
		return n
	for c in n.get_children():
		var m := _first_mesh(c)
		if m:
			return m
	return null
