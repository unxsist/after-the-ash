extends SceneTree
# props wave 2b: lift the flower atlas's blooms (value and colour) so a heap reads as flowers from the plaza camera.
# A level pass on the GPT sheet (props_r2_basket_flowers), not drawing: rects and alpha are unchanged.
func _init() -> void:
	var args := OS.get_cmdline_user_args()
	var img := Image.load_from_file(args[0])
	img.convert(Image.FORMAT_RGBA8)
	for y in img.get_height():
		for x in img.get_width():
			var c := img.get_pixel(x, y)
			if c.a < 0.02:
				continue
			var h := c.h * 360.0
			var green := h > 55.0 and h < 175.0 and c.s > 0.12
			if green:
				# leaves: a touch lighter, a little less saturated, so the blooms lead
				c = Color.from_hsv(c.h, c.s * 0.9, minf(c.v * 1.1 + 0.02, 1.0), c.a)
			else:
				# blooms: a clear lift in value and colour (dusty rose to rose, tansy to ochre-gold, umbels to cream)
				var v := 1.0 - pow(1.0 - c.v, 1.6)
				var hh := c.h
				# the roses: from coral (it sank into the terracotta plaza and the orange lanterns) toward a clear rose pink
				if h < 28.0 or h > 300.0:
					var hd := h if h < 180.0 else h - 360.0
					hh = fposmod(lerpf(hd, -18.0, 0.75), 360.0) / 360.0
				c = Color.from_hsv(hh, minf(c.s * 1.15, 0.8), v, c.a)
			img.set_pixel(x, y, c)
	img.save_png(args[1])
	print("flowers lifted: ", args[1])
	quit()
