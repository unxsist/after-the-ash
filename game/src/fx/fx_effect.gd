class_name FxEffect
extends Node3D
## One running spell effect, built by SpellFx: particle emitters, lights and decals that fade in,
## run for `duration` seconds, fade out, and free themselves once their last particles are gone.
## A `duration` below 0 runs until stop() (the spring).

## Camera shake hint (0..1), emitted every frame while the effect shakes the ground, and once with 0
## when it stops. Volcano and uplift use it.
signal shake(strength: float)
## Emitted just before the node frees itself.
signal finished

var duration := 5.0
var fade_in := 0.5
var fade_out := 1.5
## Seconds since the effect started.
var age := 0.0
## Scales every emitter, light and fading material (the caller may change it while running).
var intensity := 1.0
## Seconds the particles need to die out after emission stops.
var linger := 2.0

var _emitters: Array[GPUParticles3D] = []
var _all: Array[GPUParticles3D] = []
var _base_ratio := {}  # emitter -> amount_ratio at full strength
var _rate := {}  # emitter -> extra multiplier from the effect's own timeline
var _fading: Array[ShaderMaterial] = []  # materials with an `intensity` uniform
var _ticks: Array[Callable] = []  # func(age: float, envelope: float, delta: float)
var _ended := false
var _shaking := false
var _paused := false
var _ff_left := 0.0
var _ff_step := 0.25


## Fades the effect out over `fade_out` seconds and frees it (for the spring, or to cut one short).
func stop() -> void:
	if duration < 0.0 or age < duration - fade_out:
		duration = age + fade_out


## True once emission has stopped (the effect is fading out its last particles).
func has_ended() -> bool:
	return _ended


## 0..1 strength of the effect at `t`: fade in, hold, fade out.
func envelope(t: float = age) -> float:
	var e := smoothstep(0.0, maxf(fade_in, 0.001), t)
	if duration >= 0.0:
		e *= 1.0 - smoothstep(duration - fade_out, duration, t)
	return e * intensity


## Adds a particle system. Managed emitters follow the envelope (amount_ratio times `ratio`);
## unmanaged ones (one-shot bursts, sub-emitters) run on their own.
func add_emitter(p: GPUParticles3D, ratio := 1.0, managed := true) -> GPUParticles3D:
	if p.get_parent() == null:
		add_child(p)
	_all.append(p)
	linger = maxf(linger, p.lifetime + 0.5)
	if managed:
		_emitters.append(p)
		_base_ratio[p] = ratio
		_rate[p] = 1.0
		p.amount_ratio = 0.0
		p.emitting = false
	return p


## Extra rate multiplier for an emitter (bursts, pulses), on top of the envelope.
func set_rate(p: GPUParticles3D, r: float) -> void:
	_rate[p] = r


func add_fading(m: ShaderMaterial) -> void:
	_fading.append(m)


## Calls `f(age, envelope, delta)` every frame until the effect frees itself (lights, decals, shake,
## custom timelines). The envelope is 0 once the effect has ended.
func on_tick(f: Callable) -> void:
	_ticks.append(f)


func emit_shake(strength: float) -> void:
	_shaking = strength > 0.0
	shake.emit(strength)


## Runs the effect `seconds` ahead (screenshots), `step` seconds per rendered frame, with its
## particles otherwise frozen. `fast_forwarding` is true until it's done.
var _manual := false


func fast_forward(seconds: float, step := 0.25) -> void:
	_ff_left = seconds
	_ff_step = step
	set_paused(true)


func fast_forwarding() -> bool:
	return _ff_left > 0.0


func _ready() -> void:
	_tick(0.0)
	# In screenshots every rendered frame is slow; particle systems would only catch up a few of
	# their fixed steps per frame and crawl. Drive them by hand with the frame's delta instead.
	if Shot.slow_frames():
		_manual = true
		for p in _all:
			p.speed_scale = 0.0


func _process(delta: float) -> void:
	if _manual and _ff_left <= 0.0 and not _paused:
		_tick(delta)
		for p in _all:
			p.speed_scale = 0.0
			p.request_particles_process(delta)
		return
	if _ff_left > 0.0:
		var dt := minf(_ff_step, _ff_left)
		_ff_left -= dt
		_tick(dt)
		for p in _all:
			p.request_particles_process(dt)
	elif not _paused:
		_tick(delta)


## Freezes or resumes the effect and its particles (screenshots).
func set_paused(paused: bool) -> void:
	_paused = paused
	for p in _all:
		p.speed_scale = 0.0 if paused else 1.0


func _tick(delta: float) -> void:
	age += delta
	if not _ended and duration >= 0.0 and age >= duration:
		_ended = true
		for p in _emitters:
			p.emitting = false
		if _shaking:
			emit_shake(0.0)
	var env := 0.0 if _ended else envelope()
	if not _ended:
		for p in _emitters:
			var r: float = _base_ratio[p] * _rate[p] * env
			p.amount_ratio = clampf(r, 0.0, 1.0)
			if p.emitting != (r > 0.002):
				p.emitting = r > 0.002
	for m in _fading:
		m.set_shader_parameter("intensity", env)
	for f in _ticks:
		f.call(age, env, delta)
	if _ended and age >= duration + linger:
		finished.emit()
		queue_free()
