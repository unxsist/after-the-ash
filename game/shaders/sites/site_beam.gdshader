// The column of light that rises from an awakened sacred site (additive, unshaded).
// mode 0: the core, an open cylinder: brightest where the view crosses its axis, threaded with
//         flowing light (site_echo_wisps.png scrolling upward).
// mode 1: a soft beam card (site_light_shafts.png, one of its four columns) that turns around the
//         column's axis to face the camera.
// The mesh spans Y = 0..1 (scaled by `height`); `rise` (0..1) is how far up the column has climbed.
shader_type spatial;
render_mode blend_add, depth_draw_never, cull_disabled, unshaded, shadows_disabled, fog_disabled, world_vertex_coords;

uniform int mode = 0;
uniform sampler2D wisps : hint_default_black, filter_linear_mipmap, repeat_enable;
uniform sampler2D shafts : hint_default_black, filter_linear_mipmap, repeat_disable;
uniform float shaft_index = 0.0;
uniform float width = 1.0;
uniform float height = 300.0;
uniform float rise = 1.0;
uniform float intensity = 1.0;
uniform vec4 core_color : source_color = vec4(1.0, 0.95, 0.85, 1.0);
uniform vec4 glow_color : source_color = vec4(1.0, 0.72, 0.36, 1.0);
uniform float energy = 4.0;
uniform float flow_speed = 0.12;

varying float v_h;      // 0..1 up the column
varying vec3 v_axis;
varying vec3 v_origin;

void vertex() {
	v_origin = MODEL_MATRIX[3].xyz;
	v_axis = normalize(MODEL_MATRIX[1].xyz);
	vec3 local = (inverse(MODEL_MATRIX) * vec4(VERTEX, 1.0)).xyz;  // VERTEX is world space here
	v_h = clamp(local.y, 0.0, 1.0);
	if (mode == 1) {
		vec3 to_cam = CAMERA_POSITION_WORLD - v_origin;
		vec3 right = cross(v_axis, to_cam);
		right = length(right) > 1e-3 ? normalize(right) : normalize(MODEL_MATRIX[0].xyz);
		VERTEX = v_origin + right * local.x * width + v_axis * local.y * height;
	} else {
		vec3 rx = normalize(MODEL_MATRIX[0].xyz);
		vec3 rz = normalize(MODEL_MATRIX[2].xyz);
		VERTEX = v_origin + (rx * local.x + rz * local.z) * width + v_axis * local.y * height;
		NORMAL = normalize(rx * local.x + rz * local.z);
	}
}

void fragment() {
	float h = v_h;
	float top = rise * 1.02;
	// the climbing head of the column, brightest at its tip while it rises
	float body = 1.0 - smoothstep(top - 0.04, top, h);
	float tip = smoothstep(top - 0.06, top, h) * body * (1.0 - smoothstep(0.98, 1.0, rise)) * 3.0;
	float fade = smoothstep(0.0, 0.004, h) * (1.0 - smoothstep(0.55, 1.0, h));
	float base_glow = 1.0 + 2.5 * exp(-h * 60.0);
	vec3 col;
	float a;
	if (mode == 0) {
		vec3 v = normalize((INV_VIEW_MATRIX * vec4(VIEW, 0.0)).xyz);
		vec3 n = normalize((INV_VIEW_MATRIX * vec4(NORMAL, 0.0)).xyz);
		float ndv = abs(dot(n, v));
		float core = pow(ndv, 4.0);
		float halo_v = pow(ndv, 1.2) * 0.35;
		vec2 uv = vec2(UV.x * 2.0, h * height / (width * 9.0) - TIME * flow_speed * 3.0);
		float flow = texture(wisps, uv).r;
		float flow2 = texture(wisps, uv * vec2(0.5, 0.3) + vec2(0.3, -TIME * flow_speed)).r;
		a = (core * (0.9 + 0.5 * flow) + halo_v * (0.4 + flow2)) * fade * (body + tip) * base_glow;
		col = mix(glow_color.rgb, core_color.rgb, clamp(core * 1.3, 0.0, 1.0));
	} else {
		float cell = clamp(shaft_index, 0.0, 3.0);
		// the shaft sprites are narrow and bright at their top: flip so they pour up from the dais
		vec2 uv = vec2((cell + UV.x) / 4.0, clamp(h * 1.6, 0.0, 1.0));
		float s = texture(shafts, uv).r;
		float shimmer = 0.8 + 0.4 * texture(wisps, vec2(UV.x * 0.7 + cell * 0.25, h * 5.0 - TIME * flow_speed)).r;
		a = s * shimmer * fade * (body + tip * 0.5) * (1.0 + 1.5 * exp(-h * 40.0));
		col = glow_color.rgb;
	}
	ALBEDO = col * a * energy * intensity;
}
