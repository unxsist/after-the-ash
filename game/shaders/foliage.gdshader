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
//
// Premium crowns (art/blender/veg_lobed.py): big cluster cards over an opaque body (foliage_blob.gdshader). CUSTOM0.xyz = the vertex minus the
// card's centre, CUSTOM1.xyz = the card's normal. card_billboard turns each card toward the camera by that fraction, so a crown's rim stays
// leafy from every side and no card is seen edge on; the normals come from the crown's smooth proxy, with the card's own normal only near
// the camera (near_card_normal, gone by normal_end metres), so a crown shades as calm lobes.
shader_type spatial;
render_mode cull_disabled, depth_draw_opaque, specular_disabled;

#include "res://shaders/include/planet_light.gdshaderinc"
#include "res://shaders/include/foliage_common.gdshaderinc"

uniform sampler2D albedo_tex : source_color, filter_linear_mipmap_anisotropic, repeat_disable;
uniform float alpha_cut : hint_range(0.05, 0.95) = 0.4;
// premium buildings: cards lying a few cm over a solid body (a roof's straw swaths) cast nothing: the body casts, or every card's edge draws a hard shadow on its neighbour.
uniform bool no_card_shadow = false;
// The cut sits at alpha_cut + alpha_edge: 0.5 is the silhouette of the ramp alpha (veg_process.py ISO).
uniform float alpha_edge : hint_range(0.0, 0.4) = 0.1;
// Coverage-preserving mips: alpha multiplier per mip level (veg_process.py measures them). All zero =
// unmeasured: fall back to raising alpha with the mip level by alpha_mip_boost.
uniform float alpha_mip_scale[12];
uniform float alpha_mip_boost : hint_range(0.0, 1.0) = 0.22;
// Colour mip bias (positive = calmer, softer leaves far away; the alpha keeps its own coverage).
uniform float mip_bias : hint_range(-1.0, 2.0) = 0.0;
// Premium cards (see the header). Zero on the older assets.
uniform float card_billboard : hint_range(0.0, 1.0) = 0.0;
uniform float near_card_normal : hint_range(0.0, 1.0) = 0.0;
uniform float normal_begin = 12.0;
uniform float normal_end = 40.0;
// How close to the camera leaves dissolve (metres; a body under the cards would show bare much further out than this).
uniform float near_fade_begin = 2.5;
uniform float near_fade_end = 7.0;
// Vegetation rollout, wave 2: a strip of species_strip one-species clumps side by side (veg_clusters.strip). Each instance takes one cell, picked
// from a smooth field over the planet species_size metres across, so a drift is one species and one colour. 0 = off (one image, as before).
uniform int species_strip = 0;
uniform float species_size = 16.0;

float species_hash(vec3 p) {
	return fract(sin(dot(p, vec3(127.1, 311.7, 74.7))) * 43758.5453);
}

// Smooth value noise, 0..1.
float species_field(vec3 p) {
	vec3 i = floor(p);
	vec3 f = p - i;
	f = f * f * (3.0 - 2.0 * f);
	return mix(mix(mix(species_hash(i), species_hash(i + vec3(1, 0, 0)), f.x), mix(species_hash(i + vec3(0, 1, 0)), species_hash(i + vec3(1, 1, 0)), f.x), f.y),
			mix(mix(species_hash(i + vec3(0, 0, 1)), species_hash(i + vec3(1, 0, 1)), f.x), mix(species_hash(i + vec3(0, 1, 1)), species_hash(i + vec3(1, 1, 1)), f.x), f.y), f.z);
}

varying vec3 v_up;
varying vec3 v_world_normal;
varying vec3 v_card_normal;
varying float v_seed;
varying float v_ash;
varying flat vec4 v_growth;

void vertex() {
	v_seed = fract(INSTANCE_CUSTOM.x);
	v_ash = clamp(INSTANCE_CUSTOM.y + ash_base, 0.0, 1.0);
	v_growth = growth_state(INSTANCE_CUSTOM);
	v_card_normal = vec3(0.0);
	if (card_billboard > 0.0) {
		// Minimal rotation of the card's plane toward the camera, around its centre (the camera in object space: uniform scale, so the
		// transpose of the rotation is enough for a direction).
		vec3 card_off = CUSTOM0.xyz;
		vec3 centre = VERTEX - card_off;
		vec3 a = CUSTOM1.xyz;
		vec3 to_cam = transpose(mat3(MODEL_MATRIX)) * (CAMERA_POSITION_WORLD - (MODEL_MATRIX * vec4(centre, 1.0)).xyz);
		vec3 b = normalize(mix(a, normalize(to_cam), card_billboard));
		float c = dot(a, b);
		if (c > -0.9) {
			vec3 axis = cross(a, b);
			VERTEX = centre + card_off * c + cross(axis, card_off) + axis * dot(axis, card_off) / (1.0 + c);
		}
		v_card_normal = normalize((MODEL_MATRIX * vec4(a, 0.0)).xyz);
	}
	VERTEX = growth_vertex(VERTEX, v_growth, v_seed);
	vec3 off = wind_offset(COLOR, MODEL_MATRIX, v_seed, TIME);
	float strength = length(wind);
	float t = TIME * wind_speed;
	float fl = sin(t * 6.3 + COLOR.g * 6.2832 + v_seed * 11.0) + 0.5 * sin(t * 10.1 + COLOR.g * 19.0);
	// M7: the fast per-card flutter fades out with distance. Far away (cards a few pixels big) it would only crawl under the temporal
	// resolve (FSR 2 / TAA); the slow sway stays.
	float vdist = length((MODELVIEW_MATRIX * vec4(VERTEX, 1.0)).xyz);
	off += NORMAL * fl * flutter * COLOR.a * (0.25 + strength) * (1.0 - smoothstep(flutter_begin, flutter_end, vdist));
	if (lobe_sway > 0.0) {
		off += lobe_offset(CUSTOM0.w, COLOR.r, MODEL_MATRIX, v_seed, TIME);
	}
	VERTEX += off * growth_scale(v_growth);
	if (lod_role != 0.0) {
		// The hand-over goes card by card, each at its own moment (CUSTOM1.w), the near mesh's cards leaving as the far mesh's arrive: a dither at
		// the scale of the cards, with no pixel-level screen door. A card out of its range collapses: no pixels, no overdraw.
		float m = lod_mix(MODEL_MATRIX[3].xyz, CAMERA_POSITION_WORLD);
		float h = fract(CUSTOM1.w + v_seed * 7.3);
		if ((lod_role < 0.0 && m >= h) || (lod_role > 0.0 && m < h)) {
			VERTEX = vec3(0.0);
		}
	}
	if (species_strip > 1) {
		// (value noise spreads its values toward the middle: stretched, so every cell gets a fair share)
		float n = clamp((species_field(MODEL_MATRIX[3].xyz / species_size) - 0.5) * 1.7 + 0.5, 0.0, 0.999);
		UV.x = (UV.x + floor(n * float(species_strip))) / float(species_strip);
	}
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
	if (no_card_shadow && IN_SHADOW_PASS) ALPHA = 0.0;  // premium buildings
	// Leaves right in front of the camera dissolve, so a low camera never sees only a wall of foliage.
	if (near_fade_end > 0.0) ALPHA *= smoothstep(near_fade_begin, near_fade_end, dist);  // premium buildings: end <= 0 turns it off (a roof's swaths must never dissolve)
	float calm = smoothstep(calm_begin, calm_end, dist);
	// Growing, the cards fill in from their opaque cores (on trees after the wood, in a varied order);
	// withering, they drop one by one.
	float card = COLOR.g;
	float lead = 0.45 * smoothstep(6.0, 16.0, v_growth.z);
	float f0 = lead * (0.3 + 0.7 * card);
	ALPHA *= smoothstep(f0, f0 + 0.3, v_growth.x) * (1.0 - smoothstep(0.35 + 0.45 * card, 0.55 + 0.45 * card, v_growth.y));
	// Winter: leaves dropping card by card.
	float s_win = smoothstep(0.66, 0.78, season) * (1.0 - smoothstep(0.9, 0.99, season));
	ALPHA *= 1.0 - deciduous * smoothstep(0.15 + card * 0.7, 0.3 + card * 0.7, s_win * (0.8 + v_seed * 0.35));
	if (decline > 0.0) {
		ALPHA *= 1.0 - smoothstep(0.0, 0.1, decline * 1.1 - fract(card * 3.7 + v_seed));
	}
	vec3 base = tex.rgb * tint.rgb * mix(shade_cool.rgb, shade_warm.rgb, smoothstep(0.2, 0.85, COLOR.b));
	// Far away the texture's leaf-to-leaf contrast and the per-card variation settle toward the mean, so
	// distant crowns read as calm masses lit by their bent normals instead of crawling speckle.
	vec3 mean = textureLod(albedo_tex, UV, 6.0).rgb * tint.rgb * mix(shade_cool.rgb, shade_warm.rgb, smoothstep(0.2, 0.85, COLOR.b));
	base = mix(base, mean, calm_strength * calm);
	vec3 wn = normalize(v_world_normal);
	if (near_card_normal > 0.0) {
		wn = normalize(wn + v_card_normal * near_card_normal * (1.0 - smoothstep(normal_begin, normal_end, dist)));
	}
	vec3 world_pos = (INV_VIEW_MATRIX * vec4(VERTEX, 1.0)).xyz;
	vec3 up = normalize(world_pos);
	float turn = 0.0;
	float dry = 0.0;
	float ash = 0.0;
	vec3 col = foliage_color(base, card, v_seed, calm, v_growth, v_ash, wn, up, turn, dry, ash);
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
	float shade = mix(ATTENUATION, 1.0, shadow_soften);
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
