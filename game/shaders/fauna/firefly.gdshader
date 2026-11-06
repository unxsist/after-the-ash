// Fireflies at dusk: tiny blinking lights, never more than a few pixels wide however close the camera is (the old ones
// read as big green discs). Each lives around a home point (the instance's origin, Y along the planet's normal); this
// shader drifts it, so they cost nothing on the CPU.
// INSTANCE_CUSTOM: x = phase, y = blink speed, z = drift speed.
shader_type spatial;
render_mode blend_add, depth_draw_never, cull_disabled, unshaded, shadows_disabled, fog_disabled;

uniform sampler2D glow_tex : hint_default_black, filter_linear_mipmap, repeat_disable;
uniform float presence = 1.0;
uniform vec4 color : source_color = vec4(0.78, 1.0, 0.3, 1.0);
uniform float energy = 11.0;

varying float v_blink;

void vertex() {
	float ph = INSTANCE_CUSTOM.x * 100.0;
	float t = TIME * INSTANCE_CUSTOM.z + ph;
	vec3 p = vec3(sin(t * 0.61) + 0.4 * sin(t * 1.7), 0.45 * sin(t * 0.93 + 1.0) + 0.15 * sin(t * 2.9), cos(t * 0.47) + 0.4 * cos(t * 1.3));
	vec4 c_view = MODELVIEW_MATRIX * vec4(p, 1.0);
	float px = -c_view.z * 2.0 / (abs(PROJECTION_MATRIX[1][1]) * VIEWPORT_SIZE.y);
	float size = clamp(0.14, px * 5.0, px * 9.0);
	c_view.xy += VERTEX.xy * size;
	POSITION = PROJECTION_MATRIX * c_view;
	float b = sin(TIME * INSTANCE_CUSTOM.y + ph * 3.0);
	v_blink = (0.04 + pow(max(b, 0.0), 2.0)) * presence;
}

void fragment() {
	float f = texture(glow_tex, UV).r;
	ALBEDO = color.rgb * f * f * energy * v_blink;
}
