// Planet terrain. Chunks are flat grids placed on a cube face and displaced from the height cubemap
// (see Terrain.gd). Ground materials blend from the surface cubemap: ash, life, moisture, crystals.
// On top of the material blend: level rock strata on cliffs, wind-built dunes and crusts on the ash
// plains, and the shore (wet sand, swash and foam in step with the sea's breaking waves, tide pools).
// Milestone 7 (ground): a sample budget per quality preset (the strongest 2-4 layers per pixel, one planar
// projection for most pixels), triplanar cliffs, detail normals up close, macro variation far off, wet
// ground and puddles that mirror the sky, rain ripples, and caustics under rivers and lakes. The soaked look
// keys on the dynamics' cover state (cover.a, damp soil), and a root bridge's deck (cover.g) is land.
shader_type spatial;
render_mode cull_back, depth_draw_opaque;

#include "res://shaders/include/planet_light.gdshaderinc"
#include "res://shaders/terrain/terrain_common.gdshaderinc"
#include "res://shaders/include/cover.gdshaderinc"  // M7 cover (dynamics)

global uniform float season;

uniform samplerCube height_map : filter_linear, repeat_disable;
uniform samplerCube surface_map : filter_linear, repeat_disable;
// Live simulation (Milestone 2): lava (depth, temperature) and surface2 (basalt, wet, heat, lava).
uniform bool live = false;
uniform samplerCube lava_map : filter_linear, repeat_disable;
uniform samplerCube surface2_map : filter_linear, repeat_disable;
// M7: the simulated water depth (m), for puddles, wet banks and caustics under rivers and lakes.
uniform bool has_water = false;
uniform samplerCube water_map : filter_linear, repeat_disable;
uniform float texel_angle = 0.003068;
// 0 = normal, 1 = surface data (ash, life, moisture), 2 = layer weights (ash, rock, sand),
// 3 = raw ash sample, 4 = v2 zones (red: cliff/strata, green: shore wet/swash, blue: dunes),
// 5 = M7 wetness (blue: wet, cyan: puddles), 6 = M7 layers blended per pixel (1 red .. 4 white),
// 7 = M7 cover (red: marsh, green: roots, blue: above the sea, grey lift: a bridge deck),
// 8 = M8 unlit: the sim wetness (red), a thin water film (green), moisture (blue), 9 = M8 unlit: cover damp, marsh, roots
uniform int debug_view = 0;

// M7: GameSettings.quality (Terrain.gd sets it): 0 low, 1 medium, 2 high, 3 ultra. Texture lookups per
// pixel away from lava (M6: 23 fixed + ~14 typical / 72 worst for the layers, every tier):
//   fixed: centre height, surface, surface2, lava, water (5) + 1-texel normal (4); medium and up add the
//          3-texel normal (4): low 9, medium/high/ultra 13 (+4 / +8 next to lava)
//   cover: one here (damp, roots: bridge decks) and one inside the cover include (2)
//   layers (2 per projection per tile scale; typical = 2 layers, one projection, one scale / worst):
//     low:    at most 2 layers, a narrow axis blend, half-size textures (mip +1)       4-8 / 16
//     medium: at most 3 layers                                                        4-8 / 24
//     high:   at most 3 layers, triplanar cliffs, detail (+2) within 22 m             6-10 / 38
//     ultra:  at most 4 layers, near tiles to 46 m, detail within 40 m                 6-12 / 50
//   caustics under water are noise (no lookups): none on low, one web on medium, two on high and ultra.
uniform int quality = 2;

// Ground material layers (see game/assets/textures/terrain/materials.json for the order):
// 0 ash, 1 rock, 2 grass, 3 soil, 4 sand, 5 riverbed, 6 moss, 7 ash_crust, 8 basalt,
// 9 cliff, 10 wet_sand, 11 pebbles, 12 shore_rock, 13 mud, 14 forest_floor, 15 meadow, 16 burnt
uniform bool use_textures = false;
uniform sampler2DArray albedo_array : source_color, filter_linear_mipmap_anisotropic, repeat_enable;
uniform sampler2DArray normal_array : hint_normal, filter_linear_mipmap_anisotropic, repeat_enable;
// M8 world: the dead land's large-scale look: a GPT-image aerial of wind-combed ash (colour, MACRO_TILE m per tile, its
// flowing streaks along the prevailing wind) and a normal map derived from it, which breaks up the dough-smooth hills.
uniform sampler2D ash_macro : source_color, filter_linear_mipmap_anisotropic, repeat_enable;
uniform sampler2D ash_macro_n : hint_normal, filter_linear_mipmap_anisotropic, repeat_enable;
uniform bool has_ash_macro = false;
const float MACRO_TILE = 170.0;
const int LAYERS = 17;
// Meters of ground per texture tile, normal-map strength and albedo scale, per layer
// (tile sizes from materials.json; ash is pale in the source and toned down to read against clouds).
const float tile_m[17] = {5.0, 9.0, 4.0, 4.0, 5.0, 3.0, 3.0, 5.0, 5.0, 10.0, 4.0, 2.5, 4.0, 3.0, 3.0, 4.0, 5.0};
const float normal_strength[17] = {0.55, 1.1, 0.7, 0.8, 0.7, 1.0, 0.8, 1.0, 1.0, 1.2, 0.6, 1.0, 1.1, 0.8, 0.8, 0.7, 0.9};
// (M8 world: ash from 0.44 and crust from 0.75: pale, luminous dead land, like the loading art; flat mid-grey was the drab of it.)
const float albedo_scale[17] = {0.74, 0.95, 1.05, 1.0, 0.8, 1.0, 1.0, 1.02, 1.0, 1.0, 1.0, 1.0, 1.0, 1.0, 1.0, 1.05, 1.0};
// How much a layer darkens when soaked (porous sand, soil and ash a lot, rock and pebbles less).
const float porosity[17] = {0.75, 0.4, 0.45, 0.7, 0.7, 0.35, 0.4, 0.6, 0.35, 0.4, 0.3, 0.35, 0.3, 0.3, 0.5, 0.45, 0.6};
// Far away a layer is sampled with tiles this many times larger: detail at the scale the eye can see,
// and no visible repetition (the near scale fades out between near_end and far_start meters, see fragment).
const float far_mult[17] = {4.0, 3.0, 4.0, 4.0, 4.0, 4.0, 4.0, 5.0, 4.0, 3.0, 4.0, 3.0, 3.0, 4.0, 4.0, 4.0, 4.0};
// Beyond VFAR_START the far tiles grow four times again (high and orbit views).
const float VFAR_START = 220.0;
const float VFAR_END = 420.0;
// Detail normals (high and ultra): the dominant layer again at this many times its density.
const float DETAIL_MULT = 5.3;
// Stand-ins while a newer texture array (fewer slices) is loaded: cliff -> rock, wet sand -> sand, ...
const int substitute[17] = {0, 1, 2, 3, 4, 5, 6, 7, 8, 1, 4, 5, 1, 3, 6, 2, 7};

instance uniform float face_index;
instance uniform vec4 face_rect; // s0, t0, size (all in face st), skirt depth (m)
// Level of detail: x = quads per chunk side, y/z = distance where vertices start/finish morphing
// into the next coarser grid (z = 0: no morph). Fully morphed, a chunk matches its coarser
// neighbour exactly, so switching levels never moves the ground (CDLOD, Strugar 2010).
instance uniform vec4 lod_info;

varying vec3 v_dir;
varying vec3 v_world;
varying float v_cloud;
// The lit normal and roughness, handed from fragment() to light(). NORMAL and ROUGHNESS stay cheap: with SSAO or
// SSIL on, Forward+ runs fragment() in the depth prepass too, for NORMAL and ROUGHNESS only, and everything
// they depend on. This way the prepass needs only the height taps (about 2 ms saved at 1440p on an RX 9070 XT,
// a fifth of the frame on High), and the screen-space effects get the ground's true shape without the noise of
// the detail normals.
varying vec3 v_lit_normal;
varying float v_lit_rough;

vec3 cube_dir(int face, vec2 st) {
	float a = st.x * 2.0 - 1.0;
	float b = st.y * 2.0 - 1.0;
	if (face == 0) return vec3(1.0, -b, -a);
	if (face == 1) return vec3(-1.0, -b, a);
	if (face == 2) return vec3(a, 1.0, b);
	if (face == 3) return vec3(a, -1.0, -b);
	if (face == 4) return vec3(a, -b, 1.0);
	return vec3(-a, -b, -1.0);
}

float ground_h(vec3 d) {
	float h = textureLod(height_map, d, 0.0).r;
	if (live) h += textureLod(lava_map, d, 0.0).r;
	return h;
}

void vertex() {
	int face = int(face_index + 0.5);
	vec2 uv = UV;
	if (lod_info.z > 0.0) {
		vec3 d0 = normalize(cube_dir(face, face_rect.xy + uv * face_rect.z));
		vec3 p0 = d0 * (planet_radius + ground_h(d0));
		float k = clamp((distance(p0, CAMERA_POSITION_WORLD) - lod_info.y) / (lod_info.z - lod_info.y), 0.0, 1.0);
		// Odd grid vertices slide onto their even neighbour: the grid becomes the coarser one.
		vec2 g = round(uv * lod_info.x);
		uv = (g - fract(g * 0.5) * 2.0 * k) / lod_info.x;
	}
	vec2 st = face_rect.xy + uv * face_rect.z;
	vec3 d = normalize(cube_dir(face, st));
	float h = ground_h(d) - COLOR.r * face_rect.w;
	VERTEX = d * (planet_radius + h);
	NORMAL = d;
	v_dir = d;
	v_world = VERTEX;
	// Cloud shadows are tens of meters across: per vertex is plenty (M7: saves two lookups per pixel).
	v_cloud = cloud_shadow(VERTEX);
}

// Height in the fragment shader: lava only where there is some nearby (M7: saves a lookup per tap).
float ground_hf(vec3 d, bool lava) {
	float h = textureLod(height_map, d, 0.0).r;
	if (lava) h += textureLod(lava_map, d, 0.0).r;
	return h;
}

// Ground normal from the height map, `texels` apart, and the Laplacian there (mean of the four
// neighbours minus the centre: > 0 in hollows and gullies, < 0 on ridges and crests).
vec3 ground_normal(vec3 d, float texels, float hc, bool lava, out float lap) {
	vec3 t = normalize(cross(d, abs(d.y) < 0.99 ? vec3(0.0, 1.0, 0.0) : vec3(1.0, 0.0, 0.0)));
	vec3 b = cross(d, t);
	float e = texel_angle * texels;
	vec3 dl = normalize(d - t * e);
	vec3 dr = normalize(d + t * e);
	vec3 dd = normalize(d - b * e);
	vec3 du = normalize(d + b * e);
	float hl = ground_hf(dl, lava);
	float hr = ground_hf(dr, lava);
	float hd = ground_hf(dd, lava);
	float hu = ground_hf(du, lava);
	lap = (hl + hr + hd + hu) * 0.25 - hc;
	vec3 n = normalize(cross(dr * (planet_radius + hr) - dl * (planet_radius + hl), du * (planet_radius + hu) - dd * (planet_radius + hd)));
	return dot(n, d) < 0.0 ? -n : n;
}

int layer_slot(int layer) {
	return layer < textureSize(albedo_array, 0).z ? layer : substitute[layer];
}

// One planar projection of a layer: q = position in the projection plane (already scaled), A/B = the
// world directions of the plane's axes, rot = the image's U axis in (A, B) coordinates (turns oriented
// textures such as wind ripples). Uses explicit gradients because it runs inside branches, where implicit
// derivatives are undefined and mip selection breaks.
void tri_proj(float L, float nstr, vec2 q, vec2 qx, vec2 qy, vec3 A, vec3 B, vec2 rot, float wgt,
		inout vec4 alb, inout vec3 nx, inout float r) {
	vec2 rp = vec2(-rot.y, rot.x);
	vec2 uv = vec2(dot(q, rot), dot(q, rp));
	vec2 gx = vec2(dot(qx, rot), dot(qx, rp));
	vec2 gy = vec2(dot(qy, rot), dot(qy, rp));
	vec4 c = textureGrad(albedo_array, vec3(uv, L), gx, gy);
	vec4 t = textureGrad(normal_array, vec3(uv, L), gx, gy);
	vec2 tn = (t.xy * 2.0 - 1.0) * nstr;
	// OpenGL normal maps: +Y points up the image, i.e. against +V.
	vec3 ud = A * rot.x + B * rot.y;
	vec3 vd = A * rp.x + B * rp.y;
	alb += c * wgt;
	nx += (ud * tn.x - vd * tn.y) * wgt;
	r += t.a * wgt;
}

// Planar projection along world axis `ax` (0 x, 1 y, 2 z): the position in the plane, its screen-space
// gradients, and the world directions of the plane's axes.
void axis_plane(int ax, vec3 p, vec3 dpdx, vec3 dpdy, out vec2 q, out vec2 qx, out vec2 qy, out vec3 A, out vec3 B) {
	if (ax == 0) {
		q = p.zy; qx = dpdx.zy; qy = dpdy.zy; A = vec3(0.0, 0.0, 1.0); B = vec3(0.0, 1.0, 0.0);
	} else if (ax == 1) {
		q = p.xz; qx = dpdx.xz; qy = dpdy.xz; A = vec3(1.0, 0.0, 0.0); B = vec3(0.0, 0.0, 1.0);
	} else {
		q = p.xy; qx = dpdx.xy; qy = dpdy.xy; A = vec3(1.0, 0.0, 0.0); B = vec3(0.0, 1.0, 0.0);
	}
}

// One flat (top-down) projection of a layer. Ash ripples run across the prevailing wind: the y projection
// turns the image with the wind as it appears in that plane (a constant, so nothing swims).
void flat_proj(int layer, float L, float scale, int ax, vec3 p, vec3 dpdx, vec3 dpdy, float wgt,
		inout vec4 alb, inout vec3 nx, inout float r) {
	vec2 q;
	vec2 qx;
	vec2 qy;
	vec3 A;
	vec3 B;
	axis_plane(ax, p, dpdx, dpdy, q, qx, qy, A, B);
	vec2 rot = (layer == 0 && ax == 1) ? normalize(vec2(PREVAILING_WIND.x, PREVAILING_WIND.z)) : vec2(1.0, 0.0);
	tri_proj(L, normal_strength[layer], q * scale, qx * scale, qy * scale, A, B, rot, wgt, alb, nx, r);
}

// One side projection of a cliff layer: V follows the height (up the planet), so strata stay level
// everywhere on the sphere; U runs along world axis S (across the direction the cliff faces).
void side_proj(int layer, float L, float scale, vec3 S, vec3 p, vec3 up, vec3 dpdx, vec3 dpdy, float wgt,
		inout vec4 alb, inout vec3 nx, inout float r) {
	float v = -length(p) * scale;   // image top = uphill
	float vx = -dot(dpdx, up) * scale;
	float vy = -dot(dpdy, up) * scale;
	// -up is the +V direction, so the projection plane's "B" axis is -up.
	tri_proj(L, normal_strength[layer], vec2(dot(p, S) * scale, v), vec2(dot(dpdx, S) * scale, vx),
		vec2(dot(dpdy, S) * scale, vy), S, -up, vec2(1.0, 0.0), wgt, alb, nx, r);
}

bool is_cliff_layer(int layer) {
	return layer == 1 || layer == 9;
}

// A layer at one tile scale. Flat layers: the projection along the axis the ground faces most (`ax.x`),
// blended with the second axis (weight k.x) only in a narrow band near the diagonals. Cliff layers: the
// side projection across the cliff (`S0`), the other side (`S1`, weight k.y) where the cliff turns, and
// on high and ultra the top projection (weight k.z) where the rock lies back (true triplanar rock).
void layer_scale(int layer, float L, float scale, vec3 p, vec3 up, vec3 dpdx, vec3 dpdy, ivec2 ax, vec3 S0, vec3 S1,
		vec3 k, float wgt, inout vec4 a, inout vec3 nx, inout float r) {
	if (is_cliff_layer(layer)) {
		float side = wgt * (1.0 - k.z);
		side_proj(layer, L, scale, S0, p, up, dpdx, dpdy, side * (1.0 - k.y), a, nx, r);
		if (k.y > 0.01) side_proj(layer, L, scale, S1, p, up, dpdx, dpdy, side * k.y, a, nx, r);
		if (k.z > 0.01) flat_proj(layer, L, scale, ax.x, p, dpdx, dpdy, wgt * k.z, a, nx, r);
	} else {
		flat_proj(layer, L, scale, ax.x, p, dpdx, dpdy, wgt * (1.0 - k.x), a, nx, r);
		if (k.x > 0.01) flat_proj(layer, L, scale, ax.y, p, dpdx, dpdy, wgt * k.x, a, nx, r);
	}
}

// A layer at the scale(s) the distance calls for: near tiles close up, far tiles beyond far_start,
// very far tiles beyond VFAR_END, two of them blended in between (kd = their weights).
void layer_sample(int layer, vec3 p, vec3 up, vec3 n, vec3 dpdx, vec3 dpdy, ivec2 ax, vec3 S0, vec3 S1, vec3 k,
		vec3 kd, out vec4 alb, out vec3 nrm, out float rough) {
	vec4 a = vec4(0.0);
	vec3 nx = vec3(0.0);
	float r = 0.0;
	float L = float(layer_slot(layer));
	float s = 1.0 / tile_m[layer];
	// Bigger tiles keep their pattern but not their full relief (giant ripples would corrugate the land).
	if (kd.x > 0.01) layer_scale(layer, L, s, p, up, dpdx, dpdy, ax, S0, S1, k, kd.x, a, nx, r);
	if (kd.y > 0.01) {
		vec3 n0 = nx;
		layer_scale(layer, L, s / far_mult[layer], p, up, dpdx, dpdy, ax, S0, S1, k, kd.y, a, nx, r);
		nx = n0 + (nx - n0) * 0.6;
	}
	if (kd.z > 0.01) {
		vec3 n0 = nx;
		layer_scale(layer, L, s / (far_mult[layer] * 4.0), p, up, dpdx, dpdy, ax, S0, S1, k, kd.z, a, nx, r);
		nx = n0 + (nx - n0) * 0.4;
	}
	float ks = max(kd.x + kd.y + kd.z, 1e-4);
	a /= ks;
	nx /= ks;
	r /= ks;
	alb = vec4(a.rgb * albedo_scale[layer], a.a);
	// Soft powder: the ash keeps its ripples but at a third less contrast than the source.
	if (layer == 0) alb.rgb = mix(vec3(0.46 * albedo_scale[0]), alb.rgb, 0.68);
	// (M8 world: the new ash images are warm mauve; under a warm sun that went flesh pink. Mostly grey, a breath of cool.)
	if (layer == 0 || layer == 7) alb.rgb = mix(vec3(dot(alb.rgb, vec3(0.3, 0.59, 0.11))), alb.rgb, 0.45) * vec3(0.985, 0.99, 1.0);
	nrm = normalize(n + nx);
	rough = r;
}

// Fallback looks for each layer while the texture set is missing.
vec4 fallback_albedo(int layer, vec3 p) {
	float v = fbm3(p * 0.35) * 0.6 + fbm3(p * 2.1) * 0.4;
	vec3 c;
	if (layer == 0) c = mix(vec3(0.13, 0.13, 0.14), vec3(0.21, 0.205, 0.205), v);
	else if (layer == 1) c = mix(vec3(0.17, 0.15, 0.13), vec3(0.30, 0.27, 0.24), v);
	else if (layer == 2) c = mix(vec3(0.05, 0.11, 0.025), vec3(0.13, 0.22, 0.05), v);
	else if (layer == 3) c = mix(vec3(0.15, 0.10, 0.07), vec3(0.26, 0.18, 0.12), v);
	else if (layer == 4) c = mix(vec3(0.62, 0.53, 0.40), vec3(0.76, 0.67, 0.52), v);
	else if (layer == 5) c = mix(vec3(0.18, 0.15, 0.12), vec3(0.32, 0.28, 0.23), v);
	else if (layer == 6) c = mix(vec3(0.06, 0.10, 0.03), vec3(0.12, 0.16, 0.06), v);
	else if (layer == 7) c = mix(vec3(0.09, 0.09, 0.095), vec3(0.14, 0.135, 0.135), v);
	else if (layer == 8) c = mix(vec3(0.07, 0.07, 0.08), vec3(0.16, 0.15, 0.15), v);
	else if (layer == 9) c = mix(vec3(0.22, 0.18, 0.13), vec3(0.40, 0.33, 0.24), v);
	else if (layer == 10) c = mix(vec3(0.36, 0.29, 0.20), vec3(0.46, 0.38, 0.27), v);
	else if (layer == 11) c = mix(vec3(0.20, 0.19, 0.18), vec3(0.38, 0.36, 0.33), v);
	else if (layer == 12) c = mix(vec3(0.06, 0.06, 0.05), vec3(0.16, 0.15, 0.12), v);
	else if (layer == 13) c = mix(vec3(0.08, 0.07, 0.05), vec3(0.16, 0.13, 0.10), v);
	else if (layer == 14) c = mix(vec3(0.12, 0.07, 0.04), vec3(0.24, 0.15, 0.07), v);
	else if (layer == 15) c = mix(vec3(0.06, 0.12, 0.03), vec3(0.16, 0.24, 0.07), v);
	else c = mix(vec3(0.03, 0.028, 0.026), vec3(0.08, 0.075, 0.07), v);
	return vec4(c, v);
}

const float FALLBACK_ROUGH[17] = {0.95, 0.85, 0.8, 0.9, 0.85, 0.45, 0.85, 0.9, 0.75, 0.82, 0.42, 0.7, 0.45, 0.4, 0.85, 0.8, 0.9};

// Dune profile: a long gentle windward slope up to the crest at DUNE_CREST, a short steep slip face
// behind it. Returns the slope d(height)/d(cycle) for a dune one unit high.
const float DUNE_CREST = 0.76;
float dune_slope(float u) {
	if (u < DUNE_CREST) {
		float t = u / DUNE_CREST;
		return 6.0 * t * (1.0 - t) / DUNE_CREST;
	}
	float t = (u - DUNE_CREST) / (1.0 - DUNE_CREST);
	return -6.0 * t * (1.0 - t) / (1.0 - DUNE_CREST);
}

void fragment() {
	vec3 d = normalize(v_dir);
	vec3 up = d;
	vec3 p = v_world;
	vec4 s2 = live ? texture(surface2_map, d) : vec4(0.0);   // basalt, wet, heat, lava cover
	vec2 lava_c = live ? textureLod(lava_map, d, 0.0).rg : vec2(0.0);   // lava depth, temperature
	// M7: the cover state (dynamics): r marsh, g roots, b burn scars, a damp soil.
	vec4 cov = has_cover ? texture(cover_map, d) : vec4(0.0);
	// Lava or its heat here (bilinear, so the texel next to a flow counts too): only then do the height
	// taps below read the lava map as well.
	bool lava_near = live && (s2.a > 0.0 || s2.b > 0.002 || lava_c.x > 0.0);
	float h = textureLod(height_map, d, 0.0).r + lava_c.x;
	vec4 surf = texture(surface_map, d);
	float ash = surf.r;
	float life = surf.g;
	float moist = surf.b;
	float crystal = surf.a;
	float view_d = length(CAMERA_POSITION_WORLD - p);
	// Meters of height per pixel: keeps the thin shore lines (foam, swash edge) antialiased at any range.
	float h_px = fwidth(h);
	vec3 V = normalize(CAMERA_POSITION_WORLD - p);

	vec3 lava_glow = vec3(0.0);
	vec3 blight_glow = vec3(0.0);
	vec3 wet_sheen = vec3(0.0);   // sky reflected in the swash and tide pools (added to emission)
	float lap1;
	float lap3;
	vec3 n = ground_normal(d, 1.0, h, lava_near, lap1);
	// Materials follow the broader shape of the land, not every 1 m erosion rill (low: the 1-texel normal).
	vec3 n3 = n;
	lap3 = lap1 * 2.0;
	if (quality > 0) n3 = ground_normal(d, 3.0, h, lava_near, lap3);
	float slope = 1.0 - dot(n3, up);
	// Distance inland from the waterline, estimated from height and slope (exact on a plane): the shore's
	// bands (wet sand, swash, foam) keep their width on steep and flat coasts alike.
	float cos3 = max(dot(n3, up), 0.2);
	float grad3 = sqrt(max(1.0 - cos3 * cos3, 0.0)) / cos3;
	float xs = h / max(grad3, 0.04);
	float xs_px = min(fwidth(xs), 2.0);
	// Blurrier mips with distance: fine strata and ripples alias into moire far away. Low reads the textures
	// one mip down (half size: less bandwidth, the Mac and small cards).
	float mip_bias = (quality == 0 ? 2.0 : 1.0) * (1.0 + 1.2 * smoothstep(60.0, 300.0, view_d));
	vec3 dpdx = dFdx(p) * mip_bias;
	vec3 dpdy = dFdy(p) * mip_bias;
	// The near tiles reach further on the higher presets (sharper ground at the player's camera); the band
	// where near and far tiles blend costs two samples per projection, so it stays short.
	float near_end = quality == 0 ? 20.0 : (quality == 1 ? 26.0 : (quality == 2 ? 34.0 : 46.0));
	float far_start = near_end * (quality >= 2 ? 2.2 : 2.5);
	float far_k = smoothstep(near_end, far_start, view_d);
	float vfar_k = smoothstep(VFAR_START, VFAR_END, view_d);
	vec3 kd = vec3(1.0 - far_k, far_k - vfar_k, vfar_k);   // weights of the near, far and very far tiles

	// Break up every boundary with noise so blends never look like smooth gradients.
	// (low: two octaves instead of four)
	// (M8 world: the fine octaves stop at 130 m, and the finest noise, 1.1 m at its 4th octave, at 75 m.)
	float bn = quality == 0 ? fbm2o(p * 0.12) : fbm3_lod(p * 0.12, 1.0 - smoothstep(70.0, 130.0, view_d));
	float bn2 = quality == 0 ? fbm2o(p * 0.9 + 7.0) : fbm3_lod(p * 0.9 + 7.0, 1.0 - smoothstep(35.0, 75.0, view_d));
	float macro = fbm2o(p * 0.022 + 41.0);   // ~45 m zones: shingle stretches, crust pans, flower meadows

	float winter = smoothstep(0.66, 0.8, season) * (1.0 - smoothstep(0.92, 1.0, season));
	float autumn_g = smoothstep(0.45, 0.6, season) * (1.0 - smoothstep(0.85, 0.95, season));

	float w[17];
	for (int i = 0; i < LAYERS; i++) w[i] = 0.0;
	float rock = smoothstep(0.26, 0.42, slope + (bn - 0.5) * 0.12);
	float sheer = smoothstep(0.34, 0.56, slope + (bn - 0.5) * 0.1);     // bare stratified cliff
	// M7: a root bridge's deck (Rootbind's full roots, cover.g, on low ground by the water; it stands 0.5 m
	// above the sea) is land: no beach, surf, tide rock or seabed on it, and its sides are bark, not rock.
	// The cover include draws the woven root mat over it.
	float bridge = smoothstep(0.6, 0.9, cov.g) * (1.0 - smoothstep(1.4, 2.6, h)) * smoothstep(-0.8, 0.1, h);
	rock *= 1.0 - bridge;
	sheer *= 1.0 - bridge;
	float beach_x = 5.0 + bn * 8.0;
	float beach = max(1.0 - smoothstep(beach_x - 2.5, beach_x + 1.0, xs), 1.0 - smoothstep(0.5 + bn * 0.6, 0.9 + bn * 0.8, h));
	beach *= (1.0 - smoothstep(2.6, 3.6, h)) * (1.0 - rock) * (1.0 - bridge);
	float under = (1.0 - smoothstep(-1.5, 0.2, h)) * (1.0 - bridge);
	float flat_ground = (1.0 - rock) * (1.0 - beach);
	float lush = smoothstep(0.25, 0.75, life + (bn2 - 0.5) * 0.35);
	float edge = smoothstep(0.05, 0.3, life) * (1.0 - lush);
	float ash_w = clamp(ash * 1.25 - 0.1 + (bn - 0.5) * 0.4, 0.0, 1.0);
	// Dead land: ash-grey shores, scummy foam. Living land: golden sand, white foam.
	float dead = smoothstep(0.25, 0.6, ash) * (1.0 - smoothstep(0.1, 0.4, life));

	// The shore: wet sand below the swash line, dry golden sand above, shingle on steeper or exposed
	// stretches, dark weedy rock where cliffs and rocks meet the sea.
	float shingle = smoothstep(0.09, 0.2, slope + (macro - 0.5) * 0.2);
	float damp_x = 3.0 + (bn2 - 0.5) * 1.2 + macro * 1.5;
	// (M8 world: wide and broken up: on the height map's kinked contours a narrow band read as a hard polygon.)
	float wet_zone = (1.0 - smoothstep(damp_x - 1.4, damp_x + 1.1, xs + (bn2 - 0.5) * 1.6)) * (1.0 - smoothstep(1.3, 2.2, h + (bn - 0.5) * 0.5));
	float tide_rock = 1.0 - smoothstep(0.7, 2.4 + bn * 1.5, h);
	float shore_sand = beach * (1.0 - under);
	w[4] = shore_sand * (1.0 - shingle) * (1.0 - wet_zone);
	w[10] = shore_sand * (1.0 - shingle) * wet_zone;
	// Some stony stretches are flat rock platforms (tide pools) rather than loose shingle.
	float platform = 0.0;
	if (shore_sand * shingle > 0.005) platform = smoothstep(0.56, 0.7, fbm2o(p * 0.05 + 61.0)) * shingle;
	w[11] = shore_sand * shingle * (1.0 - platform);
	w[12] = rock * tide_rock + shore_sand * platform;
	float dry_rock = rock * (1.0 - tide_rock);
	w[1] = dry_rock * (1.0 - sheer) * (1.0 - ash_w * 0.35);
	w[9] = dry_rock * sheer;
	// The seabed: sand in the shallows (it lights the turquoise shoals), pebble and silt patches, sand again deep down.
	float bed_patch = smoothstep(0.55, 0.7, macro + (bn - 0.5) * 0.3);
	w[10] += under * (1.0 - bed_patch) * smoothstep(-5.0, -0.5, h);
	w[5] = under * bed_patch * smoothstep(-6.0, -1.0, h);
	w[4] += under * (1.0 - smoothstep(-6.0, -2.0, h)) * 0.6;
	// (the seabed is darkened after blending: wet and silted, so the shoals stay clear rather than milky)

	// Old watercourses: wet pebbles or dry gravel in the bed, dark mud at the rim where life or water is;
	// on dead land the rim is dried, crusted silt and the gravel half buried in ash. M7: only in channels
	// (the land curves up on both sides: lap3 > 0). Since the dynamics' soil water, a soaking rain leaves
	// moisture at 0.6-0.9 on open ground for minutes, which must read as soaked ground (cover.a, below),
	// not as a riverbed.
	float channel = smoothstep(0.02, 0.14, lap3 + (bn2 - 0.5) * 0.08);
	float bed = smoothstep(0.78, 0.97, moist) * flat_ground * (1.0 - under) * mix(1.2, 0.55, dead) * channel;
	float rim = smoothstep(0.62, 0.8, moist) * (1.0 - smoothstep(0.86, 0.97, moist)) * flat_ground * (1.0 - under)
		* smoothstep(-0.02, 0.08, lap3 + (bn2 - 0.5) * 0.08);
	float wet_live = s2.g;
	float alive = max(lush, edge);
	float gravel = max(smoothstep(0.5, 0.68, bn2 + (macro - 0.5) * 0.3), dead * (1.0 - wet_live));

	// The ash plains: soft powder in dune fields, crusted pans in the hollows and flats, rare burn scars
	// drawn out along the wind.
	float ash_flat = flat_ground * ash_w;
	float sw = dot(p, PREVAILING_WIND);
	float pan = 0.0;
	float scar = 0.0;
	if (ash_flat > 0.005) {
		pan = smoothstep(0.5, 0.68, fbm2o(p * 0.018 + 3.0) + clamp(lap3 * 0.6, -0.15, 0.2));
		vec3 q_scar = p - PREVAILING_WIND * sw * 0.75;
		scar = smoothstep(0.6, 0.76, fbm2o(q_scar * 0.022 + 77.0) + (bn - 0.5) * 0.14 + (bn2 - 0.5) * 0.08);  // (M8 world: from 0.66-0.72: hard-edged black patches)
	}
	// (M8 world: the rim is one thin band of moisture, so strong crust on it drew pale marble veins over the dead land.)
	float crust_k = max(max(pan, smoothstep(0.55, 0.8, bn2) * 0.6), rim * dead * 0.18);
	w[0] = ash_flat * (1.0 - crust_k) * (1.0 - scar);
	w[7] = ash_flat * crust_k * (1.0 - scar);
	w[16] = ash_flat * scar;
	w[8] = 0.0;

	// The living ground: meadow with flower patches, clover and moss in damp hollows, leaf litter under
	// the woods (more of it in autumn), soil at the fringes.
	float grass_base = flat_ground * lush * (1.0 - ash_w);
	float damp = smoothstep(0.6, 0.95, moist) * 0.4 * smoothstep(-0.04, 0.08, lap3);   // (hollows: see bed)
	float flowers = 0.0;
	float forest = 0.0;
	if (grass_base > 0.005) {
		flowers = smoothstep(0.42, 0.62, fbm2o(p * 0.05 + 5.0)) * (1.0 - autumn_g * 0.7) * (1.0 - winter);
		forest = smoothstep(0.8, 0.97, life) * smoothstep(0.3, 0.55, moist)
			* smoothstep(0.6, 0.74, fbm2o(p * 0.07 + 9.0) + autumn_g * 0.15) * 0.8;
	}
	w[2] = grass_base * (1.0 - damp) * (1.0 - flowers) * (1.0 - forest);
	w[15] = grass_base * (1.0 - damp) * flowers * (1.0 - forest);
	w[6] = grass_base * damp * (1.0 - forest);
	w[14] = grass_base * forest + bridge * 1.2;   // (the bridge deck: leaf litter and moss on the roots)
	w[3] = flat_ground * edge * (1.0 - ash_w * 0.5) + flat_ground * (1.0 - ash_w) * (1.0 - lush) * (1.0 - edge) * 0.6;
	w[13] = rim * max(alive * 0.9, wet_live) * 0.9;
	w[5] += bed * (1.0 - gravel);
	w[11] += bed * gravel;

	// Normalize, keep the strongest few layers (2 on low, 3 on medium and high, 4 on ultra) and sharpen with
	// per-layer height (classic height blending).
	float total = 0.0;
	for (int i = 0; i < LAYERS; i++) total += w[i];
	int i0 = 0;
	int i1 = 0;
	int i2 = 0;
	int i3 = 0;
	float w0 = 0.0;
	float w1 = 0.0;
	float w2 = 0.0;
	float w3 = 0.0;
	float w4 = 0.0;  // the fifth strongest (only its weight: see the soft cutoff below)
	for (int i = 0; i < LAYERS; i++) {
		w[i] /= max(total, 1e-4);
		float wi = w[i];
		if (wi <= w4) continue;
		if (wi <= w3) { w4 = wi; continue; }
		w4 = w3;
		if (wi > w2) {
			w3 = w2; i3 = i2;
			if (wi > w1) {
				w2 = w1; i2 = i1;
				if (wi > w0) { w1 = w0; i1 = i0; w0 = wi; i0 = i; }
				else { w1 = wi; i1 = i; }
			} else { w2 = wi; i2 = i; }
		} else { w3 = wi; i3 = i; }
	}
	// Soft cutoff: every kept layer gives up the weight of the strongest dropped one, so a layer has faded
	// to nothing by the time it drops out of the top few (no popping where several layers meet).
	int max_layers = quality == 0 ? 2 : (quality == 3 ? 4 : 3);
	float cut = max_layers == 2 ? w2 : (max_layers == 3 ? w3 : w4);
	int li[4] = {i0, i1, i2, i3};
	float lw[4] = {w0 - cut, w1 - cut, max_layers > 2 ? w2 - cut : 0.0, max_layers > 3 ? w3 - cut : 0.0};
	float lsum = 0.0;
	for (int k = 0; k < 4; k++) {
		if (lw[k] < 0.01) lw[k] = 0.0;
		lsum += lw[k];
	}
	if (lsum < 1e-4) {  // a tie for the last place: keep the strongest
		lw[0] = 1.0;
		lsum = 1.0;
	}

	// Projections, shared by every layer. Flat ground: the world axis the ground faces most, the second
	// one blending in only across a narrow band near the cube diagonals (broken up by noise), so most
	// pixels take one projection instead of the two or three of a full triplanar blend.
	vec3 an = abs(n3);
	int ax0 = an.x > an.y ? (an.x > an.z ? 0 : 2) : (an.y > an.z ? 1 : 2);
	vec3 an2 = an;
	an2[ax0] = -1.0;
	int ax1 = an2.x > an2.y ? (an2.x > an2.z ? 0 : 2) : (an2.y > an2.z ? 1 : 2);
	float band = quality == 0 ? 0.03 : 0.07;
	float kx = 0.5 * (1.0 - smoothstep(0.0, band, an[ax0] - an[ax1] + (bn - 0.5) * 0.05));
	// Cliffs: the side projection across the face (U along a cube axis, V up the planet); the other side
	// where the cliff turns; the top projection (high and ultra) where the rock lies back from vertical.
	vec3 au = abs(up);
	vec3 G = vec3(0.0, 1.0, 0.0);
	vec3 H = vec3(0.0, 0.0, 1.0);
	if (au.y >= au.x && au.y >= au.z) G = vec3(1.0, 0.0, 0.0);
	else if (au.z >= au.x) { G = vec3(1.0, 0.0, 0.0); H = vec3(0.0, 1.0, 0.0); }
	float fg = abs(dot(n, G));
	float fh = abs(dot(n, H));
	bool face_g = fg >= fh;  // the cliff faces G: project along G, U runs along H
	vec3 S0 = face_g ? H : G;
	vec3 S1 = face_g ? G : H;
	float ky = 0.5 * (1.0 - smoothstep(0.0, quality == 0 ? 0.06 : 0.14, abs(fg - fh) + (bn2 - 0.5) * 0.06));
	float kz = quality >= 2 ? smoothstep(0.6, 0.78, dot(n, up)) : 0.0;
	vec3 pk = vec3(kx, ky, kz);
	ivec2 pax = ivec2(ax0, ax1);

	vec3 albedo = vec3(0.0);
	vec3 nrm = vec3(0.0);
	float rough = 0.0;
	float best = 0.0;
	vec4 sa[4];
	vec3 sn[4];
	float sr[4];
	for (int k = 0; k < 4; k++) {
		lw[k] /= max(lsum, 1e-4);
		if (lw[k] > 0.0) {
			if (use_textures) {
				layer_sample(li[k], p, up, n, dpdx, dpdy, pax, S0, S1, pk, kd, sa[k], sn[k], sr[k]);
			} else {
				sa[k] = fallback_albedo(li[k], p);
				sn[k] = n;
				sr[k] = FALLBACK_ROUGH[li[k]];
			}
			best = max(best, lw[k] + sa[k].a);
		}
	}
	float wsum = 0.0;
	float porous = 0.0;
	int dom = li[0];
	float dom_w = 0.0;
	for (int k = 0; k < 4; k++) {
		if (lw[k] > 0.0) {
			float hw = max(lw[k] + sa[k].a - best + 0.25, 0.0) * lw[k];
			albedo += sa[k].rgb * hw;
			nrm += sn[k] * hw;
			rough += sr[k] * hw;
			porous += porosity[li[k]] * hw;
			wsum += hw;
			if (hw > dom_w) { dom_w = hw; dom = li[k]; }
		}
	}
	albedo /= max(wsum, 1e-4);
	nrm = normalize(nrm / max(wsum, 1e-4));
	rough /= max(wsum, 1e-4);
	porous /= max(wsum, 1e-4);

	// Detail up close (high and ultra): the dominant layer again at five times its density, for crisp
	// grain, blades and grit under the camera, fading out by detail_end.
	float detail_end = quality >= 3 ? 40.0 : 22.0;
	if (quality >= 2 && use_textures && view_d < detail_end) {
		float dk = 1.0 - smoothstep(detail_end * 0.45, detail_end, view_d);
		vec4 da = vec4(0.0);
		vec3 dn = vec3(0.0);
		float dr = 0.0;
		float L = float(layer_slot(dom));
		float ds = DETAIL_MULT / tile_m[dom];
		if (is_cliff_layer(dom)) side_proj(dom, L, ds, S0, p, up, dpdx, dpdy, 1.0, da, dn, dr);
		else flat_proj(dom, L, ds, ax0, p, dpdx, dpdy, 1.0, da, dn, dr);
		nrm = normalize(nrm + dn * 0.5 * dk);
		albedo *= mix(1.0, 0.86 + 0.28 * da.a, dk * 0.7);
	}

	// Macro variation: large-scale brightness and hue drift so tiles never repeat visibly, stronger far
	// away where the repetition would show.
	float drift = mix(0.7, 1.0, far_k);
	albedo *= mix(1.0 - 0.14 * drift, 1.0 + 0.12 * drift, fbm2o(p * 0.045)) * mix(0.9, 1.08, fbm2o(p * 0.008 + 17.0))
		* mix(vec3(1.0), vec3(1.04, 1.0, 0.95), macro);
	albedo *= 1.0 - under * 0.35;
	float cav_extra = 1.0;
	vec3 dbg = vec3(0.0);
	vec2 dbg_wet = vec2(0.0);

	// Cliffs: beds of different rock cut level through the hills. Hard beds stand out as ledges with a
	// lit top and a shadowed undercut, joints split each bed, stains and ash streak down the face, and
	// moss (where life is) or ash (where it is not) settles on the ledges.
	if (rock > 0.01) {
		float vis = 1.0 - smoothstep(0.35, 1.1, h_px);  // strata alias away beyond a few pixels per bed
		// (M8 world: the beds follow the height smoothed over about 7 m (h + lap3 = the mean of the four 3-texel taps) and a
		// finer wobble. On the true height, every rill cut in a cliff bent them into sharp zig-zags, like a child's drawing.)
		// (And long, gentle warps: beds that wander 5 m up and down every 25 m read as contour lines.)
		float sh = h + lap3 * 0.3 + (fbm2o(p * 0.012) - 0.5) * 3.5 + (fbm2o(p * 0.05 + 3.0) - 0.5) * 0.5 + (vnoise(p * 0.35) - 0.5) * 0.4 + (vnoise(p * 1.4 + 3.0) - 0.5) * 0.18;
		float bedf = sh / 1.45;
		float id = floor(bedf);
		float f = fract(bedf);
		float hard = hash1(id);
		float ledge = step(0.38, hard) * vis * rock;
		float top = smoothstep(0.84, 0.95, f) * ledge;
		float undercut = smoothstep(0.42, 0.8, f) * (1.0 - smoothstep(0.78, 0.9, f)) * ledge;
		vec3 tone = mix(vec3(0.84, 0.83, 0.82), vec3(1.14, 1.05, 0.92), hash1(id + 7.0));
		tone = mix(tone, vec3(1.12, 0.86, 0.66), step(0.84, hash1(id + 3.0)) * 0.75);  // iron-rich bands
		tone = mix(tone, vec3(0.7, 0.7, 0.72), step(0.9, hash1(id + 11.0)) * 0.6);     // dark shale
		albedo *= mix(vec3(1.0), tone, rock * vis * (w[1] + w[9] + w[12] * 0.5));
		// Vertical structure: noise squeezed along the height, so it runs down the face.
		vec3 qv = up * (planet_radius + h * 0.07);
		float stain = fbm2o(qv * 0.8 + vec3(5.0));
		float joint = 1.0 - smoothstep(0.0, 0.035, abs(vnoise(up * (planet_radius + h * 0.25) * 1.2 + vec3(id * 13.1)) - 0.5));
		albedo *= 1.0 - joint * 0.4 * vis * rock;
		albedo *= 1.0 - smoothstep(0.55, 0.8, stain) * 0.3 * rock;
		vec3 ash_col = vec3(0.34, 0.33, 0.315);
		albedo = mix(albedo, ash_col, smoothstep(0.52, 0.78, fbm2o(qv * 1.6 + vec3(19.0))) * ash * 0.55 * rock);
		albedo *= 1.0 - undercut * 0.24;
		cav_extra *= 1.0 - undercut * 0.26;
		vec3 ledge_moss = mix(vec3(0.05, 0.085, 0.025), vec3(0.1, 0.13, 0.04), bn2);
		float green = smoothstep(0.08, 0.4, life + moist * 0.15) * (1.0 - ash * 0.7);
		albedo = mix(albedo, ledge_moss, top * green * 0.85);
		// (M8 world: the ash on the ledges comes and goes along them; an unbroken pale line reads as an outline.)
		albedo = mix(albedo, ash_col * 1.1, top * ash * (1.0 - green) * 0.35 * smoothstep(0.38, 0.62, bn2 + (vnoise(p * 0.6) - 0.5) * 0.4));
		rough = mix(rough, 0.9, top * 0.5);
		nrm = normalize(nrm + up * top * 0.9 - up * undercut * 0.35);  // (M8 world: from 1.6, 0.5: horizontal beds follow every gully, and strong ledges drew them as contour lines)
		dbg.r = rock;
	}

	// M8 world: the macro layer over all dead land, rock included (one projection, two near the cube diagonals; a
	// second, finer scale up close and on high and ultra). Its colour multiplies the ground, so the pale drifts, cinder
	// streaks and rust stains flow over the hills from the high camera down to the ground.
	float macro_k = has_ash_macro ? ash_w * (1.0 - under) * (1.0 - bridge) : 0.0;
	if (macro_k > 0.01) {
		vec3 mcol = vec3(0.0);
		vec3 mnx = vec3(0.0);
		for (int mi = 0; mi < 2; mi++) {
			float mw = mi == 0 ? 1.0 - kx : kx;
			if (mw <= 0.005) continue;
			vec2 mq;
			vec2 mqx;
			vec2 mqy;
			vec3 mA;
			vec3 mB;
			axis_plane(mi == 0 ? ax0 : ax1, p, dpdx, dpdy, mq, mqx, mqy, mA, mB);
			float ms = 1.0 / MACRO_TILE;
			vec3 c1 = textureGrad(ash_macro, mq * ms, mqx * ms, mqy * ms).rgb;
			vec3 n1 = textureGrad(ash_macro_n, mq * ms, mqx * ms, mqy * ms).xyz * 2.0 - 1.0;
			// The finer scale: 3.7 times smaller, a touch rotated so the two never line up.
			vec2 mq2 = vec2(mq.x * 0.96 - mq.y * 0.28, mq.x * 0.28 + mq.y * 0.96) * ms * 3.7;
			float near_m = 1.0 - smoothstep(90.0, 200.0, view_d);
			if (quality >= 1 && near_m > 0.01) {
				vec2 gx = vec2(mqx.x * 0.96 - mqx.y * 0.28, mqx.x * 0.28 + mqx.y * 0.96) * ms * 3.7;
				vec2 gy = vec2(mqy.x * 0.96 - mqy.y * 0.28, mqy.x * 0.28 + mqy.y * 0.96) * ms * 3.7;
				vec3 c2 = textureGrad(ash_macro, mq2, gx, gy).rgb;
				c1 *= mix(vec3(1.0), c2 * 2.0, 0.55 * near_m);
				if (quality >= 2) {
					vec3 n2 = textureGrad(ash_macro_n, mq2, gx, gy).xyz * 2.0 - 1.0;
					n1.xy += vec2(n2.x * 0.96 + n2.y * 0.28, -n2.x * 0.28 + n2.y * 0.96) * 0.8 * near_m;
				}
			}
			mcol += c1 * mw;
			mnx += (mA * n1.x - mB * n1.y) * mw;
		}
		// (The macro image's mean is 0.37 in linear light; a bit above 1/mean: pale.)
		// (Mostly its light and dark, the drifts and cinder streaks; only a third of its mauve and rust.)
		mcol = mix(vec3(dot(mcol, vec3(0.3, 0.59, 0.11))), mcol, 0.34);
		albedo *= mix(vec3(1.0), mcol * 2.75, macro_k);
		float m_near = 1.0 - smoothstep(260.0, 700.0, view_d);
		nrm = normalize(nrm + mnx * (0.32 + 0.28 * m_near) * macro_k * (1.0 - rock * 0.5));
	}

	// The ash plains: dunes built by the prevailing wind (long gentle windward slopes, steep pale lee
	// faces), small dunes riding on the big ones, wind streaks, old ash-fall layers and cold crystal fields.
	float ash_area = ash_w * flat_ground;
	if (ash_area > 0.01) {
		vec3 wt = PREVAILING_WIND - up * dot(PREVAILING_WIND, up);
		float wl = length(wt);
		vec3 wd = wt / max(wl, 1e-3);
		float field = smoothstep(0.46, 0.64, fbm2o(p * 0.009 + 21.0)) * smoothstep(0.15, 0.5, wl)
			* (1.0 - smoothstep(0.06, 0.16, slope)) * (1.0 - crust_k * 0.8) * (1.0 - scar);
		float warp = fbm2o(p * 0.016 + 5.0);
		float u1 = fract(sw / 34.0 + warp * 2.2);
		float s1 = dune_slope(u1) * 2.6 / 34.0;
		float u2 = fract(sw / 6.5 + warp * 5.0 + vnoise(p * 0.12) * 0.8);
		float sd2 = dune_slope(u2) * 0.3 / 6.5;
		float grad = (s1 + sd2) * field;
		// Between the dune fields the ash lies smoother in places (the ripples fade out).
		float smooth_k = smoothstep(0.45, 0.7, fbm2o(p * 0.03 + 33.0)) * (1.0 - field) * 0.65;
		nrm = normalize(mix(nrm, n, smooth_k * ash_area));
		nrm = normalize(nrm - wd * grad * ash_area * 1.6);
		float lee = smoothstep(0.0, -0.12, s1) * field;  // pale fine ash on the slip faces
		float stoss = smoothstep(0.0, 0.08, s1) * field;
		float crest = (1.0 - smoothstep(0.0, 0.025, abs(u1 - DUNE_CREST))) * field;
		vec3 q = p - PREVAILING_WIND * sw * 0.85;     // streaks drawn out along the wind
		float streak = fbm2o(q * 0.05 + 3.1) * 0.65 + fbm2o(q * 0.16 + 9.0) * 0.35;
		float bands = sin(h * 0.9 + fbm2o(p * 0.03) * 4.0) * 0.5 + 0.5;
		vec3 tone = mix(vec3(0.9, 0.89, 0.875), vec3(1.08, 1.05, 1.01), streak);
		tone *= mix(0.96, 1.04, bands);
		tone *= 1.0 + lee * 0.2 - stoss * 0.06 + crest * 0.12;
		// Crystal fields: a cold, faintly blue sheen.
		tone = mix(tone, vec3(0.95, 1.02, 1.14) * 1.1, smoothstep(0.2, 0.7, crystal) * 0.55);
		albedo = mix(albedo, albedo * tone, ash_area);
		rough = mix(rough, rough * (1.0 - crystal * 0.25), ash_area);
		dbg.b = field * ash_area;
	}

	// The blight front: where ash meets the living land, crystalline veins creep into the green
	// (pale, branching cracks), glowing a faint cold blue at night.
	float front = smoothstep(0.1, 0.35, life) * smoothstep(0.25, 0.55, ash) * (1.0 - rock) * (1.0 - smoothstep(0.65, 0.9, life));
	if (front > 0.01) {
		vec3 vq = p * 0.35;
		float v1 = fbm3(vq);
		float v2 = fbm3(vq * 2.1 + 5.0);
		float vein = 1.0 - smoothstep(0.0, 0.012 + 0.012 * v2, abs(v1 - 0.5));
		vein = max(vein, (1.0 - smoothstep(0.0, 0.009, abs(v2 - 0.5))) * 0.4);
		// (M8 world: hairline frost, not marble. Iso-lines of a noise curl into worms: as bright, glossy, wide lines they
		// were the first thing you saw on the dead land, at night above all. Thinner, patchy, darker, and only on open
		// ground, faint enough to be found rather than seen.)
		vein *= front * smoothstep(0.4, 0.62, fbm2o(p * 0.11 + 13.0)) * (1.0 - smoothstep(0.04, 0.16, slope));
		albedo = mix(albedo, vec3(0.5, 0.55, 0.62), vein * 0.28);
		blight_glow = vec3(0.3, 0.5, 0.75) * vein * 0.02;
	}

	// Winter: snow settles on the high ground (the snowline sinks through the season) and frost on the
	// living land; autumn browns the grass a little.
	if (winter > 0.01) {
		float snowline = mix(70.0, 18.0, winter) + (fbm3(p * 0.05) - 0.5) * 10.0;
		float snow = smoothstep(snowline, snowline + 6.0, h) * smoothstep(0.55, 0.2, slope) * winter;
		// The meadows die back to straw, and frost lies on them in patches.
		float straw_l = dot(albedo, vec3(0.3, 0.59, 0.11));
		albedo = mix(albedo, vec3(straw_l) * vec3(1.26, 1.04, 0.64) + vec3(0.035, 0.025, 0.012), winter * lush * 0.82);
		// (M8 world: hoar frost lies on the whole meadow, thicker in broad soft drifts and on the tips of the grass (the
		// texture's bright parts), never in hard white patches. Dead land takes a little too.)
		float frost_drift = smoothstep(0.28, 0.72, fbm3_lod(p * 0.09, 1.0 - smoothstep(60.0, 120.0, view_d)) * 0.7 + bn2 * 0.3);
		float frost_tip = 0.55 + 0.9 * smoothstep(0.05, 0.3, dot(albedo, vec3(0.3, 0.59, 0.11)));
		snow = max(snow, winter * max(lush, 0.15) * mix(0.05, 0.36, frost_drift) * min(frost_tip, 1.0));
		vec3 snow_col = mix(vec3(0.82, 0.86, 0.92), vec3(0.95, 0.96, 0.98), fbm3(p * 1.7));
		albedo = mix(albedo, snow_col, snow);
		rough = mix(rough, 0.55, snow);
		nrm = normalize(mix(nrm, up, snow * 0.5));
	}
	albedo = mix(albedo, albedo * vec3(1.15, 0.95, 0.6), autumn_g * lush * 0.35);
	// Spring: fresh, lighter green.
	float spring_g = 1.0 - smoothstep(0.04, 0.2, season) + smoothstep(0.96, 1.0, season);
	albedo = mix(albedo, albedo * vec3(1.04, 1.16, 0.82), spring_g * lush * 0.6);

	// Ash settles on the upward faces of rock.
	float dust = ash * smoothstep(0.55, 0.9, dot(nrm, up)) * rock * 0.6;
	albedo = mix(albedo, vec3(0.34, 0.335, 0.33), dust);

	// The shore.
	if (h < 2.8 && h > -2.5) {
		// Dead shores are ash: pale grey dry sand above a band of dark, wet ash sand.
		float lum = dot(albedo, vec3(0.3, 0.59, 0.11));
		albedo = mix(albedo, vec3(lum) * vec3(0.86, 0.87, 0.9) * mix(1.1, 0.72, smoothstep(120.0, 420.0, view_d)), w[4] * dead * 0.8);
		albedo = mix(albedo, vec3(lum) * vec3(0.6, 0.61, 0.64), (w[10] + w[11] * 0.5) * dead * 0.8 * (1.0 - under * 0.7));
		// A wrack line of dark drift at the top of the wet sand.
		float wrack = (1.0 - smoothstep(0.0, 0.25 + xs_px, abs(xs - damp_x - 0.4))) * smoothstep(0.45, 0.7, bn2) * (w[4] + w[10]);
		albedo *= 1.0 - wrack * 0.45 * (1.0 - dead * 0.5);
		// Wet rock near the waterline, with a band of dark weed at the tide line.
		float rocky = w[1] + w[9] + w[12];
		float wet_rock = rocky * (1.0 - smoothstep(0.2, 1.9, h));
		albedo *= 1.0 - wet_rock * 0.4;
		rough = mix(rough, 0.25, wet_rock * 0.9);
		// (M8 world: in patches: one unbroken band of weed drew the height map's polygons round every rock on a flat beach.)
		float weed = (rocky + w[11] * 0.5) * smoothstep(-0.6, -0.25, h) * (1.0 - smoothstep(0.15, 0.42, h + (bn2 - 0.5) * 0.25))
			* smoothstep(0.36, 0.6, fbm2o(p * 0.42 + 41.0));
		albedo = mix(albedo, mix(vec3(0.03, 0.045, 0.02), vec3(0.06, 0.055, 0.04), dead), weed * 0.65);
		// Tide pools in the rock platforms and shingle: still water mirroring the sky.
		float pool = (w[12] + w[11] * 0.6) * smoothstep(-0.6, 0.0, xs) * (1.0 - smoothstep(2.0, 3.2, xs))
			* smoothstep(0.6, 0.64, fbm2o(p * 0.45 + 31.0) + (bn2 - 0.5) * 0.1);
		if (pool > 0.01) {
			float fres = 0.02 + 0.98 * pow(1.0 - max(dot(up, V), 0.0), 5.0);
			albedo = mix(albedo, vec3(0.02, 0.035, 0.035), pool * 0.85);
			rough = mix(rough, 0.03, pool);
			nrm = normalize(mix(nrm, up, pool));
			wet_sheen += sky_estimate(reflect(-V, up), up, sun_direction) * fres * pool;
		}
		// Swash: each wave runs up the beach behind a bright foam edge and drains back, leaving the sand
		// glistening for a few seconds. In step with the breakers drawn by ocean.gdshader.
		float swash_k = (1.0 - smoothstep(1.1, 1.7, h)) * (1.0 - smoothstep(3.6, 4.6, xs)) * (1.0 - bridge);
		if (swash_k > 0.0 && xs > -1.5) {
			float x = surf_clock(p, TIME);
			float nw = floor(x);
			float u = fract(x);
			float rmax = swash_max(p, nw);
			// (M8 world: the distance inland comes from a height map of 1.2 m texels, so its lines kink at every texel; a wobble
			// of about a metre turns the white polygons round a beach's rocks back into a wandering edge.)
			float xs_w = xs + (bn2 - 0.5) * 1.1 + (vnoise(p * 1.7 + 5.0) - 0.5) * 0.6;
			float film = swash_edge(u, rmax) - xs_w;
			float t_dry;
			if (film > 0.0) t_dry = 0.0;
			else {
				float un = swash_uncover(xs, rmax);
				if (u > un) t_dry = (u - un) * SURF_PERIOD;
				else {
					float un_prev = swash_uncover(xs, swash_max(p, nw - 1.0));
					t_dry = un_prev > 1.5 ? 99.0 : (u + 1.0 - un_prev) * SURF_PERIOD;
				}
			}
			float glisten = exp(-max(t_dry, 0.0) / 2.4) * swash_k;
			albedo *= 1.0 - 0.2 * glisten;
			rough = mix(rough, 0.07, glisten * 0.85);
			float aa = max(xs_px, 0.03);
			float water = smoothstep(-aa, aa, film) * swash_k;
			float depth = smoothstep(0.0, 1.6, film);
			vec3 tint = mix(vec3(0.42, 0.56, 0.58), vec3(0.5, 0.52, 0.5), dead);
			albedo = mix(albedo, albedo * tint, water * (0.35 + 0.45 * depth));
			rough = mix(rough, 0.04, water);
			nrm = normalize(mix(nrm, up, water * 0.85));
			float fres = 0.02 + 0.98 * pow(1.0 - max(dot(up, V), 0.0), 5.0);
			wet_sheen += sky_estimate(reflect(-V, up), up, sun_direction) * fres * water * 0.9;
			// Foam: the leading edge of the uprush, lace trailing behind it, scraps left by the backwash.
			float fw = max(0.16, xs_px * 1.6);
			float front_line = water * (1.0 - smoothstep(fw * 0.4, fw * 2.2, film));
			float trail = water * (1.0 - smoothstep(0.0, 1.3, film));
			float lace = view_d < 140.0 ? foam_lace(p, TIME) : fbm2o(p * 1.7 + vec3(TIME * 0.1));
			float strength = 1.0 - smoothstep(SWASH_RISE, 0.9, u) * 0.7;
			// (The line keeps a pixel's width at any range, so from high up it would outline every coast in thick white.)
			// (M8 world: not on cliffs, where the line collapses to a white zig-zag along the height map's triangles.)
			// (And the edge of the run-up breaks into lace instead of one unbroken line, which read as a white rope in stills.)
			float foam = clamp(front_line * smoothstep(0.12, 0.5, lace) * (0.5 + 0.7 * lace) + trail * lace * 0.5, 0.0, 1.0) * strength * (1.0 - smoothstep(170.0, 430.0, view_d))
				* (1.0 - 0.92 * smoothstep(0.6, 1.4, grad3));
			vec3 foam_col = mix(vec3(0.86, 0.88, 0.86), vec3(0.76, 0.76, 0.73), dead);
			albedo = mix(albedo, foam_col, foam);
			rough = mix(rough, 0.6, foam);
			wet_sheen *= 1.0 - foam;
			dbg.g = max(water, glisten * 0.5);
		}
	}

	// Life tints the ground subtly even where the grass layer is thin.
	albedo = mix(albedo, albedo * vec3(0.85, 1.05, 0.8), life * 0.3);
	// M8 world: healed land reads lush and composed. Broad drifts of colour through the green: deep cool hollows, warm
	// sunlit dry grass on the crests. And living rock wears moss: green creeps over the gullies' faces from their tops,
	// where before they cut the hillsides as dark gashes.
	if (life > 0.2) {
		float drift_g = smoothstep(0.32, 0.68, fbm2o(p * 0.031 + 11.0) + clamp(-lap3 * 0.8, -0.18, 0.18));
		vec3 lush_tone = mix(vec3(0.74, 0.92, 0.72), vec3(1.14, 1.06, 0.74), drift_g);
		albedo *= mix(vec3(1.0), lush_tone, lush * flat_ground * (1.0 - winter * 0.7) * 0.85);
		float rock_moss = smoothstep(0.42, 0.72, fbm2o(p * 0.21 + 23.0) * 0.7 + bn2 * 0.3 + (life - 0.55) * 0.6 + clamp(lap3 * 0.3, -0.05, 0.1));
		rock_moss *= smoothstep(0.3, 0.7, life) * (1.0 - ash_w) * (1.0 - tide_rock) * rock * (1.0 - sheer * 0.45) * (1.0 - winter * 0.5);
		vec3 moss_c = mix(vec3(0.06, 0.1, 0.03), vec3(0.15, 0.2, 0.06), bn2);
		albedo = mix(albedo, moss_c, rock_moss * 0.88);
		rough = mix(rough, 0.9, rock_moss);
	}

	// Distant forest: beyond the range where the real trees are drawn, living ground grows a canopy of
	// clumped crowns in the shading itself (like a forest seen from a plane), so the oasis still reads
	// as woodland from orbit. Crowns are bumps in the normal with dark gaps between them.
	float canopy_k = smoothstep(380.0, 560.0, view_d) * smoothstep(0.5, 0.82, life) * (1.0 - rock) * (1.0 - beach);
	if (canopy_k > 0.01) {
		vec3 cp = p * 0.16;
		float c1 = fbm3(cp);
		float c2 = fbm3(cp * 2.3 + 11.0);
		float crown = smoothstep(0.38, 0.62, c1 * 0.7 + c2 * 0.3);
		vec3 cn = up;
		if (quality > 0) {  // crowns as bumps (low: flat, only the colour)
			vec3 tn = normalize(cross(up, abs(up.y) < 0.99 ? vec3(0.0, 1.0, 0.0) : vec3(1.0, 0.0, 0.0)));
			vec3 bt = cross(up, tn);
			float e = 0.6;
			float gx = fbm3((p + tn * e) * 0.16) - c1;
			float gy = fbm3((p + bt * e) * 0.16) - c1;
			cn = normalize(up - (tn * gx + bt * gy) * 6.0);
		}
		vec3 leaf = mix(vec3(0.05, 0.1, 0.03), vec3(0.14, 0.22, 0.07), c2);
		leaf = mix(leaf, vec3(0.2, 0.24, 0.08), smoothstep(0.7, 0.9, c2) * 0.5); // sunlit crown tops
		leaf = mix(leaf * 0.35, leaf, crown);  // shadowed gaps between crowns
		albedo = mix(albedo, leaf, canopy_k);
		nrm = normalize(mix(nrm, cn, canopy_k));
		rough = mix(rough, 0.85, canopy_k);
	}

	if (live) {
		vec2 lava = lava_c;
		// Fresh basalt: dark volcanic rock where lava set, weathering back as life returns.
		float basalt = s2.r * (1.0 - lush * 0.8);
		if (basalt > 0.01) {
			vec4 ba;
			vec3 bnm;
			float br;
			if (use_textures) {
				layer_sample(8, p, up, n, dpdx, dpdy, pax, S0, S1, pk, kd, ba, bnm, br);
			} else {
				ba = fallback_albedo(8, p);
				bnm = n;
				br = FALLBACK_ROUGH[8];
			}
			albedo = mix(albedo, ba.rgb, basalt);
			nrm = normalize(mix(nrm, bnm, basalt));
			rough = mix(rough, br, basalt);
		}
		// Lava: a glowing flow that crusts over and cracks as it cools.
		float cover = smoothstep(0.003, 0.05, lava.x);
		float heat = cover > 0.0 ? lava.y : s2.b * 0.6;
		if (heat > 0.01) {
			float flow_n = fbm3(p * 0.45 + vec3(TIME * 0.06, 0.0, TIME * 0.04));
			float cells = fbm3(p * 1.3 + flow_n * 2.0);
			float crack = 1.0 - smoothstep(0.0, 0.035 + heat * 0.09, abs(cells - 0.5));
			// Even fresh lava carries dark crust plates; only cracks and the hottest channels glow.
			float crust = smoothstep(0.97, 0.55, heat + (flow_n - 0.5) * 0.5);
			// Plates of skin ride even on fresh lava; the glow shows in the seams between them.
			float plates = smoothstep(0.42, 0.62, fbm3(p * 0.8 - flow_n * 1.5));
			crust = max(crust, plates * 0.7);
			// Saturated reds and oranges, and not too bright: past about 1.5 AgX bleaches any colour to a flat peach. The
			// crust's dark plates and the channels' slow pulse carry the detail; bloom adds the glow around it.
			vec3 hot = mix(vec3(0.9, 0.05, 0.005), vec3(1.0, 0.27, 0.02), smoothstep(0.45, 1.0, heat));
			float channel_k = smoothstep(0.46, 0.6, fbm3(p * 0.22 + flow_n * 0.9));
			float glow = mix(1.0, crack, max(crust, mix(0.92, 0.42, channel_k))) * smoothstep(0.08, 0.5, heat);
			albedo = mix(albedo, vec3(0.035, 0.03, 0.03), max(cover, smoothstep(0.0, 0.3, heat)) * 0.9);
			rough = mix(rough, mix(0.35, 0.8, crust), cover);
			lava_glow = hot * glow * (0.45 + 1.15 * heat * heat * mix(0.55, 1.0, channel_k));
		}
	}
	// M7 cover (dynamics): marsh, roots, burn scars and the damp soil's darkening, on the finished ground.
	// (Called before the wet ground below, not after it: the wet film and puddles lie on top of the marsh and
	// roots, and the include's damp satin roughness would otherwise dull every puddle.)
	// (M8 world: ash drinks water: the ground water under dead land, a sim state, hardly shows on it. It covered most of
	// the dead land, darkened and glossy all the time: the "wet clay" look.)
	float damp_scale = mix(1.0, 0.22, ash_w * (1.0 - life));
	apply_cover(d, damp_scale, albedo, rough, nrm);  // M7 cover

	// ---- Wet ground (M7) ------------------------------------------------------------------------------
	// Soaked ground darkens (porous soil, sand and ash most), turns glossy and mirrors the sky; hollows hold
	// puddles. Sources: water that ran or stood here recently (the sim's wetness and its water film), the
	// rain falling now, and the soaked soil (cover.a, the dynamics' damp look; without the cover state, the
	// moisture).
	float rain = rain_at(up);
	float film = has_water ? texture(water_map, d).r : 0.0;   // the water shader draws more than 4 mm
	// (M8 world: a soft ramp, broken up by noise. A hard one drew thin pale contour lines of old water over the dead
	// land, and they shone at dusk and at night.)
	float soak = max(s2.g, smoothstep(0.001, 0.03, film) * smoothstep(0.25, 0.6, bn2 + film * 8.0));
	float damp_soil = has_cover ? cov.a * 0.7 * damp_scale : smoothstep(0.6, 1.0, moist) * (1.0 - ash_w * 0.5) * life * 0.3;
	// M8 world: damp soil only darkens. Only a film of water (`gloss`: what ran here, the rain falling now) shines: wet
	// ground mirroring the sky at grazing angles read paler than dry ground, like marble veins over the land.
	float gloss = clamp(max(soak, rain * 0.8), 0.0, 1.0) * (1.0 - under);
	// Ash is bone dry unless water reached it. (M8 world: moisture alone doesn't count: the dead land holds 0.3-0.7 of it
	// from the start, and this ramp made ALL of it wet: darkened, glossy and mirroring the sky, the "grey dough" look.)
	float wet_ash = has_cover ? 0.0 : smoothstep(0.8, 1.0, moist) * ash_w * flat_ground * (1.0 - life);
	float wetness = clamp(max(max(soak, rain * 0.8), max(damp_soil, wet_ash * 0.75)), 0.0, 1.0) * (1.0 - under);
	vec3 wet_n = nrm;
	if (wetness > 0.01) {
		// The cover include already darkened damp soil by about 0.32 x cover.a: add only the rest.
		float dark = wetness * mix(0.25, 0.55, porous);
		albedo *= min((1.0 - dark) / (1.0 - 0.32 * cov.a * damp_scale), 1.0);
		albedo = mix(albedo, albedo * albedo * 4.0, wetness * 0.12);   // a little richer, more saturated
		rough = mix(rough, 0.14, gloss * mix(0.75, 0.55, porous));
		// Water fills the fine relief: the bumps soften under a film.
		nrm = normalize(mix(nrm, n, gloss * 0.35));
		// Puddles: soaked hollows on gentle ground hold a still film that mirrors the sky.
		float hollow = clamp(lap1 * 9.0 + lap3 * 2.0 + (bn2 - 0.5) * 0.7 + (fbm2o(p * 0.6) - 0.5) * 0.5, -1.0, 1.0);
		// Only water makes puddles: what the sim left here, or rain falling now (then the deepest hollows).
		float wet_src = max(soak, rain * 0.6);
		float puddle = smoothstep(0.55, 0.9, wet_src + hollow * 0.5) * smoothstep(0.1, 0.4, wet_src)
			* (1.0 - smoothstep(0.02, 0.06, slope)) * (1.0 - rock) * (1.0 - beach) * (1.0 - smoothstep(0.004, 0.008, film));
		// (M8 world: ash drinks a trickle: it holds puddles only while the rain falls on it.)
		puddle *= mix(1.0, smoothstep(0.05, 0.4, rain), ash_w);
		vec3 pn = up;
		if (rain > 0.02 && view_d < 45.0) {
			vec2 ruv = ax0 == 0 ? p.zy : (ax0 == 1 ? p.xz : p.xy);
			vec3 A0;
			vec3 B0;
			vec2 qd;
			vec2 qd2;
			vec2 qd3;
			axis_plane(ax0, p, vec3(0.0), vec3(0.0), qd, qd2, qd3, A0, B0);
			vec2 rs = rain_ripples(ruv, TIME, rain) * (1.0 - smoothstep(25.0, 45.0, view_d));
			pn = normalize(up - (A0 * rs.x + B0 * rs.y) * 0.6);
			// Drops pock the wet ground around the puddles too.
			nrm = normalize(nrm - (A0 * rs.x + B0 * rs.y) * 0.15 * wetness);
		}
		if (puddle > 0.01) {
			albedo = mix(albedo, albedo * vec3(0.5, 0.52, 0.5), puddle);
			rough = mix(rough, 0.02, puddle);
			nrm = normalize(mix(nrm, pn, puddle));
		}
		wet_n = nrm;
		float fres = 0.02 + 0.98 * pow(1.0 - max(dot(wet_n, V), 0.0), 5.0);
		// Glossy wet ground reflects a blurred sky; puddles a sharp one. (M8 world: damp rough ground is darker, it
		// never mirrors the sky at full strength: wet rock read paler than dry rock, like marble veins.)
		fres = mix(min(fres, 0.3), fres, puddle);
		float mirror = mix(gloss * 0.28, 1.0, puddle);
		wet_sheen += sky_estimate(reflect(-V, wet_n), up, sun_direction) * fres * mirror;
		dbg_wet = vec2(wetness, puddle);
	}

	if (debug_view == 1) albedo = surf.rgb;
	if (debug_view == 2) albedo = vec3(w[0] + w[7] + w[16], w[1] + w[9] + w[12], w[4] + w[10] + w[11]);
	if (debug_view == 3) albedo = textureLod(albedo_array, vec3(UV, 0.0), 6.0).rgb; // raw ash sample
	if (debug_view == 4) albedo = dbg * 0.6 + albedo * 0.2;
	if (debug_view == 5) albedo = mix(albedo * 0.3, vec3(0.1, 0.3, 1.0), dbg_wet.x) + vec3(0.0, 0.6, 0.6) * dbg_wet.y;
	if (debug_view == 6) albedo = vec3(lw[1] > 0.0 ? 1.0 : 0.6, lw[2] > 0.0 ? 1.0 : 0.0, lw[3] > 0.0 ? 1.0 : 0.0) * 0.5;
	if (debug_view == 7) albedo = vec3(cov.r, cov.g, h > 0.0 ? 0.7 : 0.0) * 0.8 + vec3(bridge * 0.2);
	ALBEDO = albedo;
	ROUGHNESS = 0.8;  // (read only by screen-space reflections, which don't look at the ground; see v_lit_rough)
	SPECULAR = 0.4;
	NORMAL = normalize((VIEW_MATRIX * vec4(n, 0.0)).xyz);
	v_lit_normal = normalize((VIEW_MATRIX * vec4(nrm, 0.0)).xyz);
	v_lit_rough = rough;
	float cavity = mix(0.75, 1.0, smoothstep(0.0, 0.6, dot(nrm, up))) * cav_extra;
	// Gullies and hollows collect shade; crests catch the sky.
	cavity *= clamp(1.0 - lap3 * 0.12, 0.8, 1.05);
	AO = cavity;
	EMISSION = albedo * sky_ambient(p, nrm) * cavity + wet_sheen * (0.25 + 0.75 * daylight(p)) * v_cloud;

	// Ash crystals: cold glints by day, a faint pale glow at night.
	vec3 glint_q = p * 3.0;
	float glint_cell = hash3(floor(glint_q));
	// (Round, around each cell's centre: whole grid cells cut by the ground read as square white specks.)
	// (M8 world: from 0.08-0.3: 20 cm discs read as hail lying on the ash.)
	float glint_round = 1.0 - smoothstep(0.02, 0.1, length(fract(glint_q) - 0.5));
	// (Not on the seabed, where they read as stars lying on the water, and only near enough to be a grain.)
	float glints = step(0.965, glint_cell) * glint_round * crystal * smoothstep(-0.2, 0.2, h) * (1.0 - smoothstep(45.0, 110.0, view_d));
	float facing = pow(max(dot(reflect(-sun_direction, nrm), V), 0.0), 24.0);
	float dry = 1.0 - wetness;
	// M7: close up (high and ultra), single crystal grains a few centimeters apart, each with its own
	// tilted facet, flash as the view or the sun moves: dense in the crystal fields, rare on plain ash.
	float grain_k = quality >= 2 ? (1.0 - smoothstep(18.0, 40.0, view_d)) * ash_area : 0.0;
	if (grain_k > 0.01) {
		vec3 gc = floor(p * 14.0);
		float gh = hash3(gc);
		float grain = step(1.0 - (0.05 + crystal * 0.3), gh) * (1.0 - smoothstep(0.12, 0.42, length(fract(p * 14.0) - 0.5)));
		vec3 facet = normalize(up + (vec3(hash3(gc + 11.0), hash3(gc + 23.0), hash3(gc + 37.0)) - 0.5) * 0.7);
		float flash = pow(max(dot(reflect(-sun_direction, facet), V), 0.0), 300.0);
		EMISSION += vec3(0.85, 0.93, 1.0) * grain * flash * grain_k * daylight(p) * v_cloud * 40.0 * dry;
	}
	EMISSION += vec3(0.9, 0.95, 1.0) * glints * facing * daylight(p) * 6.0 * dry * (1.0 - grain_k * 0.7);
	EMISSION += vec3(0.45, 0.62, 0.75) * crystal * (0.04 + glints * 0.6) * (1.0 - daylight(p));
	EMISSION += lava_glow;
	EMISSION += blight_glow * (1.0 - daylight(p)) * (0.7 + 0.3 * sin(TIME * 0.8 + fbm3(p * 0.1) * 6.0));
	// (M8 world dev: 8 = the sim's wetness in red, a thin water film in green, moisture in blue, unlit.)
	if (debug_view == 8) {
		ALBEDO = vec3(0.0);
		EMISSION = vec3(s2.g, smoothstep(0.0, 0.01, film), moist);
	}
	if (debug_view == 9) {
		ALBEDO = vec3(0.0);
		EMISSION = vec3(cov.a, cov.r, cov.g);
	}

	// Caustics: sunlight focused by the waves dances on the shallow seabed, and (M7) on the beds of rivers,
	// lakes and deep puddles. Two drifting webs on high and ultra, one on medium, none on low.
	float sea_k = h < 0.0 ? smoothstep(0.0, -0.6, h) * (1.0 - smoothstep(-2.0, -9.0, h)) * (1.0 - bridge) : 0.0;
	float pool_k = smoothstep(0.04, 0.3, film) * (1.0 - smoothstep(2.0, 6.0, film));
	float depth_k = max(sea_k, pool_k);
	// (Fine filaments: they fade by 130 m, where they would only read as a pattern.)
	float caustic_far = 1.0 - smoothstep(45.0, 130.0, view_d);
	if (depth_k > 0.01 && quality > 0 && caustic_far > 0.0) {
		int cax = au.x > au.y ? (au.x > au.z ? 0 : 2) : (au.y > au.z ? 1 : 2);
		vec2 cuv = cax == 0 ? p.zy : (cax == 1 ? p.xz : p.xy);
		float c = caustic_net(cuv / 13.0, TIME * 0.42, quality >= 2 ? 5 : 3);
		float lit = max(dot(up, sun_direction), 0.0) * v_cloud;
		EMISSION += vec3(0.62, 0.92, 0.95) * c * depth_k * lit * 0.32 * caustic_far;
	}
}

void light() {
	float shade = ATTENUATION;
	if (LIGHT_IS_DIRECTIONAL) {
		shade *= v_cloud * planet_shadow(v_world, (INV_VIEW_MATRIX * vec4(LIGHT, 0.0)).xyz);
	}
	planet_light(v_lit_normal, LIGHT, VIEW, LIGHT_COLOR, shade, v_lit_rough, DIFFUSE_LIGHT, SPECULAR_LIGHT);
}
