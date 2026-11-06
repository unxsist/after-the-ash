// Leaf cards, grass, ferns and flowers: alpha-tested, two-sided, backlit translucency, wind.
//
// Vertex colours (baked by art/blender): R = bend weight (0 at the trunk base, 1 at the tips),
// G = flutter phase, B = ambient occlusion, A = card flutter weight (0 at the attachment).
// The mesh normals are bent outward from the crown / clump, so lighting uses them instead of the
// flat card normal and ignores back-face flipping.
// INSTANCE_CUSTOM.x = growth seconds + variation seed (fraction), .y = ash dusting 0..1, .z = birth time,
// .w = withering start (see "Growth and withering"; zeros are fine).
//
// M7 nature, anti-shimmer: the cutout's alpha is a soft distance-like ramp (art/tools/veg_process.py), and
// alpha_mip_scale holds per-mip multipliers measured on the texture's own mip chain so every mip keeps
// the coverage of mip 0 at the cut (leaves neither thin out nor swell far away). The cut is a plain
// alpha test at alpha_cut + alpha_edge (the ramp's edge), the same every frame, which TAA's jitter
// resolves into smooth, stable edges (M7 light: FSR 2 native AA on High and Ultra, TAA on Medium, SMAA on
// Low, no MSAA). No alpha to coverage: in Godot 4.7 a material that writes
// ALPHA_ANTIALIASING_EDGE goes to the transparent pass (no shadows, no depth prepass), see
// scene_shader_forward_clustered.cpp (has_base_alpha includes uses_alpha_antialiasing).
shader_type spatial;
render_mode cull_disabled, depth_draw_opaque, specular_disabled;

#include "res://shaders/include/planet_light.gdshaderinc"

uniform sampler2D albedo_tex : source_color, filter_linear_mipmap_anisotropic, repeat_disable;
uniform vec4 tint : source_color = vec4(1.0);
uniform float alpha_cut : hint_range(0.05, 0.95) = 0.4;
// The cut sits at alpha_cut + alpha_edge: 0.5 is the silhouette of the ramp alpha (veg_process.py ISO).
uniform float alpha_edge : hint_range(0.0, 0.4) = 0.1;
// Coverage-preserving mips: alpha multiplier per mip level (veg_process.py measures them). All zero =
// unmeasured: fall back to raising alpha with the mip level by alpha_mip_boost.
uniform float alpha_mip_scale[12];
uniform float alpha_mip_boost : hint_range(0.0, 1.0) = 0.22;
// Colour mip bias (positive = calmer, softer leaves far away; the alpha keeps its own coverage).
uniform float mip_bias : hint_range(-1.0, 2.0) = 0.0;
uniform vec4 translucency_color : source_color = vec4(0.62, 0.78, 0.18, 1.0);
uniform float translucency : hint_range(0.0, 3.0) = 1.4;
uniform float wrap : hint_range(0.0, 1.0) = 0.3;
uniform float sheen : hint_range(0.0, 1.0) = 0.06;
uniform float ambient_strength : hint_range(0.0, 2.0) = 1.0;
// Per-instance and per-card variation.
uniform float hue_variation : hint_range(0.0, 0.5) = 0.12;
uniform float card_variation : hint_range(0.0, 0.5) = 0.12;
// Per-card variation and texture contrast settle with distance (calmer far crowns, less crawl).
uniform float calm_begin = 25.0;
uniform float calm_end = 140.0;
uniform vec4 dry_color : source_color = vec4(0.78, 0.74, 0.32, 1.0);
// Wind: displacement in meters at bend weight 1 and |wind| = 1.
uniform float wind_bend = 0.35;
uniform float wind_speed = 1.0;
uniform float flutter = 0.06;
// Ash dusting (INSTANCE_CUSTOM.y, plus a base amount for always-dusty assets).
uniform vec4 ash_color : source_color = vec4(0.5, 0.5, 0.49, 1.0);
uniform float ash_base : hint_range(0.0, 1.0) = 0.0;
// M8 integration: a dying plant (the sacred tree until the First Rain heals it, Village.set_tree_decline): most of its
// cards gone one by one, what's left dry and faded.
uniform float decline : hint_range(0.0, 1.0) = 0.0;

// --- Growth and withering (identical in foliage, bark, crystal and rock.gdshader) ---------------------
// INSTANCE_CUSTOM.x = growth seconds (integer part) + variation seed (fraction); .z = birth time and
// .w = time withering started, both in world_time seconds (0 = always grown / alive). world_time is a
// global uniform that Scatter advances every frame (shader TIME can't be set and wraps). All zeros
// (gallery, plain MeshInstance3D) = fully grown and alive.
global uniform float world_time;
// Season (0 = early spring, 0.25 summer, 0.5 autumn, 0.75 winter), set by TimeOfDay.
global uniform float season;
// How much this plant follows the seasons (1 = broadleaf: autumn colour and winter leaf drop).
uniform float deciduous : hint_range(0.0, 1.0) = 0.0;
// Autumn colour of the species: < 0 = each tree picks deep red, burnt orange or gold; 0 = red,
// 0.5 = orange, 1 = gold (each tree and card varies a little around it).
uniform float autumn_pick : hint_range(-1.0, 1.0) = -1.0;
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

varying vec3 v_up;
varying vec3 v_world_normal;
varying float v_seed;
varying float v_ash;
varying flat vec4 v_growth;

vec3 wind_offset(vec4 col, mat4 model, float seed, float time) {
	// Object-space wind direction at world magnitude, so big instances bend further.
	vec3 w = vec3(dot(wind, normalize(model[0].xyz)), dot(wind, normalize(model[1].xyz)),
			dot(wind, normalize(model[2].xyz)));
	w.y = 0.0;
	float phase = seed * 6.2832 + dot(model[3].xyz, vec3(0.031, 0.017, 0.023));
	float t = time * wind_speed;
	float gust = 0.55 + 0.35 * sin(t * 0.37 + phase * 0.5) + 0.25 * sin(t * 0.93 + phase);
	float sway = gust + 0.18 * sin(t * 1.7 + phase * 2.3);
	float bend = col.r * col.r;
	vec3 off = w * bend * wind_bend * sway;
	off.y -= length(off) * 0.35 * col.r;  // branches dip a little as they swing
	return off;
}

void vertex() {
	v_seed = fract(INSTANCE_CUSTOM.x);
	v_ash = clamp(INSTANCE_CUSTOM.y + ash_base, 0.0, 1.0);
	v_growth = growth_state(INSTANCE_CUSTOM);
	VERTEX = growth_vertex(VERTEX, v_growth, v_seed);
	vec3 off = wind_offset(COLOR, MODEL_MATRIX, v_seed, TIME);
	float strength = length(wind);
	float t = TIME * wind_speed;
	float fl = sin(t * 6.3 + COLOR.g * 6.2832 + v_seed * 11.0) + 0.5 * sin(t * 10.1 + COLOR.g * 19.0);
	// M7: the fast per-card flutter fades out with distance. Vertex animation has no motion vectors, so
	// far away (cards a few pixels big) it would only crawl under the temporal resolve (FSR 2 / TAA);
	// the slow sway stays.
	float vdist = length((MODELVIEW_MATRIX * vec4(VERTEX, 1.0)).xyz);
	off += NORMAL * fl * flutter * COLOR.a * (0.25 + strength) * (1.0 - smoothstep(30.0, 80.0, vdist));
	VERTEX += off * growth_scale(v_growth);
	v_up = normalize((MODEL_MATRIX * vec4(VERTEX, 1.0)).xyz);
	v_world_normal = normalize((MODEL_MATRIX * vec4(NORMAL, 0.0)).xyz);
}

void fragment() {
	vec4 tex = texture(albedo_tex, UV, mip_bias);
	float dist = length(VERTEX);
	// Coverage-preserving alpha (see the header).
	float lod = clamp(textureQueryLod(albedo_tex, UV).y, 0.0, 11.0);
	float cover;
	if (alpha_mip_scale[0] > 0.0) {
		int l0 = int(floor(lod));
		cover = mix(alpha_mip_scale[l0], alpha_mip_scale[min(l0 + 1, 11)], fract(lod));
	} else {
		cover = 1.0 + lod * alpha_mip_boost;
	}
	ALPHA = tex.a * cover;
	ALPHA_SCISSOR_THRESHOLD = alpha_cut + alpha_edge;
	// Leaves right in front of the camera dissolve, so a low camera never sees only a wall of foliage.
	ALPHA *= smoothstep(2.5, 7.0, dist);
	float calm = smoothstep(calm_begin, calm_end, dist);
	// Growing, the cards fill in from their opaque cores (on trees after the wood, in a varied order);
	// withering, they drop one by one.
	float card = COLOR.g;
	float lead = 0.45 * smoothstep(6.0, 16.0, v_growth.z);
	float f0 = lead * (0.3 + 0.7 * card);
	ALPHA *= smoothstep(f0, f0 + 0.3, v_growth.x) * (1.0 - smoothstep(0.35 + 0.45 * card, 0.55 + 0.45 * card, v_growth.y));

	// Seasons: autumn colour from early to late, and leaves dropping card by card in winter.
	float s_aut = smoothstep(0.42, 0.56, season) * (1.0 - smoothstep(0.86, 0.97, season));
	float s_win = smoothstep(0.66, 0.78, season) * (1.0 - smoothstep(0.9, 0.99, season));
	float s_spr = 1.0 - smoothstep(0.04, 0.2, season) + smoothstep(0.96, 1.0, season);
	ALPHA *= 1.0 - deciduous * smoothstep(0.15 + card * 0.7, 0.3 + card * 0.7, s_win * (0.8 + v_seed * 0.35));

	if (decline > 0.0) {
		ALPHA *= 1.0 - smoothstep(0.0, 0.1, decline * 1.1 - fract(card * 3.7 + v_seed));
	}
	vec3 col = tex.rgb * tint.rgb;
	// Far away the texture's leaf-to-leaf contrast and the per-card variation settle toward the mean, so
	// distant crowns read as calm masses lit by their bent normals instead of crawling speckle.
	vec3 mean = textureLod(albedo_tex, UV, 6.0).rgb * tint.rgb;
	col = mix(col, mean, 0.45 * calm);
	float tex_l = dot(col, vec3(0.3, 0.59, 0.11));
	// Each tree picks its own autumn: deep red, burnt orange or gold (and leaves vary a little), or
	// follows its species (autumn_pick).
	vec3 a_red = vec3(0.62, 0.11, 0.05);
	vec3 a_orange = vec3(0.86, 0.38, 0.07);
	vec3 a_gold = vec3(0.88, 0.66, 0.13);
	vec3 autumn;
	if (autumn_pick < 0.0) {
		float pick = fract(v_seed * 3.7 + card * 0.15);
		autumn = pick < 0.3 ? a_red : (pick < 0.68 ? a_orange : a_gold);
	} else {
		float pick = clamp(autumn_pick + (v_seed - 0.5) * 0.3 + (card - 0.5) * 0.2, 0.0, 1.0);
		autumn = mix(mix(a_red, a_orange, smoothstep(0.1, 0.5, pick)), a_gold, smoothstep(0.55, 0.9, pick));
	}
	autumn *= 0.35 + tex_l * 1.25;
	float turn = clamp(s_aut * 1.6 - 0.25 + (v_seed - 0.5) * 0.5 + (card - 0.5) * 0.3, 0.0, 1.0) * deciduous;
	col = mix(col, autumn, turn);
	col = mix(col, col * vec3(1.05, 1.12, 0.8), s_spr * 0.5 * deciduous);  // fresh spring green
	// What doesn't turn (meadow plants, ferns, conifers) still follows the year: fresher in spring, duller in winter.
	col = mix(col, col * vec3(1.03, 1.12, 0.85), s_spr * 0.45 * (1.0 - deciduous));
	col = mix(col, vec3(dot(col, vec3(0.3, 0.59, 0.11))) * vec3(1.12, 1.02, 0.78), s_win * 0.62 * (1.0 - deciduous));
	// Variation: per card (vertex G) and per instance (seed) toward dry yellow-green or deeper green.
	float v = (COLOR.g - 0.5) * card_variation * (1.0 - 0.7 * calm) + (v_seed - 0.5) * hue_variation * 2.0;
	col = mix(col, col * dry_color.rgb * 1.6, clamp(v, 0.0, 1.0));
	col *= 1.0 + min(v, 0.0) * 1.2;
	// Fresh growth is lighter and yellower; withering leaves dry to brown, then grey.
	col = mix(col, col * vec3(1.06, 1.14, 0.72), (1.0 - v_growth.x) * 0.6);
	float dry = smoothstep(0.0, 0.45, v_growth.y * (0.8 + 0.4 * card));
	float dl = dot(col, vec3(0.3, 0.59, 0.11));
	col = mix(col, mix(vec3(dl), vec3(0.46, 0.32, 0.16) * (0.55 + dl * 1.6), 0.75), dry);
	// Ash settles on the upward-facing leaves first.
	vec3 wn = normalize(v_world_normal);
	vec3 world_pos = (INV_VIEW_MATRIX * vec4(VERTEX, 1.0)).xyz;
	vec3 up = normalize(world_pos);
	float lum = dot(col, vec3(0.3, 0.59, 0.11));
	float ash = clamp(v_ash * (0.75 + 0.5 * dot(wn, up)), 0.0, 1.0) * 0.88;
	col = mix(col, ash_color.rgb * (0.6 + lum * 1.2), ash);
	if (decline > 0.0) {
		col = mix(col, mix(vec3(lum), vec3(0.5, 0.42, 0.28) * (0.5 + lum * 1.2), 0.6), decline);
	}
	ALBEDO = col;
	ROUGHNESS = 0.8;
	NORMAL = normalize((VIEW_MATRIX * vec4(wn, 0.0)).xyz);
	float ao = COLOR.b;
	AO = ao;
	AO_LIGHT_AFFECT = 0.55;
	EMISSION += ALBEDO * sky_ambient(world_pos, wn) * ao * ambient_strength;
	BACKLIGHT = mix(mix(translucency_color.rgb, vec3(0.9, 0.5, 0.12), turn), vec3(0.75, 0.45, 0.12), dry) * translucency * (1.0 - ash * 0.8)
			* (1.0 - dry * 0.5);
}

void light() {
	// M8 world: the planet shades its own night side (terrain beyond the horizon never reaches the shadow map, so
	// without this, blossoms lit up salmon pink by the sun under the world, and all night long).
	float shade = ATTENUATION;
	if (LIGHT_IS_DIRECTIONAL) shade *= smoothstep(-0.05, 0.05, dot(v_up, (INV_VIEW_MATRIX * vec4(LIGHT, 0.0)).xyz));
	float ndl = dot(NORMAL, LIGHT);
	float diff = clamp((ndl + wrap) / (1.0 + wrap), 0.0, 1.0);
	diff *= diff * 0.6 + 0.4;
	DIFFUSE_LIGHT += diff * shade * LIGHT_COLOR / PI;
	// Light shining through the leaves toward the viewer.
	float through = pow(clamp(dot(VIEW, -LIGHT), 0.0, 1.0), 2.0);
	float back = clamp(-ndl * 0.5 + 0.5, 0.0, 1.0);
	DIFFUSE_LIGHT += BACKLIGHT * (through * (0.6 + 0.6 * back) + back * 0.2) * shade * LIGHT_COLOR / PI;
	vec3 h = normalize(LIGHT + VIEW);
	SPECULAR_LIGHT += pow(clamp(dot(NORMAL, h), 0.0, 1.0), 18.0) * sheen * clamp(ndl, 0.0, 1.0)
			* shade * LIGHT_COLOR / PI;
}
