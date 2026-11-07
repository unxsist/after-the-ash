// What leaf cards (foliage.gdshader) and the opaque crown bodies (foliage_blob.gdshader) share: their colour pipeline (tint, seasons, growth,
// ash), wind, growth, LOD and light. Premium asset pass: split out of foliage.gdshader so a crown's body and its cards can't drift apart.
#ifndef FOLIAGE_COMMON_INC
#define FOLIAGE_COMMON_INC

uniform vec4 tint : source_color = vec4(1.0);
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
uniform float calm_strength : hint_range(0.0, 1.0) = 0.45;
uniform vec4 dry_color : source_color = vec4(0.78, 0.74, 0.32, 1.0);
// Wind: displacement in meters at bend weight 1 and |wind| = 1.
uniform float wind_bend = 0.35;
uniform float wind_speed = 1.0;
uniform float flutter = 0.06;
// Premium: each lobe of a crown sways a little on its own (metres at |wind| = 1; CUSTOM0.w is the lobe's phase). Zero on the old assets.
uniform float lobe_sway = 0.0;
// Ash dusting (INSTANCE_CUSTOM.y, plus a base amount for always-dusty assets).
uniform vec4 ash_color : source_color = vec4(0.5, 0.5, 0.49, 1.0);
uniform float ash_base : hint_range(0.0, 1.0) = 0.0;
// M8 integration: a dying plant (the sacred tree until the First Rain heals it, Village.set_tree_decline): most of its
// cards gone one by one, what's left dry and faded.
uniform float decline : hint_range(0.0, 1.0) = 0.0;
// How much this plant follows the seasons (1 = broadleaf: autumn colour and winter leaf drop).
uniform float deciduous : hint_range(0.0, 1.0) = 0.0;
// Autumn colour of the species: < 0 = each tree picks deep red, burnt orange or gold; 0 = red,
// 0.5 = orange, 1 = gold (each tree and card varies a little around it).
uniform float autumn_pick : hint_range(-1.0, 1.0) = -1.0;
// Premium: how far the cards' own flutter reaches (metres; older assets: 30..80), and how much of the shadow map a card ignores. A crown's undersides
// and its dark side already come from AO and normals; at full strength the proxy's outline falls on its own cards as hard round stains.
uniform float flutter_begin = 30.0;
uniform float flutter_end = 80.0;
uniform float shadow_soften : hint_range(0.0, 1.0) = 0.0;
// Premium value grouping: the albedo is pushed warm where a crown is open (vertex AO high) and cool where it is shaded, like a painter's light and shadow.
uniform vec4 shade_warm : source_color = vec4(1.0);
uniform vec4 shade_cool : source_color = vec4(1.0);
// Premium: the concept's sunlit yellow-green, on what faces the sky while the sun is high: it fades before dusk, whose warm light would turn it mustard.
uniform vec4 sun_top_tint : source_color = vec4(1.0);
// Premium LOD, per instance: near and far meshes of a kind share a hand-over at lod_begin .. lod_begin + lod_fade metres, scaled by the quality
// preset (veg_lod_scale, set by Scatter): cards leave and arrive one by one (a dither at card scale), bodies and wood swap in the middle. lod_role
// (an instance uniform: unset in galleries): 0 off, -1 the near mesh, 1 the far mesh. What's out of range collapses in vertex() (no pixels, no
// overdraw), so Scatter's chunk-wide visibility ranges only have to cover the hand-over.
instance uniform float lod_role = 0.0;
uniform float lod_begin = 170.0;
uniform float lod_fade = 30.0;
global uniform float veg_lod_scale;

// --- Growth and withering (identical in foliage, bark, crystal and rock.gdshader) ---------------------
// INSTANCE_CUSTOM.x = growth seconds (integer part) + variation seed (fraction); .z = birth time and
// .w = time withering started, both in world_time seconds (0 = always grown / alive). world_time is a
// global uniform that Scatter advances every frame (shader TIME can't be set and wraps). All zeros
// (gallery, plain MeshInstance3D) = fully grown and alive.
global uniform float world_time;
// Season (0 = early spring, 0.25 summer, 0.5 autumn, 0.75 winter), set by TimeOfDay.
global uniform float season;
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

// A lobe's own slow sway on top of the tree's (CUSTOM0.w = the lobe's phase): cards and body move together.
vec3 lobe_offset(float lobe_phase, float bend, mat4 model, float seed, float time) {
	vec3 w = vec3(dot(wind, normalize(model[0].xyz)), dot(wind, normalize(model[1].xyz)),
			dot(wind, normalize(model[2].xyz)));
	float t = time * wind_speed * 0.85 + (lobe_phase + seed) * 6.2832;
	return (w * sin(t) + vec3(0.0, 0.5, 0.0) * length(wind) * sin(t * 1.37 + 1.0)) * lobe_sway * bend;
}

// x: how far this instance is through the near-to-far hand-over (0 = near mesh only, 1 = far mesh only).
float lod_mix(vec3 instance_pos, vec3 camera_pos) {
	float s = max(veg_lod_scale, 0.01);
	return (length(camera_pos - instance_pos) - lod_begin * s) / max(lod_fade * s, 0.001);
}

// Winter, growth and withering take a crown's opaque body with its leaves: how big it is (1 = full). Bodies shrink toward their lobe centres.
float body_scale(vec4 g, float seed) {
	float s_win = smoothstep(0.66, 0.78, season) * (1.0 - smoothstep(0.9, 0.99, season));
	float bare = deciduous * smoothstep(0.1, 0.75, s_win * (0.8 + seed * 0.35));
	float lead = 0.45 * smoothstep(6.0, 16.0, g.z);
	float grown = smoothstep(lead, lead + 0.45, g.x);
	float gone = 1.0 - smoothstep(0.1, 0.65, g.y);
	return (1.0 - bare) * grown * gone;
}

// The colour pipeline shared by cards and bodies. `card` is the vertex's G (per lobe and card), `calm` the distance's calming.
vec3 foliage_color(vec3 base, float card, float seed, float calm, vec4 g, float ash_amount, vec3 wn, vec3 up_dir, inout float turn, inout float dry, inout float ash) {
	vec3 col = base;
	col *= mix(vec3(1.0), sun_top_tint.rgb, smoothstep(0.12, 0.62, dot(up_dir, sun_direction)) * smoothstep(0.0, 0.75, dot(wn, up_dir)));
	float tex_l = dot(col, vec3(0.3, 0.59, 0.11));
	// Seasons: autumn colour from early to late.
	float s_aut = smoothstep(0.42, 0.56, season) * (1.0 - smoothstep(0.86, 0.97, season));
	float s_win = smoothstep(0.66, 0.78, season) * (1.0 - smoothstep(0.9, 0.99, season));
	float s_spr = 1.0 - smoothstep(0.04, 0.2, season) + smoothstep(0.96, 1.0, season);
	// Each tree picks its own autumn: deep red, burnt orange or gold (and leaves vary a little), or
	// follows its species (autumn_pick).
	vec3 a_red = vec3(0.62, 0.11, 0.05);
	vec3 a_orange = vec3(0.86, 0.38, 0.07);
	vec3 a_gold = vec3(0.88, 0.66, 0.13);
	vec3 autumn;
	if (autumn_pick < 0.0) {
		float pick = fract(seed * 3.7 + card * 0.15);
		autumn = pick < 0.3 ? a_red : (pick < 0.68 ? a_orange : a_gold);
	} else {
		float pick = clamp(autumn_pick + (seed - 0.5) * 0.3 + (card - 0.5) * 0.2, 0.0, 1.0);
		autumn = mix(mix(a_red, a_orange, smoothstep(0.1, 0.5, pick)), a_gold, smoothstep(0.55, 0.9, pick));
	}
	autumn *= 0.35 + tex_l * 1.25;
	turn = clamp(s_aut * 1.6 - 0.25 + (seed - 0.5) * 0.5 + (card - 0.5) * 0.3, 0.0, 1.0) * deciduous;
	col = mix(col, autumn, turn);
	col = mix(col, col * vec3(1.05, 1.12, 0.8), s_spr * 0.5 * deciduous);  // fresh spring green
	// What doesn't turn (meadow plants, ferns, conifers) still follows the year: fresher in spring, duller in winter.
	col = mix(col, col * vec3(1.03, 1.12, 0.85), s_spr * 0.45 * (1.0 - deciduous));
	col = mix(col, vec3(dot(col, vec3(0.3, 0.59, 0.11))) * vec3(1.12, 1.02, 0.78), s_win * 0.62 * (1.0 - deciduous));
	// Variation: per card (vertex G) and per instance (seed) toward dry yellow-green or deeper green.
	float v = (card - 0.5) * card_variation * (1.0 - 0.7 * calm) + (seed - 0.5) * hue_variation * 2.0;
	col = mix(col, col * dry_color.rgb * 1.6, clamp(v, 0.0, 1.0));
	col *= 1.0 + min(v, 0.0) * 1.2;
	// Fresh growth is lighter and yellower; withering leaves dry to brown, then grey.
	col = mix(col, col * vec3(1.06, 1.14, 0.72), (1.0 - g.x) * 0.6);
	dry = smoothstep(0.0, 0.45, g.y * (0.8 + 0.4 * card));
	float dl = dot(col, vec3(0.3, 0.59, 0.11));
	col = mix(col, mix(vec3(dl), vec3(0.46, 0.32, 0.16) * (0.55 + dl * 1.6), 0.75), dry);
	// Ash settles on the upward-facing leaves first.
	float lum = dot(col, vec3(0.3, 0.59, 0.11));
	ash = clamp(ash_amount * (0.75 + 0.5 * dot(wn, up_dir)), 0.0, 1.0) * 0.88;
	col = mix(col, ash_color.rgb * (0.6 + lum * 1.2), ash);
	if (decline > 0.0) {
		col = mix(col, mix(vec3(lum), vec3(0.5, 0.42, 0.28) * (0.5 + lum * 1.2), 0.6), decline);
	}
	return col;
}

#endif
