// Planet terrain. Chunks are flat grids placed on a cube face and displaced from the height cubemap
// (see Terrain.gd). Ground materials blend from the surface cubemap: ash, life, moisture, crystals.
// On top of the material blend: level rock strata on cliffs, wind-built dunes and crusts on the ash
// plains, and the shore (wet sand, swash and foam in step with the sea's breaking waves, tide pools).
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
uniform float texel_angle = 0.003068;
// 0 = normal, 1 = surface data (ash, life, moisture), 2 = layer weights (ash, rock, sand),
// 3 = raw ash sample, 4 = v2 zones (red: cliff/strata, green: shore wet/swash, blue: dunes)
uniform int debug_view = 0;

// Ground material layers (see game/assets/textures/terrain/materials.json for the order):
// 0 ash, 1 rock, 2 grass, 3 soil, 4 sand, 5 riverbed, 6 moss, 7 ash_crust, 8 basalt,
// 9 cliff, 10 wet_sand, 11 pebbles, 12 shore_rock, 13 mud, 14 forest_floor, 15 meadow, 16 burnt
uniform bool use_textures = false;
uniform sampler2DArray albedo_array : source_color, filter_linear_mipmap_anisotropic, repeat_enable;
uniform sampler2DArray normal_array : hint_normal, filter_linear_mipmap_anisotropic, repeat_enable;
const int LAYERS = 17;
// Meters of ground per texture tile, normal-map strength and albedo scale, per layer
// (tile sizes from materials.json; ash is pale in the source and toned down to read against clouds).
const float tile_m[17] = {5.0, 9.0, 4.0, 4.0, 5.0, 3.0, 3.0, 5.0, 5.0, 10.0, 4.0, 2.5, 4.0, 3.0, 3.0, 4.0, 5.0};
const float normal_strength[17] = {0.55, 1.1, 0.7, 0.8, 0.7, 1.0, 0.8, 1.0, 1.0, 1.2, 0.6, 1.0, 1.1, 0.8, 0.8, 0.7, 0.9};
const float albedo_scale[17] = {0.44, 0.95, 1.05, 1.0, 0.8, 1.0, 1.0, 0.75, 1.0, 1.0, 1.0, 1.0, 1.0, 1.0, 1.0, 1.05, 1.0};
// Far away a layer is sampled with tiles this many times larger: detail at the scale the eye can see,
// and no visible repetition (the near scale fades out between NEAR_END and FAR_START meters).
const float far_mult[17] = {4.0, 3.0, 4.0, 4.0, 4.0, 4.0, 4.0, 5.0, 4.0, 3.0, 4.0, 3.0, 3.0, 4.0, 4.0, 4.0, 4.0};
const float NEAR_END = 26.0;
const float FAR_START = 72.0;
// Beyond VFAR_START the far tiles grow four times again (high and orbit views).
const float VFAR_START = 220.0;
const float VFAR_END = 420.0;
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
}

// Ground normal from the height map, `texels` apart, and the Laplacian there (mean of the four
// neighbours minus the centre: > 0 in hollows and gullies, < 0 on ridges and crests).
vec3 ground_normal(vec3 d, float texels, float hc, out float lap) {
	vec3 t = normalize(cross(d, abs(d.y) < 0.99 ? vec3(0.0, 1.0, 0.0) : vec3(1.0, 0.0, 0.0)));
	vec3 b = cross(d, t);
	float e = texel_angle * texels;
	vec3 dl = normalize(d - t * e);
	vec3 dr = normalize(d + t * e);
	vec3 dd = normalize(d - b * e);
	vec3 du = normalize(d + b * e);
	float hl = ground_h(dl);
	float hr = ground_h(dr);
	float hd = ground_h(dd);
	float hu = ground_h(du);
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

// Triplanar sample of one ground layer at one scale: albedo (rgb) + height (a), normal offset, roughness.
void layer_tri(int layer, float scale, vec3 p, vec3 dpdx, vec3 dpdy, vec3 w, out vec4 alb, out vec3 nx, out float rough) {
	float L = float(layer_slot(layer));
	float ns = normal_strength[layer];
	alb = vec4(0.0);
	nx = vec3(0.0);
	rough = 0.0;
	// Ash ripples run across the prevailing wind: each projection turns the image with the wind as it
	// appears in that plane (a constant per plane, so nothing swims).
	bool windy = layer == 0;
	vec2 rx = vec2(1.0, 0.0);
	vec2 ry = windy ? normalize(vec2(PREVAILING_WIND.x, PREVAILING_WIND.z)) : vec2(1.0, 0.0);
	vec2 rz = vec2(1.0, 0.0);
	if (w.x > 0.01) tri_proj(L, ns, p.zy * scale, dpdx.zy * scale, dpdy.zy * scale, vec3(0.0, 0.0, 1.0), vec3(0.0, 1.0, 0.0), rx, w.x, alb, nx, rough);
	if (w.y > 0.01) tri_proj(L, ns, p.xz * scale, dpdx.xz * scale, dpdy.xz * scale, vec3(1.0, 0.0, 0.0), vec3(0.0, 0.0, 1.0), ry, w.y, alb, nx, rough);
	if (w.z > 0.01) tri_proj(L, ns, p.xy * scale, dpdx.xy * scale, dpdy.xy * scale, vec3(1.0, 0.0, 0.0), vec3(0.0, 1.0, 0.0), rz, w.z, alb, nx, rough);
}

// Cliff layers map V to the height (up the planet), so strata stay level everywhere on the sphere.
// U runs along the two cube axes across the dominant one (the cube face this point is on); the two side
// projections blend by the normal.
void layer_cliff(int layer, float scale, vec3 p, vec3 up, vec3 n, vec3 dpdx, vec3 dpdy, out vec4 alb, out vec3 nx, out float rough) {
	float L = float(layer_slot(layer));
	float ns = normal_strength[layer];
	vec3 a = abs(up);
	vec3 G = vec3(0.0, 1.0, 0.0);
	vec3 H = vec3(0.0, 0.0, 1.0);
	if (a.y >= a.x && a.y >= a.z) G = vec3(1.0, 0.0, 0.0);
	else if (a.z >= a.x) { G = vec3(1.0, 0.0, 0.0); H = vec3(0.0, 1.0, 0.0); }
	float wg = pow(abs(dot(n, G)), 4.0);
	float wh = pow(abs(dot(n, H)), 4.0);
	float ws = max(wg + wh, 1e-5);
	wg /= ws;
	wh /= ws;
	float v = -length(p) * scale;   // image top = uphill
	float vx = -dot(dpdx, up) * scale;
	float vy = -dot(dpdy, up) * scale;
	alb = vec4(0.0);
	nx = vec3(0.0);
	rough = 0.0;
	// -up is the +V direction, so the projection plane's "B" axis is -up.
	if (wg > 0.01) tri_proj(L, ns, vec2(dot(p, H) * scale, v), vec2(dot(dpdx, H) * scale, vx), vec2(dot(dpdy, H) * scale, vy), H, -up, vec2(1.0, 0.0), wg, alb, nx, rough);
	if (wh > 0.01) tri_proj(L, ns, vec2(dot(p, G) * scale, v), vec2(dot(dpdx, G) * scale, vx), vec2(dot(dpdy, G) * scale, vy), G, -up, vec2(1.0, 0.0), wh, alb, nx, rough);
}

bool is_cliff_layer(int layer) {
	return layer == 1 || layer == 9;
}

// A layer at the scale(s) the distance calls for: near tiles close up, far tiles beyond FAR_START,
// very far tiles beyond VFAR_END, two of them blended in between.
void layer_scale(int layer, bool cl, float s, float k, vec3 p, vec3 up, vec3 n, vec3 dpdx, vec3 dpdy, vec3 tw,
		inout vec4 a, inout vec3 nx, inout float r) {
	vec4 a1;
	vec3 n1;
	float r1;
	if (cl) layer_cliff(layer, s, p, up, n, dpdx, dpdy, a1, n1, r1);
	else layer_tri(layer, s, p, dpdx, dpdy, tw, a1, n1, r1);
	a += a1 * k;
	nx += n1 * k;
	r += r1 * k;
}

void layer_sample(int layer, vec3 p, vec3 up, vec3 n, vec3 dpdx, vec3 dpdy, vec3 tw, vec3 kd,
		out vec4 alb, out vec3 nrm, out float rough) {
	vec4 a = vec4(0.0);
	vec3 nx = vec3(0.0);
	float r = 0.0;
	bool cl = is_cliff_layer(layer);
	float s = 1.0 / tile_m[layer];
	// Bigger tiles keep their pattern but not their full relief (giant ripples would corrugate the land).
	vec3 nk = vec3(1.0, 0.6, 0.4);
	if (kd.x > 0.01) layer_scale(layer, cl, s, kd.x, p, up, n, dpdx, dpdy, tw, a, nx, r);
	if (kd.y > 0.01) {
		vec3 n0 = nx;
		layer_scale(layer, cl, s / far_mult[layer], kd.y, p, up, n, dpdx, dpdy, tw, a, nx, r);
		nx = n0 + (nx - n0) * nk.y;
	}
	if (kd.z > 0.01) {
		vec3 n0 = nx;
		layer_scale(layer, cl, s / (far_mult[layer] * 4.0), kd.z, p, up, n, dpdx, dpdy, tw, a, nx, r);
		nx = n0 + (nx - n0) * nk.z;
	}
	float ks = max(kd.x + kd.y + kd.z, 1e-4);
	a /= ks;
	nx /= ks;
	r /= ks;
	alb = vec4(a.rgb * albedo_scale[layer], a.a);
	// Soft powder: the ash keeps its ripples but at a third less contrast than the source.
	if (layer == 0) alb.rgb = mix(vec3(0.46 * albedo_scale[0]), alb.rgb, 0.68);
	if (layer == 0 || layer == 7) alb.rgb *= vec3(1.0, 0.97, 0.92); // ash is warm grey, never snow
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
	float h = ground_h(d);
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
	vec3 n = ground_normal(d, 1.0, h, lap1);
	// Materials follow the broader shape of the land, not every 1 m erosion rill.
	vec3 n3 = ground_normal(d, 3.0, h, lap3);
	float slope = 1.0 - dot(n3, up);
	// Distance inland from the waterline, estimated from height and slope (exact on a plane): the shore's
	// bands (wet sand, swash, foam) keep their width on steep and flat coasts alike.
	float cos3 = max(dot(n3, up), 0.2);
	float grad3 = sqrt(max(1.0 - cos3 * cos3, 0.0)) / cos3;
	float xs = h / max(grad3, 0.04);
	float xs_px = min(fwidth(xs), 2.0);
	vec4 s2 = live ? texture(surface2_map, d) : vec4(0.0);   // basalt, wet, heat, lava cover
	// Blurrier mips with distance: fine strata and ripples alias into moire far away.
	float mip_bias = 1.0 + 1.2 * smoothstep(60.0, 300.0, view_d);
	vec3 dpdx = dFdx(p) * mip_bias;
	vec3 dpdy = dFdy(p) * mip_bias;
	float far_k = smoothstep(NEAR_END, FAR_START, view_d);
	float vfar_k = smoothstep(VFAR_START, VFAR_END, view_d);
	vec3 kd = vec3(1.0 - far_k, far_k - vfar_k, vfar_k);   // weights of the near, far and very far tiles

	// Break up every boundary with noise so blends never look like smooth gradients.
	float bn = fbm3(p * 0.12);
	float bn2 = fbm3(p * 0.9 + 7.0);
	float macro = fbm2o(p * 0.022 + 41.0);   // ~45 m zones: shingle stretches, crust pans, flower meadows

	float winter = smoothstep(0.66, 0.8, season) * (1.0 - smoothstep(0.92, 1.0, season));
	float autumn_g = smoothstep(0.45, 0.6, season) * (1.0 - smoothstep(0.85, 0.95, season));

	float w[17];
	for (int i = 0; i < LAYERS; i++) w[i] = 0.0;
	float rock = smoothstep(0.26, 0.42, slope + (bn - 0.5) * 0.12);
	float sheer = smoothstep(0.34, 0.56, slope + (bn - 0.5) * 0.1);     // bare stratified cliff
	float beach_x = 5.0 + bn * 8.0;
	float beach = max(1.0 - smoothstep(beach_x - 2.5, beach_x + 1.0, xs), 1.0 - smoothstep(0.5 + bn * 0.6, 0.9 + bn * 0.8, h));
	beach *= (1.0 - smoothstep(2.6, 3.6, h)) * (1.0 - rock);
	float under = 1.0 - smoothstep(-1.5, 0.2, h);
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
	float wet_zone = (1.0 - smoothstep(damp_x - 0.6, damp_x + 0.4, xs)) * (1.0 - smoothstep(1.4, 2.0, h));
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
	// on dead land the rim is dried, crusted silt and the gravel half buried in ash.
	float bed = smoothstep(0.78, 0.97, moist) * flat_ground * (1.0 - under) * mix(1.2, 0.55, dead);
	float rim = smoothstep(0.62, 0.8, moist) * (1.0 - smoothstep(0.86, 0.97, moist)) * flat_ground * (1.0 - under);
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
		scar = smoothstep(0.66, 0.72, fbm2o(q_scar * 0.022 + 77.0) + (bn - 0.5) * 0.08);
	}
	float crust_k = max(max(pan, smoothstep(0.55, 0.8, bn2) * 0.6), rim * dead * 0.75);
	w[0] = ash_flat * (1.0 - crust_k) * (1.0 - scar);
	w[7] = ash_flat * crust_k * (1.0 - scar);
	w[16] = ash_flat * scar;
	w[8] = 0.0;

	// The living ground: meadow with flower patches, clover and moss in damp hollows, leaf litter under
	// the woods (more of it in autumn), soil at the fringes.
	float grass_base = flat_ground * lush * (1.0 - ash_w);
	float damp = smoothstep(0.6, 0.95, moist) * 0.4;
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
	w[14] = grass_base * forest;
	w[3] = flat_ground * edge * (1.0 - ash_w * 0.5) + flat_ground * (1.0 - ash_w) * (1.0 - lush) * (1.0 - edge) * 0.6;
	w[13] = rim * max(alive * 0.9, wet_live) * 0.9;
	w[5] += bed * (1.0 - gravel);
	w[11] += bed * gravel;

	// Normalize and sharpen with per-layer height (classic height blending).
	vec3 tw = pow(abs(n), vec3(6.0));
	tw /= (tw.x + tw.y + tw.z);
	float total = 0.0;
	for (int i = 0; i < LAYERS; i++) total += w[i];
	vec3 albedo = vec3(0.0);
	vec3 nrm = vec3(0.0);
	float rough = 0.0;
	float best = 0.0;
	vec4 sa[17];
	vec3 sn[17];
	float sr[17];
	for (int i = 0; i < LAYERS; i++) {
		w[i] /= max(total, 1e-4);
		if (w[i] > 0.015) {
			if (use_textures) {
				layer_sample(i, p, up, n, dpdx, dpdy, tw, kd, sa[i], sn[i], sr[i]);
			} else {
				sa[i] = fallback_albedo(i, p);
				sn[i] = n;
				sr[i] = FALLBACK_ROUGH[i];
			}
			best = max(best, w[i] + sa[i].a);
		}
	}
	float wsum = 0.0;
	for (int i = 0; i < LAYERS; i++) {
		if (w[i] > 0.015) {
			float hw = max(w[i] + sa[i].a - best + 0.25, 0.0) * w[i];
			albedo += sa[i].rgb * hw;
			nrm += sn[i] * hw;
			rough += sr[i] * hw;
			wsum += hw;
		}
	}
	albedo /= max(wsum, 1e-4);
	// Large-scale brightness and hue drift so tiles never repeat visibly.
	albedo *= mix(0.86, 1.12, fbm3(p * 0.045)) * mix(0.9, 1.08, fbm2o(p * 0.008 + 17.0))
		* mix(vec3(1.0), vec3(1.04, 1.0, 0.95), fbm2o(p * 0.02 + 3.0));
	nrm = normalize(nrm / max(wsum, 1e-4));
	rough /= max(wsum, 1e-4);
	albedo *= 1.0 - under * 0.35;
	float cav_extra = 1.0;
	vec3 dbg = vec3(0.0);

	// Cliffs: beds of different rock cut level through the hills. Hard beds stand out as ledges with a
	// lit top and a shadowed undercut, joints split each bed, stains and ash streak down the face, and
	// moss (where life is) or ash (where it is not) settles on the ledges.
	if (rock > 0.01) {
		float vis = 1.0 - smoothstep(0.35, 1.1, h_px);  // strata alias away beyond a few pixels per bed
		float sh = h + (fbm2o(p * 0.04) - 0.5) * 5.0 + (vnoise(p * 0.35) - 0.5) * 0.35;
		float bedf = sh / 1.45;
		float id = floor(bedf);
		float f = fract(bedf);
		float hard = hash1(id);
		float ledge = step(0.38, hard) * vis * rock;
		float top = smoothstep(0.86, 0.93, f) * ledge;
		float undercut = smoothstep(0.52, 0.8, f) * (1.0 - smoothstep(0.8, 0.86, f)) * ledge;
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
		vec3 ash_col = vec3(0.2, 0.198, 0.19);
		albedo = mix(albedo, ash_col, smoothstep(0.52, 0.78, fbm2o(qv * 1.6 + vec3(19.0))) * ash * 0.55 * rock);
		albedo *= 1.0 - undercut * 0.5;
		cav_extra *= 1.0 - undercut * 0.45;
		vec3 ledge_moss = mix(vec3(0.05, 0.085, 0.025), vec3(0.1, 0.13, 0.04), bn2);
		float green = smoothstep(0.08, 0.4, life + moist * 0.15) * (1.0 - ash * 0.7);
		albedo = mix(albedo, ledge_moss, top * green * 0.85);
		albedo = mix(albedo, ash_col * 1.1, top * ash * (1.0 - green) * 0.75);
		rough = mix(rough, 0.9, top * 0.5);
		nrm = normalize(nrm + up * top * 1.6 - up * undercut * 0.5);
		dbg.r = rock;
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
		float vein = 1.0 - smoothstep(0.0, 0.035 + 0.03 * v2, abs(v1 - 0.5));
		vein = max(vein, (1.0 - smoothstep(0.0, 0.025, abs(v2 - 0.5))) * 0.7);
		vein *= front;
		albedo = mix(albedo, vec3(0.5, 0.53, 0.56), vein * 0.6);
		rough = mix(rough, 0.35, vein);
		blight_glow = vec3(0.3, 0.5, 0.75) * vein * 0.06;
	}

	// Winter: snow settles on the high ground (the snowline sinks through the season) and frost on the
	// living land; autumn browns the grass a little.
	if (winter > 0.01) {
		float snowline = mix(70.0, 18.0, winter) + (fbm3(p * 0.05) - 0.5) * 10.0;
		float snow = smoothstep(snowline, snowline + 6.0, h) * smoothstep(0.55, 0.2, slope) * winter;
		snow = max(snow, winter * 0.35 * lush * smoothstep(0.45, 0.7, fbm3(p * 0.4)));  // frost
		vec3 snow_col = mix(vec3(0.82, 0.86, 0.92), vec3(0.95, 0.96, 0.98), fbm3(p * 1.7));
		albedo = mix(albedo, snow_col, snow);
		rough = mix(rough, 0.55, snow);
		nrm = normalize(mix(nrm, up, snow * 0.5));
	}
	albedo = mix(albedo, albedo * vec3(1.15, 0.95, 0.6), autumn_g * lush * 0.35);

	// Ash settles on the upward faces of rock.
	float dust = ash * smoothstep(0.55, 0.9, dot(nrm, up)) * rock * 0.6;
	albedo = mix(albedo, vec3(0.19, 0.19, 0.195), dust);

	// The shore.
	if (h < 2.8 && h > -2.5) {
		// Dead shores are ash: pale grey dry sand above a band of dark, wet ash sand.
		float lum = dot(albedo, vec3(0.3, 0.59, 0.11));
		albedo = mix(albedo, vec3(lum) * vec3(0.86, 0.87, 0.9) * 1.1, w[4] * dead * 0.8);
		albedo = mix(albedo, vec3(lum) * vec3(0.6, 0.61, 0.64), (w[10] + w[11] * 0.5) * dead * 0.8 * (1.0 - under * 0.7));
		// A wrack line of dark drift at the top of the wet sand.
		float wrack = (1.0 - smoothstep(0.0, 0.25 + xs_px, abs(xs - damp_x - 0.4))) * smoothstep(0.45, 0.7, bn2) * (w[4] + w[10]);
		albedo *= 1.0 - wrack * 0.45 * (1.0 - dead * 0.5);
		// Wet rock near the waterline, with a band of dark weed at the tide line.
		float rocky = w[1] + w[9] + w[12];
		float wet_rock = rocky * (1.0 - smoothstep(0.2, 1.9, h));
		albedo *= 1.0 - wet_rock * 0.4;
		rough = mix(rough, 0.25, wet_rock * 0.9);
		float weed = (rocky + w[11] * 0.5) * smoothstep(-0.6, -0.25, h) * (1.0 - smoothstep(0.15, 0.42, h + (bn2 - 0.5) * 0.25));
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
		float swash_k = (1.0 - smoothstep(1.1, 1.7, h)) * (1.0 - smoothstep(3.6, 4.6, xs));
		if (swash_k > 0.0 && xs > -1.5) {
			float x = surf_clock(p, TIME);
			float nw = floor(x);
			float u = fract(x);
			float rmax = swash_max(p, nw);
			float film = swash_edge(u, rmax) - xs;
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
			float foam = clamp(front_line * (0.55 + 0.65 * lace) + trail * lace * 0.5, 0.0, 1.0) * strength;
			vec3 foam_col = mix(vec3(0.86, 0.88, 0.86), vec3(0.76, 0.76, 0.73), dead);
			albedo = mix(albedo, foam_col, foam);
			rough = mix(rough, 0.6, foam);
			wet_sheen *= 1.0 - foam;
			dbg.g = max(water, glisten * 0.5);
		}
	}

	// Wet band in damp, living soil.
	float wet = moist * life * 0.25;
	albedo *= 1.0 - 0.35 * wet;
	rough = mix(rough, 0.25, wet * 0.8);

	// Life tints the ground subtly even where the grass layer is thin.
	albedo = mix(albedo, albedo * vec3(0.85, 1.05, 0.8), life * 0.3);

	// Distant forest: beyond the range where the real trees are drawn, living ground grows a canopy of
	// clumped crowns in the shading itself (like a forest seen from a plane), so the oasis still reads
	// as woodland from orbit. Crowns are bumps in the normal with dark gaps between them.
	float canopy_k = smoothstep(380.0, 560.0, view_d) * smoothstep(0.5, 0.82, life) * (1.0 - rock) * (1.0 - beach);
	if (canopy_k > 0.01) {
		vec3 cp = p * 0.16;
		float c1 = fbm3(cp);
		float c2 = fbm3(cp * 2.3 + 11.0);
		float crown = smoothstep(0.38, 0.62, c1 * 0.7 + c2 * 0.3);
		vec3 tn = normalize(cross(up, abs(up.y) < 0.99 ? vec3(0.0, 1.0, 0.0) : vec3(1.0, 0.0, 0.0)));
		vec3 bt = cross(up, tn);
		float e = 0.6;
		float gx = fbm3((p + tn * e) * 0.16) - c1;
		float gy = fbm3((p + bt * e) * 0.16) - c1;
		vec3 cn = normalize(up - (tn * gx + bt * gy) * 6.0);
		vec3 leaf = mix(vec3(0.05, 0.1, 0.03), vec3(0.14, 0.22, 0.07), c2);
		leaf = mix(leaf, vec3(0.2, 0.24, 0.08), smoothstep(0.7, 0.9, c2) * 0.5); // sunlit crown tops
		leaf = mix(leaf * 0.35, leaf, crown);  // shadowed gaps between crowns
		albedo = mix(albedo, leaf, canopy_k);
		nrm = normalize(mix(nrm, cn, canopy_k));
		rough = mix(rough, 0.85, canopy_k);
	}

	v_cloud = cloud_shadow(p);
	if (live) {
		vec2 lava = texture(lava_map, d).rg;
		// Fresh basalt: dark volcanic rock where lava set, weathering back as life returns.
		float basalt = s2.r * (1.0 - lush * 0.8);
		if (basalt > 0.01) {
			vec4 ba;
			vec3 bnm;
			float br;
			if (use_textures) {
				layer_sample(8, p, up, n, dpdx, dpdy, tw, kd, ba, bnm, br);
			} else {
				ba = fallback_albedo(8, p);
				bnm = n;
				br = FALLBACK_ROUGH[8];
			}
			albedo = mix(albedo, ba.rgb, basalt);
			nrm = normalize(mix(nrm, bnm, basalt));
			rough = mix(rough, br, basalt);
		}
		// Wet ground darkens and turns glossy.
		albedo *= 1.0 - 0.38 * s2.g;
		rough = mix(rough, 0.3, s2.g * 0.7);
		// Lava: a glowing flow that crusts over and cracks as it cools.
		float cover = smoothstep(0.003, 0.05, lava.x);
		float heat = cover > 0.0 ? lava.y : s2.b * 0.6;
		if (heat > 0.01) {
			float flow_n = fbm3(p * 0.45 + vec3(TIME * 0.06, 0.0, TIME * 0.04));
			float cells = fbm3(p * 1.3 + flow_n * 2.0);
			float crack = 1.0 - smoothstep(0.0, 0.06 + heat * 0.25, abs(cells - 0.5));
			// Even fresh lava carries dark crust plates; only cracks and the hottest channels glow.
			float crust = smoothstep(0.97, 0.55, heat + (flow_n - 0.5) * 0.5);
			// Plates of skin ride even on fresh lava; the glow shows in the seams between them.
			float plates = smoothstep(0.42, 0.62, fbm3(p * 0.8 - flow_n * 1.5));
			crust = max(crust, plates * 0.7);
			vec3 hot = mix(vec3(0.85, 0.1, 0.02), vec3(1.0, 0.45, 0.1), smoothstep(0.5, 1.0, heat));
			float glow = mix(1.0, crack, crust) * smoothstep(0.08, 0.5, heat);
			albedo = mix(albedo, vec3(0.035, 0.03, 0.03), max(cover, smoothstep(0.0, 0.3, heat)) * 0.9);
			rough = mix(rough, mix(0.35, 0.8, crust), cover);
			lava_glow = hot * glow * (0.6 + 1.6 * heat * heat);
		}
	}
	apply_cover(d, albedo, rough, nrm);  // M7 cover (dynamics): marsh, roots
	if (debug_view == 1) albedo = surf.rgb;
	if (debug_view == 2) albedo = vec3(w[0] + w[7] + w[16], w[1] + w[9] + w[12], w[4] + w[10] + w[11]);
	if (debug_view == 3) albedo = textureLod(albedo_array, vec3(UV, 0.0), 6.0).rgb; // raw ash sample
	if (debug_view == 4) albedo = dbg * 0.6 + albedo * 0.2;
	ALBEDO = albedo;
	ROUGHNESS = rough;
	SPECULAR = 0.4;
	NORMAL = normalize((VIEW_MATRIX * vec4(nrm, 0.0)).xyz);
	float cavity = mix(0.75, 1.0, smoothstep(0.0, 0.6, dot(nrm, up))) * cav_extra;
	// Gullies and hollows collect shade; crests catch the sky.
	cavity *= clamp(1.0 - lap3 * 0.12, 0.8, 1.05);
	AO = cavity;
	EMISSION = albedo * sky_ambient(p, nrm) * cavity + wet_sheen * (0.25 + 0.75 * daylight(p)) * v_cloud;

	// Ash crystals: cold glints by day, a faint pale glow at night.
	float glint_cell = hash3(floor(p * 3.0));
	float glints = step(0.985, glint_cell) * crystal;
	float facing = pow(max(dot(reflect(-sun_direction, nrm), V), 0.0), 24.0);
	EMISSION += vec3(0.9, 0.95, 1.0) * glints * facing * daylight(p) * 6.0;
	EMISSION += vec3(0.45, 0.62, 0.75) * crystal * (0.04 + glints * 0.6) * (1.0 - daylight(p));
	EMISSION += lava_glow;
	EMISSION += blight_glow * (1.0 - daylight(p)) * (0.7 + 0.3 * sin(TIME * 0.8 + fbm3(p * 0.1) * 6.0));

	// Caustics: sunlight focused by the waves dances on the shallow seabed.
	if (h < 0.0 && h > -9.0) {
		float depth_k = smoothstep(0.0, -0.6, h) * (1.0 - smoothstep(-2.0, -9.0, h));
		vec3 cq = p * 0.42;
		float c1 = caustic(cq + vec3(TIME * 0.11, 0.0, TIME * 0.07));
		float c2 = caustic(cq * 1.37 + vec3(-TIME * 0.08, 3.1, TIME * 0.05));
		float c = pow(min(c1, c2), 3.0) * 6.0;
		float lit = max(dot(up, sun_direction), 0.0) * v_cloud;
		EMISSION += vec3(0.55, 0.9, 1.0) * c * depth_k * lit * 0.6;
	}
}

void light() {
	float shade = ATTENUATION;
	if (LIGHT_IS_DIRECTIONAL) {
		shade *= v_cloud * planet_shadow(v_world, (INV_VIEW_MATRIX * vec4(LIGHT, 0.0)).xyz);
	}
	planet_light(NORMAL, LIGHT, VIEW, LIGHT_COLOR, shade, ROUGHNESS, DIFFUSE_LIGHT, SPECULAR_LIGHT);
}
