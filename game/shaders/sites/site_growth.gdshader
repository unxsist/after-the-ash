// Moss, flower clumps and vines that grow in when the sacred site wakes (MultiMesh instances, and the head's vines).
// INSTANCE_CUSTOM.x = delay (s after growth starts), .y = variation seed, .z = which column/cell for mode 2 instances.
// `grow_time` (seconds since growth started, set by SacredSite) brings each instance up from its base with a small
// overshoot.
// mode 0: a moss mat (opaque, triplanar moss) with a torn edge: Vertex colour B = 1 at the middle, 0 at the rim.
// mode 1: alpha-cut cards from a plant atlas, swaying in the wind, the flowers' gold hearts glowing faintly at night.
//         Vertex colour A = 0 at the base, 1 at the top; R = per-card phase.
// mode 2: a vine ribbon lying on stone (alpha cut, site_vines.png): it unrolls along its length. R = along (0..1).
//         `ribbon_instanced` = 1: a strip with one column in UV.x (0..1) picked by INSTANCE_CUSTOM.z.
shader_type spatial;
render_mode cull_disabled, depth_prepass_alpha;

#include "res://shaders/include/planet_light.gdshaderinc"

uniform int mode = 0;
uniform sampler2D tex : source_color, filter_linear_mipmap_anisotropic, repeat_enable;
uniform sampler2D tex_normal : hint_normal, filter_linear_mipmap_anisotropic, repeat_enable;
uniform float grow_time = 1000.0;
uniform float grow_seconds = 2.6;
uniform float tex_scale = 1.1;
uniform vec4 tint : source_color = vec4(1.0);
uniform float glow = 0.0;                  // night glow of the flower hearts
uniform vec4 glow_color : source_color = vec4(1.0, 0.8, 0.45, 1.0);
uniform float alpha_cut = 0.42;
uniform float ribbon_instanced = 0.0;
uniform float ribbon_seconds = 7.0;        // how long a vine takes to unroll

varying float v_grow;
varying float v_seed;
varying vec3 v_world;
varying vec3 v_obj;
varying float v_rim;
varying float v_along;
varying float v_cell;
varying float v_delay;

void vertex() {
	v_seed = INSTANCE_CUSTOM.y;
	v_delay = INSTANCE_CUSTOM.x;
	float g = clamp((grow_time - INSTANCE_CUSTOM.x) / grow_seconds, 0.0, 1.0);
	float s = 1.0 - pow(1.0 - g, 3.0) + 0.12 * sin(3.14159 * g) * g;
	v_grow = g;
	v_obj = VERTEX;
	float h = COLOR.a;
	v_rim = COLOR.b;
	v_along = COLOR.r;
	v_cell = INSTANCE_CUSTOM.z;
	if (mode == 1) {
		// sway: stronger at the top, per card
		vec3 wl = (inverse(MODEL_MATRIX) * vec4(wind, 0.0)).xyz;
		float ph = COLOR.r * 6.28 + v_seed * 17.0;
		VERTEX.xz += (wl.xz * 0.05 + vec2(sin(TIME * 1.7 + ph), cos(TIME * 1.3 + ph)) * 0.025) * h * h;
	}
	if (mode == 2) {
		// the leaves stir a little
		VERTEX += NORMAL * 0.03 * sin(TIME * 1.4 + COLOR.g * 20.0 + VERTEX.y * 2.0);
	} else {
		VERTEX = vec3(VERTEX.x * s, VERTEX.y * s * mix(1.0, 1.08, sin(3.14159 * g)), VERTEX.z * s);
	}
	v_world = (MODEL_MATRIX * vec4(VERTEX, 1.0)).xyz;
}

void fragment() {
	vec3 up = normalize(v_world);
	vec3 wn = normalize((INV_VIEW_MATRIX * vec4(NORMAL, 0.0)).xyz);
	float day = daylight(v_world);
	if (mode == 0) {
		vec3 w = pow(abs(wn), vec3(4.0));
		w /= w.x + w.y + w.z;
		vec3 p = v_world * tex_scale + v_seed * 7.0;
		vec3 c = texture(tex, p.zy).rgb * w.x + texture(tex, p.xz).rgb * w.y + texture(tex, p.xy).rgb * w.z;
		// a torn edge: the moss thins out in tufts at the rim, in big bites as well as small
		float l = dot(c, vec3(0.333));
		vec3 pb = p * 0.09;
		float big = texture(tex, pb.zy).g * w.x + texture(tex, pb.xz).g * w.y + texture(tex, pb.xy).g * w.z;
		if (v_rim * 1.5 + (l - 0.3) * 1.4 + (big - 0.33) * 3.2 < 0.42 || v_grow < 0.01) {
			discard;
		}
		c *= tint.rgb * (0.85 + 0.3 * v_seed);
		float ao = mix(0.55, 1.0, smoothstep(0.1, 0.8, v_rim));
		ALBEDO = c;
		ROUGHNESS = 0.95;
		AO = ao;
		EMISSION = ALBEDO * sky_ambient(v_world, wn) * ao;
		BACKLIGHT = c * 0.3;
	} else if (mode == 1) {
		vec4 t = texture(tex, UV);
		// a card seen edge-on thins away, or crossed cards read as stars from the game's high cameras
		float edge_on = abs(dot(normalize(NORMAL), normalize(VIEW)));
		if (t.a * smoothstep(0.1, 0.42, edge_on) < alpha_cut) {
			discard;
		}
		ALBEDO = t.rgb * tint.rgb;
		ROUGHNESS = 0.8;
		// treat cards as soft volumes: normals toward the viewer-ish and up
		NORMAL = normalize(mix(NORMAL, (VIEW_MATRIX * vec4(up, 0.0)).xyz, 0.6));
		float ao = mix(0.5, 1.0, COLOR.a);
		AO = ao;
		EMISSION = ALBEDO * sky_ambient(v_world, up) * ao;
		// gold hearts (and the pale petals, faintly) glow at night once the site is awake
		float gold = smoothstep(0.08, 0.3, t.r - t.b) * smoothstep(0.5, 0.75, t.g);
		float pale = smoothstep(0.7, 0.9, min(t.r, min(t.g, t.b)));
		EMISSION += glow_color.rgb * (gold * 2.2 + pale * 0.35) * glow * (1.0 - day * 0.8) * v_grow;
		BACKLIGHT = t.rgb * 0.5;
	} else {
		vec2 uv = UV;
		if (ribbon_instanced > 0.5) {
			uv.x = (uv.x + floor(v_cell + 0.5)) * 0.25;
		}
		vec4 t = texture(tex, uv);
		float reach = clamp((grow_time - v_delay) / ribbon_seconds, 0.0, 1.0) * 1.15;
		if (t.a < alpha_cut || v_along > reach) {
			discard;
		}
		ALBEDO = t.rgb * tint.rgb;
		ROUGHNESS = 0.75;
		AO = 0.85;
		EMISSION = ALBEDO * sky_ambient(v_world, wn) * 0.85;
		BACKLIGHT = t.rgb * 0.45;
		float gold = smoothstep(0.08, 0.3, t.r - t.b) * smoothstep(0.5, 0.75, t.g);
		float pale = smoothstep(0.7, 0.9, min(t.r, min(t.g, t.b)));
		EMISSION += glow_color.rgb * (gold * 2.2 + pale * 0.4) * glow * (1.0 - day * 0.8);
	}
}
