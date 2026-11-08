// Flocking birds (premium wave 2): a lofted body under jointed card wings (art/blender/fauna/bird.py), cut to each species'
// feathered silhouette by birds_top.png (GPT image, a 2x2 atlas of top views: tern, swallow / egret, kestrel).
// The wing is a chain of three joints the shader turns every frame: the shoulder (|x| 0.045), the elbow (0.22) and the wrist
// (0.36), each later in the beat than the one inside it, so the wave runs out to the tip. The downstroke is the faster half;
// on the upstroke the hand sweeps back and in (the wing folds), and in a glide the wings hold a shallow V.
// Vertex colour R = 1 on the body loft, A = how far out along the wing.
// INSTANCE_CUSTOM: x = flap phase, y = flap speed (beats per second), z = glide (0 = flapping, 1 = wings held out), w = species cell (0..3).
// From below the plumage turns pale, as a bird's underside does.
shader_type spatial;
render_mode cull_disabled;

#include "res://shaders/include/planet_light.gdshaderinc"

uniform sampler2D atlas : source_color, filter_linear_mipmap_anisotropic, repeat_disable;
// per species (tern, swallow, egret, kestrel): how deep the beat is, and how far the hand folds back on the upstroke
uniform vec4 beat_amp = vec4(1.0, 0.85, 0.9, 1.0);
uniform vec4 fold_amp = vec4(0.38, 0.6, 0.22, 0.42);

varying vec3 v_world;
varying flat float v_cell;
varying float v_dist;
varying vec3 v_top;  // the card's upper side in world space, bent with the wing
varying float v_belly;  // the body loft: 1 on its belly, 0 on its back; -1 on the cards

vec3 turn_up(vec3 p, float px, float a) {
	// about the line along the body through (px, 0): lifts the wing (x out, y up)
	vec2 d = vec2(p.x - px, p.y);
	float c = cos(a);
	float s = sin(a);
	return vec3(px + c * d.x - s * d.y, s * d.x + c * d.y, p.z);
}

vec3 sweep_back(vec3 p, float px, float pz, float a) {
	// about the vertical through the wrist: the hand swings back (+z, the nose is -z)
	vec2 d = vec2(p.x - px, p.z - pz);
	float c = cos(a);
	float s = sin(a);
	return vec3(px + c * d.x - s * d.y, p.y, pz + s * d.x + c * d.y);
}

void vertex() {
	v_cell = INSTANCE_CUSTOM.w;
	int sp = clamp(int(INSTANCE_CUSTOM.w + 0.5), 0, 3);
	float amp = beat_amp[sp];
	float fold_k = fold_amp[sp];
	float g = clamp(INSTANCE_CUSTOM.z, 0.0, 1.0);
	float t = TIME * INSTANCE_CUSTOM.y * 6.283 + INSTANCE_CUSTOM.x * 6.283;
	float ts = t + 0.3 * sin(t);  // (the stroke's clock: through the downstroke faster than the upstroke)
	float sh = mix(amp * (0.62 * sin(ts) + 0.1), 0.08, g);
	float el = mix(amp * 0.34 * sin(ts - 0.75), 0.03, g);
	float wr = mix(amp * 0.42 * sin(ts - 1.35), -0.07, g);
	float fold = (1.0 - g) * fold_k * smoothstep(-0.1, 0.85, cos(ts - 0.4));
	vec3 p = VERTEX;
	float sx = p.x < 0.0 ? -1.0 : 1.0;
	float lift = 0.0;
	if (COLOR.r < 0.5) {
		p.x = abs(p.x);
		// (behind the wing's trailing edge, near the middle, is the tail: it doesn't flap)
		float wing = 1.0 - smoothstep(0.06, 0.2, p.z) * (1.0 - smoothstep(0.2, 0.32, p.x));
		float w_s = smoothstep(0.03, 0.06, p.x) * wing;
		float w_e = smoothstep(0.19, 0.25, p.x) * wing;
		float w_h = smoothstep(0.33, 0.39, p.x) * wing;
		// the tail spreads a little in the glide and dips with the stroke; it doesn't flap
		float tail = smoothstep(0.08, 0.3, p.z) * (1.0 - wing);
		p = sweep_back(p, 0.36, -0.08, fold * w_h);
		p.x -= fold * 0.06 * w_e;
		p = turn_up(p, 0.36, wr * w_h);
		p = turn_up(p, 0.22, el * w_e);
		p = turn_up(p, 0.045, sh * w_s);
		lift = sh * w_s + el * w_e + wr * w_h;
		p.y += tail * (0.012 * sin(ts) - 0.01 * g);
		p.x *= sx;
	}
	// the body rides up on the downstroke
	p.y -= 0.014 * cos(ts) * (1.0 - g);
	v_belly = COLOR.r > 0.5 ? smoothstep(0.004, -0.012, VERTEX.y) : -1.0;
	VERTEX = p;
	v_top = normalize((MODEL_MATRIX * vec4(-sin(lift) * sx, cos(lift), 0.0, 0.0)).xyz);
	vec2 nr = vec2(cos(lift), sin(lift));
	NORMAL = normalize(vec3(sx * (NORMAL.x * sx * nr.x - NORMAL.y * nr.y), NORMAL.x * sx * nr.y + NORMAL.y * nr.x, NORMAL.z));
	v_world = (MODEL_MATRIX * vec4(VERTEX, 1.0)).xyz;
	v_dist = length(v_world - CAMERA_POSITION_WORLD);
}

void fragment() {
	float c = floor(v_cell + 0.5);
	vec2 uv = (UV + vec2(mod(c, 2.0), floor(c * 0.5))) * 0.5;
	vec4 t = texture(atlas, uv);
	// far away the silhouette must not thin to nothing
	if (t.a < mix(0.45, 0.2, smoothstep(30.0, 120.0, v_dist))) {
		discard;
	}
	vec3 col = t.rgb;
	vec3 up = normalize(v_world);
	// the underside (wings seen from below, the belly): paler, as a bird's is. Which side of a card the camera sees comes from the bent card's own
	// upper side (the imported winding and the back-face flip disagreed: the swallow's upper wings came out pale)
	float seen_from_above = dot(normalize(CAMERA_POSITION_WORLD - v_world), v_top);
	float under = v_belly >= 0.0 ? v_belly : smoothstep(0.04, -0.04, seen_from_above);
	if (v_belly < 0.0) {
		NORMAL = normalize((VIEW_MATRIX * vec4(v_top * (seen_from_above < 0.0 ? -1.0 : 1.0), 0.0)).xyz);
	}
	float l = dot(col, vec3(0.3, 0.59, 0.11));
	col = mix(col, vec3(0.92, 0.9, 0.84) * (0.6 + 0.5 * l), 0.62 * under);
	ALBEDO = col;
	ROUGHNESS = 0.75;
	EMISSION = ALBEDO * sky_ambient(v_world, up) * 1.05;
	BACKLIGHT = ALBEDO * 0.35;
}
