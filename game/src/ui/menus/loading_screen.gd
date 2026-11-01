extends CanvasLayer
## LoadingScreen (autoload): covers the screen from the first frame until Main has built the world.
## Main calls set_progress(t, text) at each stage and finish() when ready. Owned by the menus part
## (the plan of milestone 5); this file starts as a stub.

func set_progress(t: float, text := "") -> void:
	print("[Loading] %d%% %s" % [int(t * 100.0), text])


func finish() -> void:
	pass
