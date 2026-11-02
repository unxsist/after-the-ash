// The light that flies from Liora's staff to the target (src/heroine/heroine_streak.gd): a camera-facing
// ribbon along a curve (UV.x = position along the curve 0..1, UV.y = across), drawn from the tail to `head`
// with a white-hot head and a long soft tail that thins and flickers. With `helix` > 0 the same ribbon
// becomes a thin thread winding around the path (`phase` sets which way round), so two threads braid around
// the main beam. Milestone 6: brighter and wider than the M3 streak (shaders/heroine/heroine_streak.gdshader).
shader_type spatial;
render_mode blend_add, depth_draw_never, cull_disabled, unshaded, shadows_disabled, fog_disabled;

uniform vec4 color : source_color = vec4(1.0, 0.6, 0.25, 1.0);
uniform float head = 0.0;
uniform float tail_length = 0.35;
uniform float width = 0.18;
uniform float energy = 4.0;
uniform float fade = 1.0;
// Thread mode: radius of the winding (m), turns along the whole path, and phase (radians).
uniform float helix = 0.0;
uniform float turns = 6.0;
uniform float phase = 0.0;
uniform float min_pixels = 6.0;

varying float v_t;

void vertex() {
	v_t = UV.x;
	// The mesh stores the curve point in VERTEX and the tangent in NORMAL; expand across the view.
	vec3 p = (MODEL_MATRIX * vec4(VERTEX, 1.0)).xyz;
	vec3 tng = normalize((MODEL_MATRIX * vec4(NORMAL, 0.0)).xyz);
	vec3 to_cam = normalize(CAMERA_POSITION_WORLD - p);
	vec3 cr = cross(tng, to_cam);
	float cl = length(cr);
	vec3 side = cl > 1e-5 ? cr / cl : INV_VIEW_MATRIX[0].xyz;
	float k = clamp((head - UV.x) / max(tail_length, 1e-3), 0.0, 1.0);
	float w = width * mix(1.0, 0.15, k) * (UV.x <= head ? 1.0 : 0.0);
	if (helix > 0.0) {
		// Wind around the path, widest just behind the head, closing in toward the tail and the target.
		vec3 n = normalize(cross(tng, abs(tng.y) < 0.95 ? vec3(0.0, 1.0, 0.0) : vec3(1.0, 0.0, 0.0)));
		vec3 b = cross(tng, n);
		float a = UV.x * turns * 6.2832 + phase - TIME * 9.0;
		float r = helix * (1.0 - k) * smoothstep(0.0, 0.08, UV.x) * (1.0 - smoothstep(0.92, 1.0, UV.x));
		p += (n * cos(a) + b * sin(a)) * r;
	}
	// Keep a minimum on-screen width so it reads from far away.
	float dist = length(CAMERA_POSITION_WORLD - p);
	float px = dist * 2.0 / (PROJECTION_MATRIX[1][1] * VIEWPORT_SIZE.y);
	w = max(w, px * min_pixels * step(0.001, w));
	p += side * w * (UV.y - 0.5) * 2.0;
	POSITION = PROJECTION_MATRIX * VIEW_MATRIX * vec4(p, 1.0);
}

void fragment() {
	float d = head - v_t;
	if (d < 0.0) {
		discard;
	}
	// A thin white-hot core inside a wide soft glow (the ribbon is the glow's full width).
	float across = 1.0 - abs(UV.y - 0.5) * 2.0;
	float core = pow(across, 10.0);
	float glow = pow(across, 1.6) * 0.8;
	float k = clamp(d / max(tail_length, 1e-3), 0.0, 1.0);
	float tail = pow(1.0 - k, 2.0);
	float flick = 0.8 + 0.2 * sin(v_t * 120.0 - TIME * 40.0);
	float tip = exp(-d * 30.0);
	vec3 c = color.rgb * glow * (tail + tip * 1.5) * flick + mix(color.rgb, vec3(1.0), 0.8) * core * (tail * 1.4 + tip * 4.0);
	ALBEDO = max(c * energy * fade, vec3(0.0));
	ALPHA = clamp((glow * tail + core * tail + tip * 0.6) * fade, 0.0, 1.0);
}
