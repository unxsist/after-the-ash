// Rings on still water, where a fish has just touched the surface. A flat quad (MultiMesh) on the water,
// INSTANCE_CUSTOM.x = phase, .y = speed; each ring spreads and fades, then rests until its next turn.
shader_type spatial;
render_mode blend_add, depth_draw_never, cull_disabled, unshaded, shadows_disabled, fog_disabled;

#include "res://shaders/include/planet_light.gdshaderinc"

uniform float strength = 0.13;

varying float v_t;
varying vec3 v_world;

void vertex() {
	v_t = fract(TIME * INSTANCE_CUSTOM.y + INSTANCE_CUSTOM.x);
	v_world = (MODEL_MATRIX * vec4(VERTEX, 1.0)).xyz;
}

void fragment() {
	float life = v_t / 0.45;  // the rest of the cycle is a pause
	if (life > 1.0) {
		discard;
	}
	float r = length(UV - 0.5) * 2.0;
	float front = life;
	float ring = smoothstep(0.05, 0.0, abs(r - front)) + 0.45 * smoothstep(0.04, 0.0, abs(r - front * 0.62));
	float a = ring * (1.0 - life) * (1.0 - life);
	vec3 up = normalize(v_world);
	ALBEDO = (sky_ambient(v_world, up) * 2.5 + vec3(0.06)) * a * strength;
}
