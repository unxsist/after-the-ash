// Butterflies over meadows: two hinged wings (butterflies.png, GPT image, a 2x2 atlas). They live around a home point
// (the instance's origin, Y along the planet's normal); this shader flies them on a wandering path, flapping and
// gliding, so they cost nothing on the CPU.
// INSTANCE_CUSTOM: x = phase, y = species cell (0..3), z = speed, w = how far it wanders (m).
// Wave 2b (judged in motion): each species beats at its own rate (5.5-10 a second, was 2.7 for all), the downstroke is
// the quicker 40% of the beat and lifts the body (the bob a butterfly's flight has), the wing twists as it beats (the
// leading edge leads), the body pitches nose-up with the stroke, the wings hinge either side of a flat body strip with
// a keel card under it (butterfly.glb, vertex colour R = 1), and the underside is the paler, duller side.
shader_type spatial;
render_mode cull_disabled;

#include "res://shaders/include/planet_light.gdshaderinc"

uniform sampler2D atlas : source_color, filter_linear_mipmap_anisotropic, repeat_disable;
uniform float presence = 1.0;
uniform float dev_clock = -1.0;  // dev: the harness flies them on its own clock (to follow one), else TIME
uniform float hinge = 0.022;  // half the body strip's width (art/blender/fauna/small.py HINGE)

// per species cell: swallowtail, common blue, brimstone, painted lady
const vec4 BEAT_HZ = vec4(5.5, 10.0, 7.0, 8.5);
const vec4 GLIDE_AT = vec4(0.35, 0.8, 0.55, 0.45);  // lower glides more (sin of a slow clock above this)
const vec4 UNDER_DULL = vec4(0.25, 0.75, 0.15, 0.55);  // how much duller and paler the underside is

varying vec3 v_world;
varying flat float v_cell;
varying vec3 v_top;  // the wing's top side, in view space

float pick(vec4 v, float c) {
	return c < 0.5 ? v.x : (c < 1.5 ? v.y : (c < 2.5 ? v.z : v.w));
}

vec3 path(float t, float roam) {
	return vec3(sin(t * 0.71) + 0.5 * sin(t * 1.93 + 1.3), 0.0, cos(t * 0.57 + 0.4) + 0.5 * cos(t * 1.61)) * roam
		+ vec3(0.0, 0.32 * sin(t * 1.37 + 2.1) + 0.11 * sin(t * 5.1), 0.0);
}

// The stroke: 1 = wings up, -1 = wings down; the downstroke takes the first 40% of the beat.
float stroke(float beats) {
	float f = fract(beats);
	return f < 0.4 ? cos(PI * f / 0.4) : -cos(PI * (f - 0.4) / 0.6);
}

void vertex() {
	float ph = INSTANCE_CUSTOM.x * 100.0;
	float clock = dev_clock >= 0.0 ? dev_clock : TIME;
	float t = clock * INSTANCE_CUSTOM.z + ph;
	float c = floor(INSTANCE_CUSTOM.y + 0.5);
	v_cell = c;
	float beats = clock * pick(BEAT_HZ, c) + ph * 0.37;
	// now and then a glide on wings held in a shallow V
	float glide = smoothstep(0.0, 0.25, sin(t * 0.83 + ph) - pick(GLIDE_AT, c));
	float w = stroke(beats);
	// the leading edge (nose side, -z) leads the trailing edge through the beat: the wing twists
	float w_edge = stroke(beats + 0.07 * clamp(-VERTEX.z * 2.0, -1.0, 1.0));
	float a = mix(0.5 + 0.95 * w_edge, 0.16 + 0.04 * w, glide);
	bool keel = COLOR.r > 0.5;
	float x = VERTEX.x;
	float sg = sign(x);
	float xs = max(abs(x) - hinge, 0.0);
	vec3 p = keel ? VERTEX : vec3(sg * (min(abs(x), hinge) + xs * cos(a)), xs * sin(a), VERTEX.z);
	vec3 n = keel ? NORMAL : (xs > 0.0 ? vec3(-sg * sin(a), cos(a), 0.0) : vec3(0.0, 1.0, 0.0));
	// the body pitches nose-up, more on the upstroke, and the downstroke lifts it
	float pitch = mix(0.22 + 0.12 * w, 0.1, glide);
	float cp = cos(pitch);
	float sp = sin(pitch);
	p = vec3(p.x, p.y * cp - p.z * sp, p.y * sp + p.z * cp);
	n = vec3(n.x, n.y * cp - n.z * sp, n.y * sp + n.z * cp);
	vec3 lift = vec3(0.0, -0.09 * w * (1.0 - glide), 0.0);
	// heading along the path
	vec3 d = path(t + 0.05, INSTANCE_CUSTOM.w) - path(t, INSTANCE_CUSTOM.w);
	float yaw = atan(-d.x, -d.z);
	float cy = cos(yaw);
	float sy = sin(yaw);
	p = vec3(p.x * cy + p.z * sy, p.y, -p.x * sy + p.z * cy);
	n = vec3(n.x * cy + n.z * sy, n.y, -n.x * sy + n.z * cy);
	VERTEX = p * presence + path(t, INSTANCE_CUSTOM.w) + lift;
	NORMAL = normalize(n);
	v_top = keel ? vec3(0.0) : (MODELVIEW_MATRIX * vec4(NORMAL, 0.0)).xyz;
	v_world = (MODEL_MATRIX * vec4(VERTEX, 1.0)).xyz;
}

void fragment() {
	float c = v_cell;
	vec2 uv = (UV + vec2(mod(c, 2.0), floor(c * 0.5))) * 0.5;
	vec4 t = texture(atlas, uv);
	if (t.a < 0.35) {
		discard;
	}
	vec3 col = t.rgb;
	if (dot(v_top, VIEW) < 0.0) {
		// the underside: paler and duller than the painted top
		float lum = dot(col, vec3(0.3, 0.59, 0.11));
		col = mix(col, vec3(lum * 1.12) * vec3(1.06, 1.0, 0.86), pick(UNDER_DULL, c));
	}
	ALBEDO = col;
	ROUGHNESS = 0.7;
	vec3 up = normalize(v_world);
	// wings are thin: light comes through, and they stay bright enough to catch the eye
	BACKLIGHT = col * 0.6;
	EMISSION = ALBEDO * sky_ambient(v_world, up) * 1.25;
}
