// Ash crystals: pale selenite blades that look translucent and glow faintly at night.
// Opaque (no sorting issues); translucency is faked with a parallax "deep" layer of the fibre
// texture, light transmitted through the blade toward the viewer and a fresnel sky reflection.
//
// Vertex colours: G = per-crystal phase, B = ambient occlusion, A = 0 at the root, 1 at the tip.
// INSTANCE_CUSTOM.x = growth seconds + variation seed (fraction), .y = ash dusting, .z = birth time,
// .w = withering start (see "Growth and withering"; zeros are fine). New crystals grow out glowing;
// withering ones grey over, lose their glow and shrink away.
shader_type spatial;
render_mode cull_back, specular_disabled;

#include "res://shaders/include/planet_light.gdshaderinc"

uniform sampler2D fibre_tex : source_color, filter_linear_mipmap_anisotropic, repeat_enable;
uniform sampler2D fibre_normal : hint_normal, filter_linear_mipmap_anisotropic, repeat_enable;
uniform vec4 surface_color : source_color = vec4(0.84, 0.87, 0.91, 1.0);
uniform vec4 deep_color : source_color = vec4(0.56, 0.64, 0.73, 1.0);  // (M8 world: selenite, not sapphire)
uniform float depth_scale = 0.18;          // parallax depth of the inner layer (UV units)
uniform vec4 transmit_color : source_color = vec4(0.85, 0.95, 1.0, 1.0);
uniform float transmission : hint_range(0.0, 3.0) = 1.2;
uniform float roughness : hint_range(0.0, 1.0) = 0.18;
uniform float glint : hint_range(0.0, 4.0) = 1.4;
uniform float reflection : hint_range(0.0, 2.0) = 0.45;
// Night glow (scaled by 1 - daylight()).
uniform vec4 glow_color : source_color = vec4(0.42, 0.64, 0.95, 1.0);
uniform float glow_night = 0.8;
uniform float glow_day = 0.04;
uniform float glow_pulse = 0.15;
uniform vec4 ash_color : source_color = vec4(0.6, 0.6, 0.59, 1.0);
uniform float ash_base : hint_range(0.0, 1.0) = 0.0;
// Stone wave 2: milky toward the root (selenite clears toward its tip; an even glassy blade read as clip-art). 0 = off (the site's crystals).
uniform float root_milk : hint_range(0.0, 1.0) = 0.0;
uniform vec4 milk_color : source_color = vec4(0.8, 0.78, 0.74, 1.0);
// Stone wave 2b (all off by default; only meshes with the across-face coordinate in COLOR.r get bevels, facets, crust and sparkle):
uniform float clarity : hint_range(0.0, 1.0) = 0.0;          // the tips clear: the deep layer and the veins show, glossier
uniform vec4 vein_color : source_color = vec4(0.62, 0.5, 0.36, 1.0);
uniform vec4 clear_color : source_color = vec4(0.8, 0.85, 0.88, 1.0);  // the clear part's colour (it shows the light through it)
uniform float vein_amount : hint_range(0.0, 1.0) = 0.0;      // veins seen inside, through the clear part
uniform float facet_value : hint_range(0.0, 0.6) = 0.0;      // each facet's own value
uniform float bevel_width : hint_range(0.0, 0.4) = 0.0;      // the bevelled edges, as a share of the facet's width
uniform float bevel_bend : hint_range(0.0, 3.0) = 1.2;
uniform float crust_height : hint_range(0.0, 0.5) = 0.0;     // the ash crust at the root, as a share of the blade
uniform float crust_amount : hint_range(0.0, 1.0) = 0.0;
uniform float sparkle : hint_range(0.0, 4.0) = 0.0;
uniform float sparkle_density : hint_range(0.0, 0.2) = 0.04;

// --- Growth and withering (identical in foliage, bark, crystal and rock.gdshader) ---------------------
// INSTANCE_CUSTOM.x = growth seconds (integer part) + variation seed (fraction); .z = birth time and
// .w = time withering started, both in world_time seconds (0 = always grown / alive). world_time is a
// global uniform that Scatter advances every frame (shader TIME can't be set and wraps). All zeros
// (gallery, plain MeshInstance3D) = fully grown and alive.
global uniform float world_time;
const float WITHER_SECONDS = 8.0;

// x = growth 0..1 (1 = grown), y = withering 0..1 (1 = gone), z = growth seconds, w = age in seconds.
vec4 growth_state(vec4 c) {
	float dur = floor(max(c.x, 0.0));
	float age = world_time - c.z;
	float p = (c.z > 0.0 && dur > 0.0) ? clamp(age / dur, 0.0, 1.0) : 1.0;
	float w = c.w > 0.0 ? clamp((world_time - c.w) / WITHER_SECONDS, 0.0, 1.0) : 0.0;
	return vec4(p, w, dur, age);
}

// Height scale of a growing / withering instance (also scales its wind sway).
float growth_scale(vec4 g) {
	float p = g.x;
	float s = 1.0 - pow(1.0 - p, 2.5) + 0.15 * p * pow(sin(3.14159 * p), 2.0);  // ~2.5% overshoot
	return s * (1.0 - 0.35 * smoothstep(0.0, 0.6, g.y)) * (1.0 - smoothstep(0.3, 1.0, g.y));
}

// Object-space vertex (origin at the base, +Y up). It grows from the base, height a little ahead of
// width, with a slight overshoot and a sway that settles as it reaches full size; it withers by
// slumping (lower, a touch wider, leaning over), then shrinks away.
vec3 growth_vertex(vec3 v, vec4 g, float seed) {
	if (g.x >= 1.0 && g.y <= 0.0) {
		return v;
	}
	float pw = clamp(g.x * 1.1 - 0.1, 0.0, 1.0);
	float sw = 1.0 - pow(1.0 - pw, 2.5) + 0.15 * pw * pow(sin(3.14159 * pw), 2.0);
	float slump = smoothstep(0.0, 0.6, g.y);
	sw *= (1.0 + 0.12 * slump) * (1.0 - smoothstep(0.3, 1.0, g.y));
	vec3 o = vec3(v.x * sw, v.y * growth_scale(g), v.z * sw);
	float a = seed * 6.2832;
	float lean = 0.05 * sin(g.w * 1.9 + seed * 9.0) * sin(3.14159 * g.x) + 0.12 * slump;
	o.xz += vec2(cos(a), sin(a)) * lean * o.y;
	return o;
}
// --- end growth ---

varying vec3 v_world_normal;
varying vec3 v_obj_normal;
varying vec3 v_obj_pos;
varying vec3 v_up;
varying float v_seed;
varying float v_ash;
varying flat vec4 v_growth;

void vertex() {
	v_seed = fract(INSTANCE_CUSTOM.x);
	v_ash = clamp(INSTANCE_CUSTOM.y + ash_base, 0.0, 1.0);
	v_growth = growth_state(INSTANCE_CUSTOM);
	VERTEX = growth_vertex(VERTEX, v_growth, v_seed);
	v_up = normalize((MODEL_MATRIX * vec4(VERTEX, 1.0)).xyz);
	v_world_normal = normalize((MODEL_MATRIX * vec4(NORMAL, 0.0)).xyz);
	v_obj_normal = NORMAL;
	v_obj_pos = VERTEX;
}

void fragment() {
	vec3 world_pos = (INV_VIEW_MATRIX * vec4(VERTEX, 1.0)).xyz;
	vec3 up = normalize(world_pos);
	vec3 wn = normalize(v_world_normal);
	vec3 view_w = normalize((INV_VIEW_MATRIX * vec4(VIEW, 0.0)).xyz);
	float tip = COLOR.a;
	float phase = COLOR.g;
	// Stone wave 2b: COLOR.r is the across-face coordinate (0.1 .. 0.9; 0 = none, older meshes).
	float has_edge = step(0.05, COLOR.r);
	float across = clamp((COLOR.r - 0.1) / 0.8, 0.0, 1.0);
	// Each flat facet its own value: a hash of its (flat) normal in object space, so it turns with the instance.
	vec3 fn = normalize(v_obj_normal);
	float facet = fract(sin(dot(floor(fn * 7.0 + 0.5), vec3(12.9898, 78.233, 37.719)) + v_seed * 17.0) * 43758.5453);

	// Surface fibres plus a deeper, blurrier layer offset along the view (fake refraction depth).
	vec3 surf = texture(fibre_tex, UV).rgb;
	vec2 par = vec2(dot(VIEW, TANGENT), dot(VIEW, BINORMAL));
	vec3 deep = textureLod(fibre_tex, UV * 0.7 - par * depth_scale + phase, 3.0).rgb;
	// A second, sharper inner layer deeper still: the veins seen through the clear part, shifted by the view (cheap refraction).
	vec3 veins = textureLod(fibre_tex, UV * 1.3 + par * depth_scale * 2.2 + phase * 3.1, 1.0).rgb;
	float fres = pow(1.0 - clamp(dot(NORMAL, VIEW), 0.0, 1.0), 3.0);
	// Clear toward the tip: the deep layer (darker, cooler, the veins inside) shows more; milky toward the root.
	float clear = smoothstep(0.25, 0.95, tip) * clarity * has_edge;
	vec3 inner_col = deep * deep_color.rgb * 1.15;
	// The clear part: cool and light, with milky clouds drifting inside (the deep layer, brightened where it is light).
	float cloud = smoothstep(0.45, 0.8, dot(deep, vec3(0.333)));
	inner_col = mix(inner_col, mix(clear_color.rgb, milk_color.rgb * 1.1, cloud * 0.7), clear);
	// (the swatch's veins are its ochre lines: found by their warmth, red minus blue)
	inner_col = mix(inner_col, vein_color.rgb, smoothstep(0.13, 0.24, veins.r - veins.b) * vein_amount);
	vec3 col = mix(inner_col, surf * surface_color.rgb, mix(0.5, 0.12, clear) + 0.45 * fres);
	col *= 0.9 + 0.2 * v_seed;
	// (the clear part's facets differ more: some show the light through, some the dark ground below)
	float fv = facet_value * (1.0 + clear * 0.6);
	col *= mix(1.0, mix(1.0 - fv, 1.0 + fv * 0.6, facet * facet * (3.0 - 2.0 * facet)), has_edge);
	col = mix(col, milk_color.rgb * (0.85 + 0.3 * dot(surf, vec3(0.333))), pow(1.0 - tip, 1.5) * root_milk);
	// Bevelled, chipped edges: a narrow band along each facet's long edges (its width broken by noise along the blade) is brighter
	// and its normal bends over the edge, so the edges catch the light like the concept's ground crystal.
	float chip = texture(fibre_tex, vec2(across * 0.13 + phase, UV.y * 3.1)).g;
	float bw = bevel_width * (0.55 + 0.9 * chip);
	float e0 = 1.0 - smoothstep(0.0, bw, across);
	float e1 = smoothstep(1.0 - bw, 1.0, across);
	float edge = max(e0, e1) * has_edge * (1.0 - smoothstep(0.92, 1.0, tip) * 0.5);
	// Just inside the bright bevel a thin darker line (the edge refracting the ground), as glass edges read.
	float line_in = (smoothstep(bw * 0.9, bw * 1.3, across) - smoothstep(bw * 1.5, bw * 2.4, across)
			+ smoothstep(1.0 - bw * 2.4, 1.0 - bw * 1.5, across) - smoothstep(1.0 - bw * 1.3, 1.0 - bw * 0.9, across)) * has_edge * clear;
	col *= 1.0 - line_in * 0.35;
	col = mix(col, vec3(1.0, 0.99, 0.97), edge * 0.7);
	// Ash settles on upward facets and around the root. At the root it is a crust with a ragged line, not a fade.
	float crust_n = dot(texture(fibre_tex, UV * vec2(2.0, 0.6) + phase * 1.7).rgb, vec3(0.333));
	float crust_line = crust_height * (0.6 + 0.8 * crust_n);
	float crust = (1.0 - smoothstep(crust_line - 0.03, crust_line + 0.01, tip)) * has_edge;
	// (Wave 2b meshes: a dusting on the facets that face up, not a coat: at the sleeping site, ash_base 0.5 painted every blade grey.)
	float ash = clamp(v_ash * mix(smoothstep(0.2, 0.8, dot(wn, up)) + (1.0 - tip) * 0.6,
			smoothstep(0.45, 0.9, dot(wn, up)) * 0.6 + (1.0 - tip) * 0.12, has_edge), 0.0, 1.0);
	ash = max(ash, crust * crust_amount);
	ash = max(ash, smoothstep(0.0, 0.7, v_growth.y));
	col = mix(col, ash_color.rgb * mix(1.0, 0.82 + 0.3 * crust_n, crust), ash * 0.85);
	ALBEDO = col;
	ROUGHNESS = mix(mix(roughness, roughness * 0.5, clear), 0.9, ash);
	vec3 nm = texture(fibre_normal, UV).rgb * 2.0 - 1.0;
	nm.x += (e1 - e0) * bevel_bend * has_edge * (1.0 - ash);
	NORMAL_MAP = normalize(nm) * 0.5 + 0.5;
	NORMAL_MAP_DEPTH = 0.35 + 0.65 * edge;
	float ao = COLOR.b;
	AO = ao;
	AO_LIGHT_AFFECT = 0.3;
	vec3 sky = sky_ambient(world_pos, wn);
	EMISSION += ALBEDO * sky * ao;
	// Sky reflection on the facets (stronger where the blade is clear, and on the bevels).
	vec3 r = reflect(-view_w, wn);
	float refl = reflection * (1.0 + clear * 1.2 + edge * 2.0) * mix(1.0, 0.6 + 0.8 * facet, has_edge);
	EMISSION += sky_ambient(world_pos, r) * (fres + edge * 0.35) * refl * (1.0 - ash) * ao;
	// Sparkle: a few cleavage flakes inside catch the light as the view moves (tiny, cheap: one hash per 3D cell, in object space).
	vec3 sp = v_obj_pos * 14.0;
	vec3 cell = floor(sp);
	float h = fract(sin(dot(cell, vec3(127.1, 311.7, 74.7)) + floor(dot(view_w, vec3(3.1, 5.7, 4.3)) * 2.0) * 7.3 + phase * 91.0) * 43758.5453);
	float spark = step(1.0 - sparkle_density, h) * (1.0 - smoothstep(0.04, 0.16, length(fract(sp) - 0.5))) * (1.0 - ash) * has_edge;
	EMISSION += spark * sparkle * mix(vec3(1.0), sky_ambient(world_pos, wn) * 3.0, 0.3) * (0.4 + 0.6 * daylight(world_pos));

	// Inner glow: strongest at night, brighter toward the root, gently pulsing per crystal.
	float night = 1.0 - daylight(world_pos);
	float pulse = 1.0 + glow_pulse * sin(TIME * 0.6 + phase * 6.2832 + v_seed * 4.0);
	float inner = (0.45 + 0.55 * (1.0 - tip)) * (0.5 + 0.9 * dot(deep, vec3(0.333)));
	// fracture planes and fibres catch more of the light
	float lines = smoothstep(0.82, 0.97, dot(surf, vec3(0.333)));
	float g = mix(glow_day, glow_night, night) * pulse * (inner + lines * 0.8) * (1.0 - ash * 0.7);
	// Forming crystals glow brightly, most at the growing tips.
	g += (1.0 - v_growth.x) * smoothstep(0.0, 0.08, v_growth.x) * (0.8 + tip);
	EMISSION += glow_color.rgb * g * (0.45 + 0.55 * fres) * (1.0 - v_growth.y);
	BACKLIGHT = transmit_color.rgb * transmission * (1.0 - ash);
}

void light() {
	// M8 world: the planet shades its own night side (see foliage.gdshader).
	float shade = ATTENUATION;
	if (LIGHT_IS_DIRECTIONAL) shade *= smoothstep(-0.05, 0.05, dot(v_up, (INV_VIEW_MATRIX * vec4(LIGHT, 0.0)).xyz));
	float ndl = dot(NORMAL, LIGHT);
	DIFFUSE_LIGHT += clamp(ndl * 0.7 + 0.3, 0.0, 1.0) * shade * LIGHT_COLOR / PI;
	// Light passing through the blade.
	float through = pow(clamp(dot(VIEW, -LIGHT), 0.0, 1.0), 2.0);
	DIFFUSE_LIGHT += BACKLIGHT * (through * 0.7 + 0.15) * shade * LIGHT_COLOR / PI;
	// Sharp facet glints.
	vec3 h = normalize(LIGHT + VIEW);
	float a = ROUGHNESS * ROUGHNESS;
	float nh = clamp(dot(NORMAL, h), 0.0, 1.0);
	float d = a * a / (PI * pow(nh * nh * (a * a - 1.0) + 1.0, 2.0));
	SPECULAR_LIGHT += d * glint * clamp(ndl, 0.0, 1.0) * shade * LIGHT_COLOR * 0.25;
}
