// The light that flies from the staff to the target: a camera-facing ribbon along a curve (UV.x =
// position along the curve 0..1, UV.y = across), drawn from `tail` to `head` with a hot, bright head
// and a long soft tail that thins and flickers.
shader_type spatial;
render_mode blend_add, depth_draw_never, cull_disabled, unshaded, shadows_disabled, fog_disabled;

uniform vec4 color : source_color = vec4(1.0, 0.6, 0.25, 1.0);
uniform float head = 0.0;
uniform float tail_length = 0.35;
uniform float width = 0.18;
uniform float energy = 4.0;
uniform float fade = 1.0;

varying float v_t;

void vertex() {
	v_t = UV.x;
	// The mesh stores the curve point in VERTEX and the tangent in NORMAL; expand across the view.
	vec3 p = (MODEL_MATRIX * vec4(VERTEX, 1.0)).xyz;
	vec3 tng = normalize((MODEL_MATRIX * vec4(NORMAL, 0.0)).xyz);
	vec3 to_cam = normalize(CAMERA_POSITION_WORLD - p);
	vec3 side = normalize(cross(tng, to_cam));
	float k = clamp((head - UV.x) / max(tail_length, 1e-3), 0.0, 1.0);
	float w = width * mix(1.0, 0.15, k) * (UV.x <= head ? 1.0 : 0.0);
	// Keep a minimum on-screen width so it reads from far away.
	float dist = length(CAMERA_POSITION_WORLD - p);
	float px = dist * 2.0 / (PROJECTION_MATRIX[1][1] * VIEWPORT_SIZE.y);
	w = max(w, px * 2.5 * step(0.001, w));
	p += side * w * (UV.y - 0.5) * 2.0;
	POSITION = PROJECTION_MATRIX * VIEW_MATRIX * vec4(p, 1.0);
}

void fragment() {
	float d = head - v_t;
	if (d < 0.0) {
		discard;
	}
	float across = 1.0 - abs(UV.y - 0.5) * 2.0;
	float core = pow(across, 3.0);
	float glow = pow(across, 1.2);
	float k = clamp(d / max(tail_length, 1e-3), 0.0, 1.0);
	float tail = pow(1.0 - k, 2.2);
	float flick = 0.8 + 0.2 * sin(v_t * 120.0 - TIME * 40.0);
	float tip = exp(-d * 60.0);
	vec3 c = color.rgb * glow * tail * flick + mix(color.rgb, vec3(1.0), 0.7) * core * (tail * 0.6 + tip * 2.5);
	ALBEDO = c * energy * fade;
	ALPHA = clamp((glow * tail + tip) * fade, 0.0, 1.0);
}
