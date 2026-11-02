class_name Perf
extends Node
## Frame timing for hunting hitches (Milestone 6). Main calls `Perf.install(self)` once; the monitor
## then lives on the root (it survives quitting to the title) and measures every frame:
##   - the frame time (start of one frame's processing to the next), the engine's process and physics
##     times, and the renderer's CPU and GPU time for the window,
##   - the main-thread cost of every top-level system, without touching their code: tiny probe nodes sit
##     between the root's and Main's children, and nodes process in tree order, so the time between two
##     probes is what the node between them (and its subtree) spent in _process,
##   - explicit scopes inside systems: `var t := Time.get_ticks_usec()` ... `Perf.since(&"scatter.cells", t)`,
##     and events (`Perf.event("lod 12")`) that say what happened in a frame.
## F9 shows the overlay: the frame-time graph, the worst recent frames and the top costs per system.
## Frames over SPIKE_MS go to user://perf.log with their breakdown, so the numbers can come from any
## machine (the log starts with the GPU, window size and settings).

const SPIKE_MS := 25.0
const MAX_LINES := 6000
const HISTORY := 300
const LOG_PATH := "user://perf.log"
## Probes are named with this prefix (and skipped when attributing costs).
const PROBE := "_perf"

static var _monitor: Perf
## Explicit scopes and events of the frame in progress.
static var _scopes := {}
static var _events: PackedStringArray = []


## Starts measuring (idempotent). Probes go between the root's children and `main`'s children.
static func install(main: Node) -> void:
	if _monitor == null or not is_instance_valid(_monitor):
		_monitor = Perf.new()
		_monitor.name = "PerfMonitor"
		_monitor.add_to_group(&"persistent_ui")
		main.get_tree().root.add_child.call_deferred(_monitor)
	_monitor._watch.call_deferred(main)


## Adds `usec` to a named scope of this frame.
static func add(key: StringName, usec: int) -> void:
	_scopes[key] = _scopes.get(key, 0) + usec


## Adds the time since `t0` (Time.get_ticks_usec()) to a named scope; returns now, for chaining.
static func since(key: StringName, t0: int) -> int:
	var now := Time.get_ticks_usec()
	_scopes[key] = _scopes.get(key, 0) + now - t0
	return now


## Notes something that happened this frame (shown with spikes: "readback", "lod 12", "cast rain").
static func event(text: String) -> void:
	if _events.size() < 24:
		_events.append(text)


## The last `n` frame records (newest last): {t, frame, process, physics, render_cpu, gpu, sys, scopes, events}.
static func recent(n := HISTORY) -> Array:
	if _monitor == null or not is_instance_valid(_monitor):
		return []
	var h: Array = _monitor._history
	return h.slice(maxi(h.size() - n, 0))


static func monitor() -> Perf:
	return _monitor if _monitor and is_instance_valid(_monitor) else null


# --- The monitor ----------------------------------------------------------------------------------

## Spike lines written so far, and every frame since start (for runs).
var spikes := 0
var frames := 0
## Every frame record is also kept here while `recording` (perf runs).
var recording := false
var recorded: Array = []

var _history: Array = []
var _frame_start := 0
var _end: _End
var _parents: Array = []
var _probes := {}  # parent -> Array[_Probe], in order
var _dirty := {}  # parent -> true when its children changed
var _log: FileAccess
var _overlay: _Overlay
var _layer: CanvasLayer
var _vp_rid: RID


func _ready() -> void:
	process_mode = Node.PROCESS_MODE_ALWAYS
	process_priority = -1000000
	_end = _End.new()
	_end.name = PROBE + "End"
	_end.process_priority = 1000000
	_end.process_mode = Node.PROCESS_MODE_ALWAYS
	add_child(_end)
	_vp_rid = get_viewport().get_viewport_rid()
	RenderingServer.viewport_set_measure_render_time(_vp_rid, true)
	_watch(get_tree().root)
	_open_log()


func _open_log() -> void:
	_log = FileAccess.open(LOG_PATH, FileAccess.READ_WRITE if FileAccess.file_exists(LOG_PATH) else FileAccess.WRITE)
	if _log == null:
		return
	_log.seek_end()
	# Keep the log small: start over past 4 MB.
	if _log.get_length() > 4 * 1024 * 1024:
		_log = FileAccess.open(LOG_PATH, FileAccess.WRITE)
	var win := DisplayServer.window_get_size()
	_log.store_line("")
	_log.store_line("=== %s  %s %s  %s (%s)  window %dx%d  scale %.2f  quality %d  vsync %s  threads %d" % [
		Time.get_datetime_string_from_system(), OS.get_name(), OS.get_version(),
		RenderingServer.get_video_adapter_name(), RenderingServer.get_current_rendering_driver_name(),
		win.x, win.y, get_viewport().scaling_3d_scale, GameSettings.quality, GameSettings.vsync,
		OS.get_processor_count()])
	_log.store_line("frame ms | process physics render_cpu gpu | systems (ms) | scopes (ms) | events")
	_log.flush()


## Keeps probes between the children of `parent`.
func _watch(parent: Node) -> void:
	if parent == null or not is_instance_valid(parent) or parent in _parents:
		return
	_parents.append(parent)
	_probes[parent] = []
	parent.child_entered_tree.connect(func(n: Node) -> void: _mark(parent, n))
	parent.child_exiting_tree.connect(func(n: Node) -> void: _mark(parent, n))
	_dirty[parent] = true


func _mark(parent: Node, n: Node) -> void:
	if not String(n.name).begins_with(PROBE):
		_dirty[parent] = true


## Lays probes out again: P C1 P C2 P ... Cn P (each probe stamps the time it processes).
func _rebuild(parent) -> void:
	_dirty.erase(parent)
	if not is_instance_valid(parent) or not parent.is_inside_tree():
		_parents.erase(parent)
		_probes.erase(parent)
		return
	var old: Array = _probes.get(parent, [])
	for p in old:
		if is_instance_valid(p) and not p.is_queued_for_deletion():
			p.get_parent().remove_child(p)
			p.free()
	var probes: Array = []
	var kids: Array[Node] = []
	for c in parent.get_children():
		if not String(c.name).begins_with(PROBE) and c != self:
			kids.append(c)
	var first := _Probe.new()
	first.name = PROBE + "0"
	parent.add_child(first)
	parent.move_child(first, kids[0].get_index() if not kids.is_empty() else -1)
	probes.append(first)
	for c in kids:
		var p := _Probe.new()
		p.name = PROBE + "_" + String(c.name).validate_node_name()
		p.target = c
		c.add_sibling(p)
		probes.append(p)
	_probes[parent] = probes


func _process(_delta: float) -> void:
	var now := Time.get_ticks_usec()
	if _frame_start > 0:
		_close_frame(now)
	for parent in _dirty.keys():
		if is_instance_valid(parent):
			_rebuild(parent)
		else:
			_dirty.erase(parent)
			_probes.erase(parent)
			_parents.erase(parent)
	_frame_start = Time.get_ticks_usec()


## Builds the record of the frame that started at _frame_start and ends now.
func _close_frame(now: int) -> void:
	frames += 1
	var sys := {}
	for parent in _probes.keys():
		if not is_instance_valid(parent):
			_probes.erase(parent)
			_parents.erase(parent)
			continue
		var probes: Array = _probes[parent]
		var prev := -1
		for p in probes:
			if not is_instance_valid(p):
				continue
			var t: int = p.stamp
			if t < _frame_start:
				prev = -1  # didn't run this frame (paused)
				continue
			if prev >= 0 and p.target and is_instance_valid(p.target):
				var dt := t - prev
				var label := _label(p.target)
				var inner: Array = _probes.get(p.target, [])
				if not inner.is_empty() and is_instance_valid(inner[0]) and inner[0].stamp >= prev:
					# A watched parent (Main): its own _process runs before its first child probe; the
					# rest of the span is its children, measured on their own.
					sys[label + " (all)"] = dt
					dt = inner[0].stamp - prev
				if dt > 30:
					sys[label] = sys.get(label, 0) + dt
			prev = t
	var process_us := (_end.stamp - _frame_start) if _end.stamp >= _frame_start else 0
	var rec := {
		t = Time.get_ticks_msec() / 1000.0,
		frame = (now - _frame_start) / 1000.0,
		process = process_us / 1000.0,
		physics = Performance.get_monitor(Performance.TIME_PHYSICS_PROCESS) * 1000.0,
		render_cpu = RenderingServer.viewport_get_measured_render_time_cpu(_vp_rid) + RenderingServer.get_frame_setup_time_cpu(),
		gpu = RenderingServer.viewport_get_measured_render_time_gpu(_vp_rid),
		sys = sys,
		scopes = _scopes,
		events = _events,
	}
	_scopes = {}
	_events = PackedStringArray()
	_history.append(rec)
	if _history.size() > HISTORY:
		_history.pop_front()
	if recording:
		recorded.append(rec)
	if rec.frame > SPIKE_MS and frames > 3:
		_log_spike(rec)
	if _overlay and _overlay.visible:
		_overlay.queue_redraw()


func _label(n: Node) -> String:
	var s := String(n.name)
	if s.begins_with("@"):
		var sc: Script = n.get_script()
		if sc and sc.get_global_name() != &"":
			return String(sc.get_global_name())
		return n.get_class()
	return s


func _log_spike(rec: Dictionary) -> void:
	spikes += 1
	if _log == null:
		return
	# A machine that is slow all the time would log every frame: keep the first MAX_LINES per session.
	if spikes > MAX_LINES:
		if spikes == MAX_LINES + 1:
			_log.store_line("... more than %d spikes this session; the rest are not logged" % MAX_LINES)
			_log.flush()
		return
	_log.store_line("%7.1f  %6.1f | %5.1f %5.1f %5.1f %5.1f | %s | %s | %s" % [rec.t, rec.frame, rec.process, rec.physics,
		rec.render_cpu, rec.gpu, _top(rec.sys, 6), _top(rec.scopes, 8), ", ".join(rec.events)])
	if spikes % 8 == 0:
		_log.flush()


## "Scatter 4.2, Tribe 1.1" for the biggest entries (usec values) of a dictionary.
static func _top(d: Dictionary, n: int) -> String:
	var items: Array = []
	for k in d:
		items.append([d[k], k])
	items.sort_custom(func(a: Array, b: Array) -> bool: return a[0] > b[0])
	var parts: PackedStringArray = []
	for i in mini(n, items.size()):
		if items[i][0] < 100:
			break
		parts.append("%s %.1f" % [items[i][1], items[i][0] / 1000.0])
	return ", ".join(parts)


func _input(event: InputEvent) -> void:
	var k := event as InputEventKey
	if k and k.pressed and not k.echo and k.physical_keycode == KEY_F9:
		_toggle_overlay()
		get_viewport().set_input_as_handled()


func _toggle_overlay() -> void:
	if _overlay == null:
		_layer = CanvasLayer.new()
		_layer.layer = 120
		add_child(_layer)
		_overlay = _Overlay.new()
		_overlay.monitor = self
		_layer.add_child(_overlay)
		_overlay.visible = false
	_overlay.visible = not _overlay.visible
	_overlay.queue_redraw()


func _exit_tree() -> void:
	if _log:
		_log.flush()


## Stamps the time it runs; the node after it in the tree is `target`'s successor.
class _Probe extends Node:
	var stamp := 0
	var target: Node

	func _init() -> void:
		process_mode = Node.PROCESS_MODE_ALWAYS

	func _process(_d: float) -> void:
		stamp = Time.get_ticks_usec()


## The last node to process each frame.
class _End extends Node:
	var stamp := 0

	func _process(_d: float) -> void:
		stamp = Time.get_ticks_usec()


## F9: the frame-time graph (green under 16.7 ms, amber under SPIKE_MS, red above), the worst frames
## of the last few seconds with what ran in them, and the systems that cost the most on average.
class _Overlay extends Control:
	var monitor: Perf

	func _init() -> void:
		mouse_filter = Control.MOUSE_FILTER_IGNORE
		position = Vector2(16, 16)
		size = Vector2(760, 470)

	func _draw() -> void:
		var h: Array = monitor._history
		var font := ThemeDB.fallback_font
		draw_rect(Rect2(Vector2.ZERO, size), Color(0, 0, 0, 0.72))
		var gx := 10.0
		var gy := 10.0
		var gw := size.x - 20.0
		var gh := 150.0
		var scale := gh / 50.0  # 50 ms full height
		for ms: float in [16.7, 33.3]:
			var y: float = gy + gh - ms * scale
			draw_line(Vector2(gx, y), Vector2(gx + gw, y), Color(1, 1, 1, 0.25))
			draw_string(font, Vector2(gx + gw - 60, y - 2), "%.0f ms" % ms, HORIZONTAL_ALIGNMENT_LEFT, -1, 12, Color(1, 1, 1, 0.5))
		var bw := gw / HISTORY
		for i in h.size():
			var r: Dictionary = h[i]
			var f: float = r.frame
			var col := Color(0.4, 0.9, 0.4) if f < 16.8 else (Color(1.0, 0.75, 0.3) if f < SPIKE_MS else Color(1.0, 0.3, 0.25))
			var bh := minf(f * scale, gh)
			draw_rect(Rect2(gx + i * bw, gy + gh - bh, maxf(bw - 0.5, 1.0), bh), col)
			var p: float = r.process
			draw_rect(Rect2(gx + i * bw, gy + gh - minf(p * scale, gh), maxf(bw - 0.5, 1.0), 1.5), Color(0.5, 0.7, 1.0))
		var y0 := gy + gh + 22.0
		var n := h.size()
		var last: Array = h.slice(maxi(n - 300, 0))
		var sum := 0.0
		var worst: Array = []
		var sys := {}
		var scopes := {}
		for r in last:
			sum += r.frame
			worst.append(r)
			for k in r.sys:
				sys[k] = sys.get(k, 0) + r.sys[k]
			for k in r.scopes:
				scopes[k] = scopes.get(k, 0) + r.scopes[k]
		worst.sort_custom(func(a: Dictionary, b: Dictionary) -> bool: return a.frame > b.frame)
		var avg := sum / maxf(last.size(), 1)
		var cur: Dictionary = h[n - 1] if n > 0 else {}
		var line := "frame %.1f ms avg (%.0f fps)   process %.1f   render cpu %.1f   gpu %.1f   spikes logged %d   (F9)" % [
			avg, 1000.0 / maxf(avg, 0.01), cur.get("process", 0.0), cur.get("render_cpu", 0.0), cur.get("gpu", 0.0), monitor.spikes]
		draw_string(font, Vector2(gx, y0), line, HORIZONTAL_ALIGNMENT_LEFT, -1, 14, Color.WHITE)
		y0 += 22.0
		draw_string(font, Vector2(gx, y0), "Worst frames (last %d):" % last.size(), HORIZONTAL_ALIGNMENT_LEFT, -1, 13, Color(1, 0.85, 0.5))
		for i in mini(5, worst.size()):
			y0 += 17.0
			var r: Dictionary = worst[i]
			var txt := "%6.1f ms  proc %5.1f  %s | %s %s" % [r.frame, r.process, Perf._top(r.sys, 3), Perf._top(r.scopes, 3),
				(" [" + ", ".join(r.events) + "]") if not r.events.is_empty() else ""]
			draw_string(font, Vector2(gx, y0), txt.left(130), HORIZONTAL_ALIGNMENT_LEFT, -1, 12, Color(1, 1, 1, 0.9))
		y0 += 24.0
		draw_string(font, Vector2(gx, y0), "Top systems (mean ms per frame):", HORIZONTAL_ALIGNMENT_LEFT, -1, 13, Color(1, 0.85, 0.5))
		var cnt := maxf(last.size(), 1)
		var avg_sys := {}
		for k in sys:
			avg_sys[k] = sys[k] / cnt
		var avg_scopes := {}
		for k in scopes:
			avg_scopes[k] = scopes[k] / cnt
		y0 += 17.0
		draw_string(font, Vector2(gx, y0), Perf._top_fine(avg_sys, 8), HORIZONTAL_ALIGNMENT_LEFT, gw, 12, Color.WHITE)
		y0 += 17.0
		draw_string(font, Vector2(gx, y0), Perf._top_fine(avg_scopes, 8), HORIZONTAL_ALIGNMENT_LEFT, gw, 12, Color(0.75, 0.85, 1.0))


## Like _top, for averages (two decimals, no floor).
static func _top_fine(d: Dictionary, n: int) -> String:
	var items: Array = []
	for k in d:
		items.append([d[k], k])
	items.sort_custom(func(a: Array, b: Array) -> bool: return a[0] > b[0])
	var parts: PackedStringArray = []
	for i in mini(n, items.size()):
		parts.append("%s %.2f" % [items[i][1], items[i][0] / 1000.0])
	return ", ".join(parts)
