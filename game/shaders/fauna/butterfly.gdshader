// Butterflies over meadows: two hinged wings (butterflies.png, GPT image, a 2x2 atlas). They live around a home point
// (the instance's origin, Y along the planet's normal); this shader flies them on a wandering path, flapping and
// gliding, so they cost nothing on the CPU.
// INSTANCE_CUSTOM: x = phase, y = species cell (0..3), z = speed, w = how far it wanders (m).
shader_type spatial;
render_mode cull_disabled;

#include "res://shaders/include/planet_light.gdshaderinc"

uniform sampler2D atlas : source_color, filter_linear_mipmap_anisotropic, repeat_disable;
uniform float presence = 1.0;

varying vec3 v_world;
varying flat float v_cell;

vec3 path(float t, float roam) {
	return vec3(sin(t * 0.71) + 0.5 * sin(t * 1.93 + 1.3), 0.0, cos(t * 0.57 + 0.4) + 0.5 * cos(t * 1.61)) * roam
		+ vec3(0.0, 0.32 * sin(t * 1.37 + 2.1) + 0.11 * sin(t * 5.1), 0.0);
}

void vertex() {
	float ph = INSTANCE_CUSTOM.x * 100.0;
	float t = TIME * INSTANCE_CUSTOM.z + ph;
	v_cell = INSTANCE_CUSTOM.y;
	// quick beats, with now and then a glide on half-open wings
	float glide = smoothstep(0.55, 0.85, sin(t * 0.83 + ph));
	float beat = sin(TIME * 17.0 + ph * 3.0);
	float a = mix(beat * 0.95 + 0.42, 0.35 + 0.05 * beat, glide);
	float x = VERTEX.x;
	vec3 p = vec3(x * cos(a), abs(x) * sin(a), VERTEX.z);
	// heading along the path
	vec3 d = path(t + 0.05, INSTANCE_CUSTOM.w) - path(t, INSTANCE_CUSTOM.w);
	float yaw = atan(-d.x, -d.z);
	float cy = cos(yaw);
	float sy = sin(yaw);
	p = vec3(p.x * cy + p.z * sy, p.y, -p.x * sy + p.z * cy);
	VERTEX = p * presence + path(t, INSTANCE_CUSTOM.w);
	NORMAL = normalize(vec3(-sin(a) * sign(x) * cy, cos(a), sin(a) * sign(x) * sy));
	v_world = (MODEL_MATRIX * vec4(VERTEX, 1.0)).xyz;
}

void fragment() {
	float c = floor(v_cell + 0.5);
	vec2 uv = (UV + vec2(mod(c, 2.0), floor(c * 0.5))) * 0.5;
	vec4 t = texture(atlas, uv);
	if (t.a < 0.35) {
		discard;
	}
	ALBEDO = t.rgb;
	ROUGHNESS = 0.7;
	vec3 up = normalize(v_world);
	// wings are thin: light comes through, and they stay bright enough to catch the eye
	BACKLIGHT = t.rgb * 0.6;
	EMISSION = ALBEDO * sky_ambient(v_world, up) * 1.25;
}
