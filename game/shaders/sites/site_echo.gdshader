// The echo: the fallen god as a face of light (additive, front faces only). The generated face (site_echo_face.png,
// GPT image, the same art as the dialogue portrait) is projected from straight ahead onto a smooth 3D face, which
// gives it depth as the camera moves. Light flows up through it (site_echo_wisps.png). No outline: the face fades
// out where it turns away from the viewer, so it never reads as a shell.
// `intensity` kindles it: the brightest lines of light first, the soft planes of the face after.
// `dissolve` (0..1) eats it away from the chin up, the edge burning white.
// Vertex colour R = height up the figure (0 throat, 1 crown), G = hair. Local x, z in units of 12 m (see site_echo.py).
shader_type spatial;
render_mode blend_add, depth_draw_never, cull_back, unshaded, shadows_disabled, fog_disabled;

uniform sampler2D face_tex : source_color, hint_default_black, filter_linear_mipmap_anisotropic, repeat_disable;
uniform sampler2D wisps : hint_default_black, filter_linear_mipmap, repeat_enable;
uniform float intensity = 1.0;
uniform float dissolve : hint_range(0.0, 1.0) = 0.0;
uniform vec4 hot_color : source_color = vec4(1.0, 0.97, 0.9, 1.0);
uniform float energy = 2.6;
uniform float flow_speed = 0.05;
uniform float wisp_scale = 0.06;

varying vec3 v_obj;
varying float v_h;

void vertex() {
	v_obj = VERTEX;
	v_h = COLOR.r;
	// a slow breathing drift
	VERTEX += NORMAL * 0.12 * sin(TIME * 0.7 + VERTEX.y * 0.12);
}

void fragment() {
	vec3 n = normalize(NORMAL);
	vec3 v = normalize(VIEW);
	float ndv = clamp(dot(n, v), 0.0, 1.0);
	vec3 q = v_obj / 12.0;
	vec2 uv = vec2(0.5 + q.x * 0.544, 0.43 - q.y * 0.42);
	vec3 face = texture(face_tex, uv).rgb;
	float lum = dot(face, vec3(0.3, 0.59, 0.11));
	// light threading up through the face
	vec3 p = v_obj * wisp_scale;
	float flow = texture(wisps, vec2(p.x, p.y - TIME * flow_speed)).r;
	float flow2 = texture(wisps, vec2(p.x * 2.3 + 0.37, p.y * 2.3 - TIME * flow_speed * 1.7)).r;
	// kindling: the bright lines first
	float kindle = smoothstep(1.05 - intensity * 1.3, 1.25 - intensity * 1.1, lum + 0.12 * flow);
	// fades where the surface turns away, so there is no hard shell at its edge
	float turn = smoothstep(0.1, 0.55, ndv);
	// the throat frays into light
	float base = smoothstep(0.03, 0.26, v_h + (flow - 0.5) * 0.14);
	// dissolve from the chin up, the edge burning white
	float n_d = flow2 * 0.5 + flow * 0.3;
	float cut = dissolve * 1.25 - 0.05;
	float alive = smoothstep(cut, cut + 0.06, v_h * 0.85 + n_d * 0.3);
	float edge = smoothstep(cut - 0.02, cut + 0.04, v_h * 0.85 + n_d * 0.3) * (1.0 - alive) * step(0.001, dissolve);
	vec3 col = face * (1.0 + 0.55 * flow2 + 0.3 * flow) + hot_color.rgb * pow(flow2, 6.0) * lum * 2.0;
	col *= kindle * turn * base * alive;
	col += hot_color.rgb * edge * 1.6 * turn;
	ALBEDO = col * energy * min(intensity, 1.0);
}
