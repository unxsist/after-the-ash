// Flocking birds: flat-shaded, double-sided, wings flapping by vertex alpha (0 shoulder .. 1 tip).
// INSTANCE_CUSTOM: x = flap phase, y = flap speed, z = glide (0 = flapping, 1 = wings held out).
shader_type spatial;
render_mode cull_disabled;

#include "res://shaders/include/planet_light.gdshaderinc"

varying vec3 v_world;

void vertex() {
	float w = COLOR.a;
	float side = sign(VERTEX.x);
	float t = TIME * INSTANCE_CUSTOM.y * 6.0 + INSTANCE_CUSTOM.x * 6.2832;
	float flap = mix(sin(t), 0.15, INSTANCE_CUSTOM.z);
	// Tips lag the inner wing a little.
	float lag = mix(sin(t - 0.6), 0.2, INSTANCE_CUSTOM.z);
	float ang = (w < 0.6 ? flap * 0.9 * (w / 0.55) : flap * 0.9 + lag * 0.5 * (w - 0.55) / 0.45);
	VERTEX.y += abs(VERTEX.x) * sin(ang) * 0.9;
	VERTEX.x -= side * abs(VERTEX.x) * (1.0 - cos(ang)) * 0.5;
	v_world = (MODEL_MATRIX * vec4(VERTEX, 1.0)).xyz;
}

void fragment() {
	ALBEDO = COLOR.rgb;
	ROUGHNESS = 0.8;
	vec3 up = normalize(v_world);
	EMISSION = ALBEDO * sky_ambient(v_world, up) * 0.9;
}
