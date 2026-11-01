// The echo: the fallen god as an apparition of light (additive, front faces only).
// A bright rim, a face given form by a soft light from above, and streams of light flowing up
// through it (site_echo_wisps.png, object-space triplanar). The base of the bust frays into light;
// `dissolve` (0..1) eats it away from the bottom up with white-hot edges.
// Vertex colour R = height up the figure (0 base, 1 crown), G = hair.
shader_type spatial;
render_mode blend_add, depth_draw_never, cull_back, unshaded, shadows_disabled, fog_disabled;

uniform sampler2D wisps : hint_default_black, filter_linear_mipmap, repeat_enable;
uniform float intensity = 1.0;
uniform float dissolve : hint_range(0.0, 1.0) = 0.0;
uniform vec4 rim_color : source_color = vec4(1.0, 0.86, 0.6, 1.0);
uniform vec4 body_color : source_color = vec4(0.8, 0.86, 1.0, 1.0);
uniform vec4 hot_color : source_color = vec4(1.0, 0.97, 0.9, 1.0);
uniform float energy = 2.8;
uniform float flow_speed = 0.05;
uniform float wisp_scale = 0.07;

varying vec3 v_obj;
varying vec3 v_obj_n;
varying float v_h;
varying float v_hair;

void vertex() {
	v_obj = VERTEX;
	v_obj_n = NORMAL;
	v_h = COLOR.r;
	v_hair = COLOR.g;
	// a slow breathing drift
	VERTEX += NORMAL * 0.25 * sin(TIME * 0.9 + VERTEX.y * 0.15);
}

float wisp_at(vec3 p, vec3 w, float t) {
	float a = texture(wisps, vec2(p.z, p.y - t)).r;
	float b = texture(wisps, vec2(p.x, p.y - t * 1.3)).r;
	return a * w.x + b * w.z + (a + b) * 0.5 * w.y;
}

void fragment() {
	vec3 n = normalize(NORMAL);
	vec3 v = normalize(VIEW);
	float ndv = clamp(dot(n, v), 0.0, 1.0);
	float rim = pow(1.0 - ndv, 2.2);
	vec3 on = normalize(v_obj_n);
	vec3 w = pow(abs(on), vec3(3.0));
	w /= w.x + w.y + w.z;
	vec3 p = v_obj * wisp_scale;
	float flow = wisp_at(p, w, TIME * flow_speed);
	float flow2 = wisp_at(p * 2.3 + 0.37, w, TIME * flow_speed * 1.7);
	// form: lit from above and in front, like moonlight on a face
	float form = clamp(dot(on, normalize(vec3(0.0, 0.8, 0.6))) * 0.5 + 0.5, 0.0, 1.0);
	// frays into light toward the base
	float base = smoothstep(0.02, 0.32, v_h + (flow - 0.5) * 0.18);
	// dissolve from the bottom up, the edge burning white
	float n_d = flow2 * 0.5 + flow * 0.3;
	float cut = dissolve * 1.25 - 0.05;
	float alive = smoothstep(cut, cut + 0.06, v_h * 0.85 + n_d * 0.3);
	float edge = smoothstep(cut - 0.02, cut + 0.04, v_h * 0.85 + n_d * 0.3) * (1.0 - alive) * step(0.001, dissolve);
	float hair = v_hair;
	// mostly clear, threaded with filaments of light; the face holds a faint inner glow
	float fil = smoothstep(0.32, 0.85, flow);
	float body = (0.02 + 0.09 * form * form) * (1.0 - hair * 0.6) + fil * (0.3 + hair * 0.35);
	float sparkle = pow(flow2, 5.0) * 1.2;
	vec3 col = mix(body_color.rgb, rim_color.rgb, 0.4) * body + rim_color.rgb * rim * (1.3 + fil)
			+ hot_color.rgb * sparkle;
	col *= base * alive;
	col += hot_color.rgb * edge * 3.0;
	ALBEDO = col * energy * intensity;
}
