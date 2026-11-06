// Drifting ash flakes near the camera: soft camera-facing sprites lit by the planet's sky light.
shader_type spatial;
render_mode blend_mix, depth_draw_never, cull_disabled, unshaded, shadows_disabled;

#include "res://shaders/include/planet_light.gdshaderinc"

uniform float opacity = 0.55;
varying vec3 v_world;
varying float v_fade;

void vertex() {
	// Billboard: keep the particle's position and scale, face the camera.
	mat4 mv = VIEW_MATRIX * mat4(INV_VIEW_MATRIX[0], INV_VIEW_MATRIX[1], INV_VIEW_MATRIX[2], MODEL_MATRIX[3]);
	float s = length(MODEL_MATRIX[0].xyz);
	MODELVIEW_MATRIX = mv * mat4(vec4(s, 0, 0, 0), vec4(0, s, 0, 0), vec4(0, 0, s, 0), vec4(0, 0, 0, 1));
	v_world = MODEL_MATRIX[3].xyz;
	float d = length(CAMERA_POSITION_WORLD - v_world);
	v_fade = smoothstep(0.8, 3.0, d) * (1.0 - smoothstep(30.0, 55.0, d)) * COLOR.a;
}

void fragment() {
	vec2 q = UV * 2.0 - 1.0;
	float r = dot(q, q);
	float a = exp(-r * 3.0) * (1.0 - smoothstep(0.7, 1.0, r));
	vec3 up = normalize(v_world);
	vec3 light = sky_ambient(v_world, up) * 1.3 + sun_color.rgb * daylight(v_world) * 0.9 * cloud_shadow(v_world);
	ALBEDO = vec3(0.62, 0.62, 0.64) * light;
	ALPHA = a * opacity * v_fade;
}
