// A camera-facing additive glow (the ember's halo, the streak's head). Never smaller than
// `min_pixels` on screen, dimmed to match when widened, so it stays findable from far away.
shader_type spatial;
render_mode blend_add, depth_draw_never, cull_disabled, unshaded, shadows_disabled, fog_disabled;

uniform sampler2D tex : source_color, hint_default_black, filter_linear_mipmap, repeat_disable;
uniform vec4 color : source_color = vec4(1.0, 0.6, 0.25, 1.0);
uniform float size = 0.4;
uniform float min_pixels = 6.0;
uniform float energy = 2.0;
// Fades the halo when the camera is close (it would wash out a close-up).
uniform float near_fade = 0.0;

varying float v_dim;

void vertex() {
	vec3 c = MODEL_MATRIX[3].xyz;
	float dist = length(CAMERA_POSITION_WORLD - c);
	float px = dist * 2.0 / (PROJECTION_MATRIX[1][1] * VIEWPORT_SIZE.y) * min_pixels;
	float s = max(size, px);
	v_dim = (size * size) / (s * s);
	v_dim = mix(v_dim, sqrt(v_dim), 0.5);
	if (near_fade > 0.0) {
		v_dim *= smoothstep(near_fade * 0.5, near_fade, dist);
	}
	vec3 r = INV_VIEW_MATRIX[0].xyz;
	vec3 u = INV_VIEW_MATRIX[1].xyz;
	vec3 p = c + (r * VERTEX.x + u * VERTEX.y) * s;
	POSITION = PROJECTION_MATRIX * VIEW_MATRIX * vec4(p, 1.0);
}

void fragment() {
	vec4 t = texture(tex, UV);
	float l = max(t.r, max(t.g, t.b)) * t.a;
	ALBEDO = max(color.rgb * l * energy * v_dim, vec3(0.0));
	ALPHA = clamp(l * v_dim, 0.0, 1.0);
}
