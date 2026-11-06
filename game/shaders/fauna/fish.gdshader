// Fish in the shallows: a strip that bends as it swims (fish_top.png, GPT image, a 2x2 atlas seen from above). They circle
// a home point (the instance's origin, Y along the planet's normal, just under the surface), darting now and then; this
// shader moves them, so they cost nothing on the CPU. The water's own shader tints what lies under it.
// Vertex colour A = 0 at the nose, 1 at the tail.
// INSTANCE_CUSTOM: x = phase, y = species cell (0..3), z = speed (rad/s), w = circle radius (m).
shader_type spatial;
render_mode cull_disabled;

#include "res://shaders/include/planet_light.gdshaderinc"

uniform sampler2D atlas : source_color, filter_linear_mipmap_anisotropic, repeat_disable;

varying vec3 v_world;
varying flat float v_cell;

void vertex() {
	float ph = INSTANCE_CUSTOM.x * 100.0;
	float r = INSTANCE_CUSTOM.w;
	v_cell = INSTANCE_CUSTOM.y;
	// a loose ellipse, with bursts of speed
	float a = TIME * INSTANCE_CUSTOM.z + ph + 0.6 * sin(TIME * 0.31 + ph);
	vec3 pos = vec3(cos(a) * r, 0.0, sin(a * 1.0) * r * 0.7);
	vec3 fwd = normalize(vec3(-sin(a) * r, 0.0, cos(a) * r * 0.7) + vec3(1e-3));
	// nose is at -Z: turn -Z onto the heading
	vec3 side = vec3(-fwd.z, 0.0, fwd.x);
	float tail = COLOR.a;
	float wave = sin(tail * 5.5 - TIME * (5.0 + INSTANCE_CUSTOM.z * 4.0) + ph) * (0.03 + 0.14 * tail * tail);
	vec3 local = side * (VERTEX.x + wave) - fwd * VERTEX.z;
	local.y += sin(tail * 4.0 - TIME * 3.0 + ph) * 0.008;
	VERTEX = local + pos;
	NORMAL = vec3(0.0, 1.0, 0.0);
	v_world = (MODEL_MATRIX * vec4(VERTEX, 1.0)).xyz;
}

void fragment() {
	float c = floor(v_cell + 0.5);
	vec2 uv = (UV + vec2(mod(c, 2.0), floor(c * 0.5))) * 0.5;
	vec4 t = texture(atlas, uv);
	if (t.a < 0.4) {
		discard;
	}
	ALBEDO = t.rgb;
	ROUGHNESS = 0.4;
	vec3 up = normalize(v_world);
	EMISSION = ALBEDO * sky_ambient(v_world, up) * 1.1;
}
