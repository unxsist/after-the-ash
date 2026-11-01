// Moss cushions and flower clumps that grow in when the sacred site wakes (MultiMesh instances).
// INSTANCE_CUSTOM.x = delay (s after growth starts), .y = variation seed. `grow_time` (seconds since
// growth started, set by SacredSite) brings each instance up from its base with a small overshoot.
// mode 0: a moss cushion (opaque, triplanar moss). mode 1: alpha-cut cards from site_flowers.png,
// swaying in the wind, the flowers' gold hearts glowing faintly at night.
// Vertex colour A = 0 at the base, 1 at the top; R = per-card phase.
shader_type spatial;
render_mode cull_disabled, depth_prepass_alpha;

#include "res://shaders/include/planet_light.gdshaderinc"

uniform int mode = 0;
uniform sampler2D tex : source_color, filter_linear_mipmap_anisotropic, repeat_enable;
uniform float grow_time = 1000.0;
uniform float grow_seconds = 2.6;
uniform float tex_scale = 1.6;
uniform vec4 tint : source_color = vec4(1.0);
uniform float glow = 0.0;                  // night glow of the flower hearts
uniform vec4 glow_color : source_color = vec4(1.0, 0.8, 0.45, 1.0);
uniform float alpha_cut = 0.45;

varying float v_grow;
varying float v_seed;
varying vec3 v_world;
varying vec3 v_obj;

void vertex() {
	v_seed = INSTANCE_CUSTOM.y;
	float g = clamp((grow_time - INSTANCE_CUSTOM.x) / grow_seconds, 0.0, 1.0);
	float s = 1.0 - pow(1.0 - g, 3.0) + 0.12 * sin(3.14159 * g) * g;
	v_grow = g;
	v_obj = VERTEX;
	float h = COLOR.a;
	if (mode == 1) {
		// sway: stronger at the top, per card
		vec3 wl = (inverse(MODEL_MATRIX) * vec4(wind, 0.0)).xyz;
		float ph = COLOR.r * 6.28 + v_seed * 17.0;
		VERTEX.xz += (wl.xz * 0.05 + vec2(sin(TIME * 1.7 + ph), cos(TIME * 1.3 + ph)) * 0.025) * h * h;
	}
	VERTEX = vec3(VERTEX.x * s, VERTEX.y * s * mix(1.0, 1.08, sin(3.14159 * g)), VERTEX.z * s);
	v_world = (MODEL_MATRIX * vec4(VERTEX, 1.0)).xyz;
}

void fragment() {
	vec3 up = normalize(v_world);
	vec3 wn = normalize((INV_VIEW_MATRIX * vec4(NORMAL, 0.0)).xyz);
	float day = daylight(v_world);
	if (mode == 0) {
		vec3 n = normalize(abs(v_obj) + 0.001);
		vec3 w = pow(abs(wn), vec3(4.0));
		w /= w.x + w.y + w.z;
		vec3 p = v_world * tex_scale + v_seed * 7.0;
		vec3 c = texture(tex, p.zy).rgb * w.x + texture(tex, p.xz).rgb * w.y + texture(tex, p.xy).rgb * w.z;
		c *= tint.rgb * (0.85 + 0.3 * v_seed);
		float ao = mix(0.35, 1.0, smoothstep(0.0, 0.8, COLOR.a));
		ALBEDO = c;
		ROUGHNESS = 0.95;
		AO = ao;
		EMISSION = ALBEDO * sky_ambient(v_world, wn) * ao;
		BACKLIGHT = c * 0.3;
	} else {
		vec4 t = texture(tex, UV);
		if (t.a < alpha_cut) {
			discard;
		}
		ALBEDO = t.rgb * tint.rgb;
		ROUGHNESS = 0.8;
		// treat cards as soft volumes: normals toward the viewer-ish and up
		NORMAL = normalize(mix(NORMAL, (VIEW_MATRIX * vec4(up, 0.0)).xyz, 0.6));
		float ao = mix(0.45, 1.0, COLOR.a);
		AO = ao;
		EMISSION = ALBEDO * sky_ambient(v_world, up) * ao;
		// gold hearts (and the pale petals, faintly) glow at night once the site is awake
		float gold = smoothstep(0.08, 0.3, t.r - t.b) * smoothstep(0.5, 0.75, t.g);
		float pale = smoothstep(0.7, 0.9, min(t.r, min(t.g, t.b)));
		EMISSION += glow_color.rgb * (gold * 2.2 + pale * 0.35) * glow * (1.0 - day * 0.8) * v_grow;
		BACKLIGHT = t.rgb * 0.5;
	}
}
