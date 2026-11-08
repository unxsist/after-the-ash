// The fallen god's stone (sacred site: head, standing stones, dais, crag). Weathered limestone (object-space
// triplanar) over a baked sculpt (UV normal map), plus a per-mesh mask texture:
//   R = crack glow, G = ambient occlusion, B = cavity, A = carved glyphs.
// The head has a second mask (use_mask2): R = hair, G = rain streaks, B = bare carved face.
// Layers over the stone, in order: rain-darkened streaks, lichen, moss, ash.
// State, driven by SacredSite: `ash` dusting that crumbles away, `moss` creeping into the hollows, `lichen` waking in
// colour, and the glyph / crack light kindling behind a travelling ignition front (`ignite`, 0..1 along
// `ignite_mode`: 0 up the stone, 1 outward from `ignite_origin`, 2 inward toward it).
shader_type spatial;
render_mode cull_back, specular_schlick_ggx;

#include "res://shaders/include/planet_light.gdshaderinc"

uniform sampler2D stone_tex : source_color, filter_linear_mipmap_anisotropic, repeat_enable;
uniform sampler2D stone_normal : hint_normal, filter_linear_mipmap_anisotropic, repeat_enable;
uniform sampler2D baked_normal : hint_normal, filter_linear_mipmap_anisotropic, repeat_disable;
uniform sampler2D mask_tex : filter_linear_mipmap_anisotropic, repeat_disable;
uniform sampler2D mask2_tex : hint_default_black, filter_linear_mipmap_anisotropic, repeat_disable;
uniform sampler2D ash_tex : source_color, filter_linear_mipmap_anisotropic, repeat_enable;
uniform sampler2D ash_normal : hint_normal, filter_linear_mipmap_anisotropic, repeat_enable;
uniform sampler2D moss_tex : source_color, filter_linear_mipmap_anisotropic, repeat_enable;
uniform sampler2D moss_normal : hint_normal, filter_linear_mipmap_anisotropic, repeat_enable;
uniform sampler2D lichen_tex : source_color, hint_default_transparent, filter_linear_mipmap_anisotropic, repeat_enable;

uniform vec4 tint : source_color = vec4(1.0);
uniform float tex_scale = 0.42;          // limestone repeats per metre
uniform float detail_normal : hint_range(0.0, 2.0) = 0.55;
uniform float baked_strength : hint_range(0.0, 2.0) = 1.0;
uniform float roughness : hint_range(0.0, 1.0) = 0.82;
uniform float cavity_dark : hint_range(0.0, 1.0) = 0.55;
uniform float seed = 0.0;
uniform float use_mask2 = 0.0;
// Stone wave 2: the head's projection paint as a delighted value map (0.5 = no change; art/blender/sites/head_paint_test.py detail_map): its stains, rain tracks and cavity dirt, in the head's own keyed colour.
uniform sampler2D paint_tex : hint_default_white, filter_linear_mipmap_anisotropic, repeat_disable;
uniform float paint_amount = 0.0;
uniform float streaks = 0.55;            // how much old rain has darkened the steep faces
uniform vec3 streak_axis = vec3(0.0, 1.0, 0.0);  // the way water ran (object space, downhill reversed)

// --- state ---
uniform float ash : hint_range(0.0, 1.0) = 1.0;
uniform vec4 ash_color : source_color = vec4(0.86, 0.85, 0.83, 1.0);
uniform float moss : hint_range(0.0, 1.0) = 0.0;
uniform float moss_scale = 0.55;
uniform vec4 moss_tint : source_color = vec4(0.96, 1.0, 0.86, 1.0);
uniform float lichen : hint_range(0.0, 1.0) = 0.35;
uniform float lichen_scale = 0.3;
// 1 = stones stand upright (object Y is up, Y = 0 the ground); 0 for fallen pieces
uniform float upright = 1.0;
uniform float glyph_glow = 0.0;
uniform float crack_glow = 0.0;
uniform float ignite : hint_range(0.0, 1.0) = 1.0;
uniform int ignite_mode = 0;
uniform vec3 ignite_origin = vec3(0.0);
uniform float ignite_extent = 7.0;       // metres the front covers from 0 to 1
uniform float ignite_band = 0.9;         // width of the white-hot leading edge (m)
uniform vec4 glow_color : source_color = vec4(1.0, 0.74, 0.38, 1.0);
uniform vec4 deep_color : source_color = vec4(1.0, 0.6, 0.22, 1.0);   // the light's soft edge, amber
uniform vec4 hot_color : source_color = vec4(1.0, 0.95, 0.82, 1.0);
uniform float glow_energy = 3.4;
uniform float halo = 0.9;                // light spilling onto the stone around the glyphs
uniform float pulse = 0.0;               // awake: a slow wave of light along the glyphs
// premium stone (art/blender/sites/site_stone_chisel.py): the rebuilt stones' second mask has R = ledges, G = rain, B = edge wear. Off by default: the head's B means something else.
uniform float edge_wear : hint_range(0.0, 1.0) = 0.0;
uniform float top_bleach : hint_range(0.0, 1.0) = 0.0;
uniform vec4 rain_tint : source_color = vec4(0.62, 0.64, 0.66, 1.0);  // the rebuilt stones' rain runs ochre
uniform float ash_floor = 0.25;                                       // how much ash clings to a steep face: the rebuilt stones stay limestone
uniform float dead_moss = 0.0;   // stone wave 2: while the god sleeps, dry dead moss and dark stain in the hollows, the ledges and the foot (fades as the live moss comes)
uniform float ledge_moss = 0.0;                                       // moss prefers the ledges (mask2 R)
uniform float sat_dormant : hint_range(0.0, 1.0) = 1.0;               // the ring's stone keys to the ash while the god sleeps
uniform float sat_awake : hint_range(0.0, 1.0) = 1.0;                 // and warms as he wakes
uniform float ash_foot = 0.0;                                         // ash drifted up the foot of an upright stone
uniform float mask2_tone : hint_range(0.0, 1.0) = 0.0;                 // the dais: each flagstone its own value (mask2 A)
uniform float glyph_soften : hint_range(0.0, 1.0) = 0.0;              // the carving reads as a cut line, not paint: less cavity and AO inside the glyphs
uniform float foot_dark : hint_range(0.0, 1.0) = 0.0;                 // stone send-back: a darker, damp foot where an upright stone meets the ground (object y 0.25-0.9)
uniform float lichen_value : hint_range(0.0, 1.5) = 1.0;              // stone send-back: the crusts' value against the stone (below 1: dark crusts, value breakup)
uniform float top_streak : hint_range(0.0, 1.0) = 0.0;                // stone send-back: old rain stain running down from a standing stone's broken top
uniform float top_y = 6.0;                                            // the top of the stone, object y

varying vec3 v_obj;
varying vec3 v_obj_n;
varying vec3 v_world;

vec3 tri_sample(sampler2D t, vec3 p, vec3 w) {
	return texture(t, p.zy).rgb * w.x + texture(t, p.xz).rgb * w.y + texture(t, p.xy).rgb * w.z;
}

vec4 tri_sample4(sampler2D t, vec3 p, vec3 w) {
	return texture(t, p.zy) * w.x + texture(t, p.xz) * w.y + texture(t, p.xy) * w.z;
}

vec3 unpack_normal(vec4 c, float strength) {
	vec2 xy = c.xy * 2.0 - 1.0;
	return vec3(xy * strength, sqrt(max(0.0, 1.0 - dot(xy, xy))));
}

vec3 tri_normal(sampler2D t, vec3 p, vec3 n, vec3 w, float strength) {
	vec3 tx = unpack_normal(texture(t, p.zy), strength);
	vec3 ty = unpack_normal(texture(t, p.xz), strength);
	vec3 tz = unpack_normal(texture(t, p.xy), strength);
	tx = vec3(tx.xy + n.zy, abs(tx.z) * n.x);
	ty = vec3(ty.xy + n.xz, abs(ty.z) * n.y);
	tz = vec3(tz.xy + n.xy, abs(tz.z) * n.z);
	return normalize(tx.zyx * w.x + ty.xzy * w.y + tz.xyz * w.z);
}

// Where the ignition front is for this point (metres along the front's path).
float front_dist(vec3 p) {
	if (ignite_mode == 0) {
		return p.y;
	} else if (ignite_mode == 1) {
		return length(p - ignite_origin);
	}
	return ignite_extent - length((p - ignite_origin).xz);
}

void vertex() {
	v_obj = VERTEX;
	v_obj_n = NORMAL;
	v_world = (MODEL_MATRIX * vec4(VERTEX, 1.0)).xyz;
}

void fragment() {
	mat3 m = mat3(MODEL_MATRIX[0].xyz, MODEL_MATRIX[1].xyz, MODEL_MATRIX[2].xyz);
	mat3 mn = mat3(normalize(m[0]), normalize(m[1]), normalize(m[2]));
	vec3 ng = normalize(v_obj_n);
	vec3 w = pow(abs(ng), vec3(4.0));
	w /= w.x + w.y + w.z;
	vec4 mk = texture(mask_tex, UV);
	float ao = mk.g;
	float cav = mk.b;
	vec4 mk2 = texture(mask2_tex, UV) * use_mask2;
	float hair = mk2.r;

	// baked sculpt (tangent space) as the base normal, in object space
	vec3 nb = unpack_normal(texture(baked_normal, UV), baked_strength);
	vec3 nb_view = normalize(TANGENT * nb.x + BINORMAL * nb.y + NORMAL * nb.z);
	vec3 n0 = normalize(transpose(mn) * (INV_VIEW_MATRIX * vec4(nb_view, 0.0)).xyz);

	vec3 p = v_obj * tex_scale + seed * 13.0;
	vec3 col = tri_sample(stone_tex, p, w) * tint.rgb;
	// broad variation: warm and cool drifts over metres, so a big surface never looks like one repeating tile
	vec3 big = tri_sample(stone_tex, p * 0.11 + 2.3, w);
	float big_l = dot(big, vec3(0.333));
	col *= 0.72 + 0.56 * big_l;
	col *= mix(vec3(0.94, 0.97, 1.04), vec3(1.05, 1.0, 0.92), smoothstep(0.42, 0.62, big_l));
	col = mix(vec3(dot(col, vec3(0.3, 0.59, 0.11))), col, mix(sat_awake, sat_dormant, ash));
	col *= 1.0 - cavity_dark * smoothstep(0.05, 0.6, cav) * (1.0 - glyph_soften * mk.a);
	col *= 1.0 + (texture(paint_tex, UV).r - 0.5) * 2.0 * paint_amount;
	ao = mix(ao, 1.0, glyph_soften * mk.a);
	// the hair of the head is worn darker between its locks
	col *= 1.0 - hair * 0.14;

	vec3 world_pos = v_world;
	vec3 up = normalize(world_pos);
	vec3 wn_geo = normalize(mn * n0);
	float facing = dot(wn_geo, up);
	float ground = upright * (1.0 - smoothstep(-0.2, 1.4, v_obj.y));
	// premium stone: pale worn edges, sun-bleached tops: the value groups that read from the game camera
	col = mix(col, col * vec3(1.3, 1.27, 1.2) + vec3(0.025), smoothstep(0.35, 0.85, facing) * top_bleach);
	col = mix(col, col * 1.32 + vec3(0.04), mk2.b * edge_wear);
	col *= 1.0 + (mk2.a - 0.5) * mask2_tone;

	// rain: long streaks down steep faces, dark and a little cool, starting under whatever juts out
	float along = dot(v_obj, streak_axis);
	vec2 streak_uv = vec2((v_obj.x * ng.z - v_obj.z * ng.x) * 0.9 + v_obj.x * 0.11 + seed * 7.0, along * 0.035);
	float rain = texture(stone_tex, streak_uv).g;
	rain = smoothstep(0.50, 0.66, rain + (0.5 - big_l) * 0.3);
	rain = max(rain * (1.0 - smoothstep(0.1, 0.85, abs(facing))), mk2.g * 0.55 * (1.0 - hair));
	col *= mix(vec3(1.0), rain_tint.rgb, rain * streaks);
	// under the broken top: long dark stains of different lengths, strongest high up, on the steep faces only
	float tstreak = texture(stone_tex, vec2(streak_uv.x * 1.7 + 0.31, 0.2 + seed)).r;
	float reach_down = 0.6 + 2.6 * tstreak;
	float under_top = smoothstep(top_y - reach_down, top_y - 0.15, v_obj.y) * (1.0 - smoothstep(0.35, 0.8, facing));
	float tst = smoothstep(0.45, 0.62, tstreak + (big_l - 0.5) * 0.25) * under_top * top_streak * upright;
	col *= mix(vec3(1.0), rain_tint.rgb * vec3(0.8, 0.78, 0.76), tst);

	vec3 n_obj = tri_normal(stone_normal, p, n0, w, detail_normal);

	// lichen: drifts of crust on the sunny, rain-free faces; it wakes in colour with the god (grey while he sleeps)
	vec4 lc = tri_sample4(lichen_tex, v_obj * lichen_scale + seed * 3.0, w);
	float lichen_big = smoothstep(0.42, 0.60, dot(tri_sample(stone_tex, p * 0.055 + 5.1, w), vec3(0.333)));
	float lichen_m = smoothstep(0.35, 0.8, lc.a) * lichen_big * (0.4 + 0.6 * smoothstep(-0.2, 0.3, facing)) * (1.0 - hair * 0.5);
	vec3 lc_col = mix(vec3(dot(lc.rgb, vec3(0.333))) * vec3(0.92, 0.9, 0.86), lc.rgb, lichen) * lichen_value;
	col = mix(col, lc_col, lichen_m * (0.35 + 0.65 * lichen));

	// moss: hollows, upward faces, the foot of the stones and the hair, spreading in patches with a broken edge
	vec3 mp = v_obj * moss_scale;
	vec3 moss_c = tri_sample(moss_tex, mp, w) * moss_tint.rgb;
	float moss_l = dot(moss_c, vec3(0.333));
	float mn_big = dot(tri_sample(moss_tex, mp * 0.09 + 0.4, w), vec3(0.333));
	float patches = smoothstep(0.30, 0.46, mn_big + (big_l - 0.5) * 0.35);
	float moss_site = cav * 0.85 + max(facing, 0.0) * 0.22 + ground * 0.7 + hair * 0.35 + patches * 0.62 + (moss_l - 0.32) * 0.75 - (1.0 - ao) * 0.1 + mk2.r * ledge_moss;
	float moss_m = smoothstep(1.32 - moss * 0.86, 1.42 - moss * 0.86, moss_site) * step(0.001, moss);

	// ash: lies on top and in the hollows; it crumbles away in patches as the stone wakes
	vec3 ap = v_obj * 0.3;
	vec3 ash_t = tri_sample(ash_tex, ap, w) * ash_color.rgb;
	float an = dot(tri_sample(ash_tex, ap * 0.37 + 1.7, w), vec3(0.333));
	float lies = smoothstep(-0.25, 0.55, facing + cav * 0.8 + (an - 0.5) * 0.7) * 0.85 + ash_floor + ash_foot * smoothstep(0.1, 0.9, ground + (an - 0.5) * 0.5);
	float crumble = smoothstep(an * 0.7 + 0.15, an * 0.7 + 0.3, ash * 1.1);
	float ash_m = clamp(lies * crumble, 0.0, 1.0);
	col = mix(col, moss_c * (0.82 + 0.3 * smoothstep(0.1, 0.6, ao)), moss_m * (1.0 - ash_m));
	float dead_m = smoothstep(1.18 - dead_moss * 0.62, 1.34 - dead_moss * 0.62, moss_site) * dead_moss * (1.0 - moss) * (1.0 - moss_m);
	col = mix(col, ash_t, ash_m);
	// (the dormant stones lie under ash almost everywhere: the stain shows through it as damp, darker grit)
	col = mix(col, col * vec3(0.66, 0.62, 0.55) * (0.75 + 0.5 * moss_l), dead_m * (1.0 - ash_m * 0.45));
	// the foot: damp and in the ground's shadow, so the ring doesn't melt into the pale ash around it
	float foot = foot_dark * upright * (1.0 - smoothstep(0.25, 0.9, v_obj.y + (an - 0.5) * 0.3));
	col *= 1.0 - foot;
	vec3 n_ash = tri_normal(ash_normal, ap * 3.0, n0, w, 0.5);
	vec3 n_moss = tri_normal(moss_normal, mp, n0, w, 0.9);
	n_obj = normalize(mix(n_obj, n_moss, moss_m));
	n_obj = normalize(mix(n_obj, n_ash, ash_m * 0.8));

	vec3 wn = normalize(mn * n_obj);
	NORMAL = normalize((VIEW_MATRIX * vec4(wn, 0.0)).xyz);
	ALBEDO = col;
	ROUGHNESS = mix(roughness, 0.95, max(moss_m, ash_m));
	float ao_c = ao * mix(1.0, 0.6, ground) * (1.0 - foot * 0.6);
	AO = ao_c;
	AO_LIGHT_AFFECT = 0.4;
	EMISSION = ALBEDO * sky_ambient(world_pos, wn) * ao_c;
	// a soft sheen where the low sun catches the moss's fuzz
	float ndv = clamp(dot(normalize(NORMAL), normalize(VIEW)), 0.0, 1.0);
	BACKLIGHT = moss_c * 0.25 * moss_m;
	EMISSION += moss_c * moss_m * pow(1.0 - ndv, 3.0) * sky_ambient(world_pos, wn) * 1.2;

	// glyph and crack light, behind the ignition front. Three depths, so it reads as light in a groove, not paint:
	// a soft amber edge, the gold body, and a narrow hot core.
	float fd = front_dist(v_obj);
	float front = ignite * (ignite_extent + ignite_band) - ignite_band * 0.5;
	float lit = 1.0 - smoothstep(front - 0.25, front + 0.1, fd);
	float hot = smoothstep(front - ignite_band, front, fd) * lit;
	float wave = 1.0 + pulse * (0.35 * sin(TIME * 1.3 - fd * 0.9 + seed * 6.0) + 0.15 * sin(TIME * 0.37 + seed * 3.0));
	float cleared = 1.0 - ash_m * 0.85;
	float gl = max(smoothstep(0.08, 0.7, mk.a) * glyph_glow, smoothstep(0.06, 0.62, mk.r) * crack_glow);
	float core = max(smoothstep(0.6, 0.98, mk.a) * glyph_glow, smoothstep(0.55, 0.95, mk.r) * crack_glow);
	vec3 gcol = mix(deep_color.rgb, glow_color.rgb, smoothstep(0.1, 0.7, gl));
	gcol = mix(gcol, hot_color.rgb, clamp(hot * 1.4 + core * 0.35, 0.0, 1.0));
	EMISSION += gcol * (gl + core * 0.7) * lit * wave * cleared * glow_energy * (1.0 + hot * 1.8);
	// the soft spill of that light on the surrounding stone (wide mip of the masks)
	vec4 wide = textureLod(mask_tex, UV, 4.5);
	float spill = (smoothstep(0.0, 0.25, wide.a) * glyph_glow + smoothstep(0.0, 0.25, wide.r) * crack_glow) * lit * wave;
	EMISSION += ALBEDO * mix(deep_color.rgb, glow_color.rgb, 0.5) * spill * halo * glow_energy * 0.22;
}
