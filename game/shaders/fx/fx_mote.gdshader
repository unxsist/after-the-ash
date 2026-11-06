// Worship motes (src/fx/worship_motes.gd): small lights that rise from praying and dancing villagers and
// stream in soft arcs to Liora's staff. One MultiMesh instance per mote. The CPU writes a mote once, when it
// is born: the instance origin is where it starts, INSTANCE_CUSTOM = (birth time, flight time, seed,
// strength). Its whole path is evaluated here every frame toward `target` (the staff's ember, a uniform), so
// a stream of hundreds of motes is one draw call with no per-frame uploads, and it follows Liora as she
// walks. Each mote is a bright head with a short tapering trail: an axial billboard stretched between where
// it is and where it was `trail` seconds ago.
shader_type spatial;
render_mode blend_add, depth_draw_never, cull_disabled, unshaded, shadows_disabled, fog_disabled;

uniform vec3 target = vec3(0.0, 401.8, 0.0);
// Seconds on the motes' own clock (WorshipMotes.now), so pausing and screenshot stepping work.
uniform float now = 0.0;
// Head radius in metres at strength 1, and the shortest it may get on screen (pixels), so the stream still
// reads as dotted arcs of light from high above.
uniform float size = 0.12;
uniform float min_pixels = 3.0;
// Seconds of path the trail covers.
uniform float trail = 0.14;
uniform float energy = 3.8;
uniform vec4 color_a : source_color = vec4(1.0, 0.76, 0.36, 1.0);
uniform vec4 color_b : source_color = vec4(0.66, 0.95, 0.42, 1.0);
// Share of motes tinted color_b (leaf green), the rest color_a (gold).
uniform float green_share = 0.25;
uniform float intensity = 1.0;
// M8 integration: they fade out this close to the camera (m), so a low camera never gets blobs in the lens.
uniform float near_fade = 3.0;

varying vec2 v_q;        // x across the quad (-1..1, in head radii), y along it in head radii from the head
varying float v_len;     // trail length in head radii
varying vec3 v_color;
varying float v_alpha;

// Where a mote is at flight fraction `a` (0 = rising from the worshipper, 1 = in the staff).
vec3 mote_path(vec3 s, float a, float dur, float seed) {
	vec3 up_s = normalize(s);
	vec3 t = target;
	vec3 up_t = normalize(t);
	vec3 d = t - s;
	float dist = length(d);
	vec3 side = cross(up_s, d);
	float sl = length(side);
	side = sl > 1e-4 ? side / sl : normalize(cross(up_s, vec3(0.31, 0.0, 0.95)));
	// Arc height and sideways sway grow with distance; every mote takes a slightly different lane.
	float h = clamp(dist * 0.38, 2.5, 70.0);
	float lane = (fract(seed * 13.7) - 0.5) * 2.0;
	float lat = lane * clamp(dist * 0.22, 0.8, 18.0);
	vec3 p0 = s;
	vec3 p1 = s + up_s * (h * 0.85 + 1.2) + side * lat;
	vec3 p2 = t + up_t * (h * 0.55 + 0.8) + side * lat * 0.35;
	vec3 p3 = t;
	// A slow rise, then it gathers speed and glides in.
	float u = a * a * (3.0 - 2.0 * a);
	u = mix(u, a, 0.25);
	float v = 1.0 - u;
	vec3 p = p0 * v * v * v + p1 * 3.0 * v * v * u + p2 * 3.0 * v * u * u + p3 * u * u * u;
	// A gentle spiral around the path, widest mid-flight and gone at both ends.
	vec3 fwd = normalize(p2 - p1 + up_s * 1e-3);
	vec3 r = normalize(cross(fwd, up_s) + side * 1e-3);
	vec3 q = cross(r, fwd);
	float ph = seed * 40.0 + a * dur * (1.6 + fract(seed * 7.1) * 1.4);
	float amp = sin(3.14159 * a) * (0.4 + 0.6 * fract(seed * 3.3)) * clamp(dist * 0.03, 0.4, 2.0);
	return p + (r * sin(ph) + q * cos(ph)) * amp;
}

void vertex() {
	vec3 s = MODEL_MATRIX[3].xyz;
	float birth = INSTANCE_CUSTOM.x;
	float dur = max(INSTANCE_CUSTOM.y, 0.01);
	float seed = INSTANCE_CUSTOM.z;
	float strength = INSTANCE_CUSTOM.w;
	float a = (now - birth) / dur;
	if (a < 0.0 || a > 1.0 || dur < 0.02) {
		// Not flying: outside the clip volume, so nothing is drawn.
		POSITION = vec4(0.0, 0.0, 2.0, 1.0);
	} else {
		vec3 head = mote_path(s, a, dur, seed);
		vec3 tail = mote_path(s, max(a - trail / dur, 0.0), dur, seed);
		float sz = size * mix(0.75, 1.35, clamp(strength - 0.5, 0.0, 1.0));
		// Fades in as it rises; brightens and swells a little as it reaches the staff, then is gone.
		float env = smoothstep(0.0, 0.08, a) * (1.0 + 0.6 * smoothstep(0.8, 0.97, a)) * (1.0 - smoothstep(0.97, 1.0, a));
		float dist = length(CAMERA_POSITION_WORLD - head);
		float px = dist * 2.0 / (PROJECTION_MATRIX[1][1] * VIEWPORT_SIZE.y) * min_pixels;
		float w = max(sz, px);
		// Widened far away: dimmed, but much less than by area, so the stream stays readable from high up
		// and in daylight.
		float dim = pow(sz / w, 0.35);
		vec3 axis = head - tail;
		float len = length(axis);
		vec3 to_cam = normalize(CAMERA_POSITION_WORLD - head);
		vec3 along = len > 1e-4 ? axis / len : INV_VIEW_MATRIX[1].xyz;
		vec3 across = cross(along, to_cam);
		float al = length(across);
		across = al > 1e-4 ? across / al : INV_VIEW_MATRIX[0].xyz;
		// The quad runs from one radius behind the tail to one radius past the head.
		float k = VERTEX.y + 0.5;  // 0 at the tail end, 1 at the head end
		vec3 p = mix(tail - along * w, head + along * w, k) + across * VERTEX.x * 2.0 * w;
		POSITION = PROJECTION_MATRIX * VIEW_MATRIX * vec4(p, 1.0);
		v_len = len / w;
		v_q = vec2(VERTEX.x * 2.0, (1.0 - k) * (v_len + 2.0) - 1.0);
		vec3 c = fract(seed * 5.31) < green_share ? color_b.rgb : color_a.rgb;
		v_color = mix(c, vec3(1.0, 0.97, 0.9), 0.35 * smoothstep(0.75, 1.0, a));
		v_alpha = env * dim * intensity * smoothstep(near_fade * 0.3, near_fade, dist);
	}
}

void fragment() {
	// The head: a soft round glow with a hot centre.
	float dh = length(v_q);
	float head = exp(-dh * dh * 2.2) + exp(-dh * dh * 12.0) * 0.8;
	// The trail: a thin tapering line behind the head.
	float y = clamp(v_q.y / max(v_len, 1e-3), 0.0, 1.0);
	float on = step(0.0, v_q.y) * step(v_q.y, v_len);
	float taper = 1.0 - y;
	float tail = exp(-v_q.x * v_q.x * (5.0 / max(taper, 0.15))) * taper * taper * 0.55 * on;
	float l = head + tail;
	ALBEDO = v_color * l * energy;
	ALPHA = clamp(l * v_alpha, 0.0, 1.0);
}
