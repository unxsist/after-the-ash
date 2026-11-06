// A soft glow behind the echo's face (additive, camera-facing, its own parent's scale ignored in the vertex stage).
shader_type spatial;
render_mode blend_add, depth_draw_never, cull_disabled, unshaded, shadows_disabled, fog_disabled;

uniform sampler2D flare : hint_default_black, filter_linear_mipmap, repeat_disable;
uniform float intensity = 1.0;
uniform float radius = 30.0;
uniform vec4 color : source_color = vec4(1.0, 0.72, 0.38, 1.0);
uniform float energy = 0.5;

void vertex() {
	vec3 c = (MODEL_MATRIX * vec4(0.0, -1.0, 0.0, 1.0)).xyz;
	vec3 world = c + (INV_VIEW_MATRIX[0].xyz * VERTEX.x + INV_VIEW_MATRIX[1].xyz * VERTEX.y) * radius;
	// a little behind the face, seen from the camera
	world -= INV_VIEW_MATRIX[2].xyz * 6.0;
	POSITION = PROJECTION_MATRIX * VIEW_MATRIX * vec4(world, 1.0);
}

void fragment() {
	float f = texture(flare, UV).r;
	ALBEDO = color.rgb * f * f * energy * intensity * (1.0 + 0.1 * sin(TIME * 0.9));
}
