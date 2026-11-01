// Planet terrain. Chunks are flat grids placed on a cube face and displaced from the height cubemap
// (see Terrain.gd). Ground materials blend from the surface cubemap: ash, life, moisture, crystals.
shader_type spatial;
render_mode cull_back, depth_draw_opaque;

#include "res://shaders/include/planet_light.gdshaderinc"

global uniform float season;

uniform samplerCube height_map : filter_linear, repeat_disable;
uniform samplerCube surface_map : filter_linear, repeat_disable;
// Live simulation (Milestone 2): lava (depth, temperature) and surface2 (basalt, wet, heat, lava).
uniform bool live = false;
uniform samplerCube lava_map : filter_linear, repeat_disable;
uniform samplerCube surface2_map : filter_linear, repeat_disable;
uniform float texel_angle = 0.003068;
// 0 = normal, 1 = surface data (ash, life, moisture), 2 = layer weights (ash, rock, sand)
uniform int debug_view = 0;

// Ground material layers (see game/assets/textures/terrain/materials.json for the order):
// 0 ash, 1 rock, 2 grass, 3 soil, 4 sand, 5 riverbed, 6 moss, 7 ash_crust, 8 basalt
uniform bool use_textures = false;
uniform sampler2DArray albedo_array : source_color, filter_linear_mipmap_anisotropic, repeat_enable;
uniform sampler2DArray normal_array : hint_normal, filter_linear_mipmap_anisotropic, repeat_enable;
// Meters of ground per texture tile, normal-map strength and albedo scale, per layer
// (tile sizes from materials.json; ash is pale in the source and toned down to read against clouds).
const float tile_m[9] = {5.0, 9.0, 4.0, 4.0, 5.0, 3.0, 3.0, 5.0, 5.0};
const float normal_strength[9] = {0.9, 1.1, 0.7, 0.8, 0.7, 1.0, 0.8, 1.0, 1.0};
const float albedo_scale[9] = {0.4, 0.95, 1.05, 1.0, 0.8, 1.0, 1.0, 0.75, 1.0};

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

vec3 ground_normal(vec3 d, float texels) {
	vec3 t = normalize(cross(d, abs(d.y) < 0.99 ? vec3(0.0, 1.0, 0.0) : vec3(1.0, 0.0, 0.0)));
	vec3 b = cross(d, t);
	float e = texel_angle * texels;
	vec3 dl = normalize(d - t * e);
	vec3 dr = normalize(d + t * e);
	vec3 dd = normalize(d - b * e);
	vec3 du = normalize(d + b * e);
	vec3 pl = dl * (planet_radius + ground_h(dl));
	vec3 pr = dr * (planet_radius + ground_h(dr));
	vec3 pd = dd * (planet_radius + ground_h(dd));
	vec3 pu = du * (planet_radius + ground_h(du));
	vec3 n = normalize(cross(pr - pl, pu - pd));
	return dot(n, d) < 0.0 ? -n : n;
}

// Value noise for fallback color variation and to break up blend boundaries.
// Hash without sine (Dave Hoskins). Reduces with fract first, so large world coordinates stay precise.
float hash3(vec3 p3) {
	p3 = fract(p3 * 0.1031);
	p3 += dot(p3, p3.zyx + 31.32);
	return fract((p3.x + p3.y) * p3.z);
}
float vnoise(vec3 x) {
	vec3 i = floor(x);
	vec3 f = fract(x);
	f = f * f * (3.0 - 2.0 * f);
	return mix(mix(mix(hash3(i), hash3(i + vec3(1, 0, 0)), f.x), mix(hash3(i + vec3(0, 1, 0)), hash3(i + vec3(1, 1, 0)), f.x), f.y),
		mix(mix(hash3(i + vec3(0, 0, 1)), hash3(i + vec3(1, 0, 1)), f.x), mix(hash3(i + vec3(0, 1, 1)), hash3(i + vec3(1, 1, 1)), f.x), f.y), f.z);
}
float fbm3(vec3 p) {
	return vnoise(p) * 0.5 + vnoise(p * 2.03) * 0.25 + vnoise(p * 4.07) * 0.125 + vnoise(p * 8.1) * 0.0625;
}

// Caustic web: bright where the cell borders of two drifting Voronoi patterns meet.
float caustic(vec3 x) {
	vec3 i = floor(x);
	vec3 f = fract(x);
	float d1 = 8.0;
	float d2 = 8.0;
	for (int z = -1; z <= 1; z++)
	for (int y = -1; y <= 1; y++)
	for (int xx = -1; xx <= 1; xx++) {
		vec3 o = vec3(float(xx), float(y), float(z));
		vec3 r = o + vec3(hash3(i + o), hash3(i + o + 17.0), hash3(i + o + 31.0)) - f;
		float d = dot(r, r);
		if (d < d1) { d2 = d1; d1 = d; } else if (d < d2) { d2 = d; }
	}
	return 1.0 - smoothstep(0.0, 0.25, sqrt(d2) - sqrt(d1));
}

// Triplanar sample of one layer: albedo (rgb) + height (a), and a world-space normal. Uses explicit
// gradients (dpdx/dpdy of the world position) because it runs inside branches, where implicit
// derivatives are undefined and mip selection breaks.
void layer_sample(int layer, vec3 p, vec3 dpdx, vec3 dpdy, vec3 n, vec3 w, out vec4 alb, out vec3 nrm, out float rough) {
	float scale = 1.0 / tile_m[layer];
	vec4 a = vec4(0.0);
	vec3 nx = vec3(0.0);
	float r = 0.0;
	float L = float(layer);
	if (w.x > 0.01) {
		vec2 uv = p.zy * scale;
		vec2 gx = dpdx.zy * scale;
		vec2 gy = dpdy.zy * scale;
		a += textureGrad(albedo_array, vec3(uv, L), gx, gy) * w.x;
		vec4 t = textureGrad(normal_array, vec3(uv, L), gx, gy);
		vec2 tn = (t.xy * 2.0 - 1.0) * normal_strength[layer];
		nx += vec3(0.0, tn.y, tn.x) * w.x;
		r += t.a * w.x;
	}
	if (w.y > 0.01) {
		vec2 uv = p.xz * scale;
		vec2 gx = dpdx.xz * scale;
		vec2 gy = dpdy.xz * scale;
		a += textureGrad(albedo_array, vec3(uv, L), gx, gy) * w.y;
		vec4 t = textureGrad(normal_array, vec3(uv, L), gx, gy);
		vec2 tn = (t.xy * 2.0 - 1.0) * normal_strength[layer];
		nx += vec3(tn.x, 0.0, tn.y) * w.y;
		r += t.a * w.y;
	}
	if (w.z > 0.01) {
		vec2 uv = p.xy * scale;
		vec2 gx = dpdx.xy * scale;
		vec2 gy = dpdy.xy * scale;
		a += textureGrad(albedo_array, vec3(uv, L), gx, gy) * w.z;
		vec4 t = textureGrad(normal_array, vec3(uv, L), gx, gy);
		vec2 tn = (t.xy * 2.0 - 1.0) * normal_strength[layer];
		nx += vec3(tn.x, tn.y, 0.0) * w.z;
		r += t.a * w.z;
	}
	alb = vec4(a.rgb * albedo_scale[layer], a.a);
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
	else c = mix(vec3(0.07, 0.07, 0.08), vec3(0.16, 0.15, 0.15), v);
	return vec4(c, v);
}

const float FALLBACK_ROUGH[9] = {0.95, 0.85, 0.8, 0.9, 0.85, 0.45, 0.85, 0.9, 0.75};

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

	vec3 lava_glow = vec3(0.0);
	vec3 blight_glow = vec3(0.0);
	vec3 n = ground_normal(d, 1.0);
	// Materials follow the broader shape of the land, not every 1 m erosion rill.
	float slope = 1.0 - dot(ground_normal(d, 3.0), up);
	// Blurrier mips with distance: fine strata and ripples alias into moire far away.
	float mip_bias = 1.0 + 2.0 * smoothstep(35.0, 180.0, length(CAMERA_POSITION_WORLD - p));
	vec3 dpdx = dFdx(p) * mip_bias;
	vec3 dpdy = dFdy(p) * mip_bias;

	// Break up every boundary with noise so blends never look like smooth gradients.
	float bn = fbm3(p * 0.12);
	float bn2 = fbm3(p * 0.9 + 7.0);

	float w[9];
	float rock = smoothstep(0.26, 0.42, slope + (bn - 0.5) * 0.12);
	float beach = (1.0 - smoothstep(0.4, 1.8 + bn * 1.5, h)) * (1.0 - rock);
	float under = 1.0 - smoothstep(-1.5, 0.2, h);
	float flat_ground = (1.0 - rock) * (1.0 - beach);
	float lush = smoothstep(0.25, 0.75, life + (bn2 - 0.5) * 0.35);
	float edge = smoothstep(0.05, 0.3, life) * (1.0 - lush);
	float ash_w = clamp(ash * 1.25 - 0.1 + (bn - 0.5) * 0.4, 0.0, 1.0);

	w[0] = flat_ground * ash_w * (1.0 - smoothstep(0.55, 0.8, bn2) * 0.6);
	w[7] = flat_ground * ash_w * smoothstep(0.55, 0.8, bn2) * 0.6;
	w[1] = rock * (1.0 - ash_w * 0.35);
	w[8] = 0.0;
	w[2] = flat_ground * lush * (1.0 - smoothstep(0.6, 0.95, moist) * 0.4) * (1.0 - ash_w);
	w[6] = flat_ground * lush * smoothstep(0.6, 0.95, moist) * 0.4 * (1.0 - ash_w);
	w[3] = flat_ground * edge * (1.0 - ash_w * 0.5) + flat_ground * (1.0 - ash_w) * (1.0 - lush) * (1.0 - edge) * 0.6;
	w[4] = beach * (1.0 - under) * (1.0 - lush * 0.7) + under * (1.0 - smoothstep(-6.0, -1.0, h)) * 0.6;
	// Riverbeds: the wettest low ground (old watercourses carved by the erosion pass).
	float bed = smoothstep(0.78, 0.97, moist) * flat_ground * (1.0 - under);
	w[5] = beach * lush * 0.7 + under * smoothstep(-6.0, -1.0, h) + bed * 1.2;

	// Normalize and sharpen with per-layer height (classic height blending).
	vec3 tw = pow(abs(n), vec3(6.0));
	tw /= (tw.x + tw.y + tw.z);
	vec3 tw_sharp = pow(abs(n), vec3(32.0));
	tw_sharp /= (tw_sharp.x + tw_sharp.y + tw_sharp.z);
	float total = 0.0;
	for (int i = 0; i < 9; i++) total += w[i];
	vec3 albedo = vec3(0.0);
	vec3 nrm = vec3(0.0);
	float rough = 0.0;
	float best = 0.0;
	vec4 sa[9];
	vec3 sn[9];
	float sr[9];
	for (int i = 0; i < 9; i++) {
		w[i] /= max(total, 1e-4);
		if (w[i] > 0.01) {
			if (use_textures) {
				layer_sample(i, p, dpdx, dpdy, n, (i == 1 || i == 8) ? tw_sharp : tw, sa[i], sn[i], sr[i]);
			} else {
				sa[i] = fallback_albedo(i, p);
				sn[i] = n;
				sr[i] = FALLBACK_ROUGH[i];
			}
			best = max(best, w[i] + sa[i].a);
		}
	}
	float wsum = 0.0;
	for (int i = 0; i < 9; i++) {
		if (w[i] > 0.01) {
			float hw = max(w[i] + sa[i].a - best + 0.25, 0.0) * w[i];
			albedo += sa[i].rgb * hw;
			nrm += sn[i] * hw;
			rough += sr[i] * hw;
			wsum += hw;
		}
	}
	albedo /= max(wsum, 1e-4);
	// Large-scale brightness and hue drift so tiles never repeat visibly.
	albedo *= mix(0.86, 1.12, fbm3(p * 0.045)) * mix(vec3(1.0), vec3(1.04, 1.0, 0.95), fbm3(p * 0.02 + 3.0));
	nrm = normalize(nrm / max(wsum, 1e-4));
	rough /= max(wsum, 1e-4);

	// The ash plains: wind-combed streaks downwind of every rise, fine pale drifts on the sheltered
	// side of slopes, and faint tonal layers by height (old ash falls), so the dead land has texture
	// and history from any distance.
	float ash_area = ash_w * (1.0 - rock) * flat_ground;
	if (ash_area > 0.01) {
		vec3 wdir = wind - up * dot(wind, up);
		float wl = length(wdir);
		vec3 wd = wl > 0.001 ? wdir / wl : normalize(cross(up, vec3(0.0, 1.0, 0.0)));
		vec3 wc = cross(up, wd);
		// Streaks: noise stretched far along the wind.
		vec3 sp = wd * (dot(p, wd) * 0.012) + wc * (dot(p, wc) * 0.09);
		float streak = fbm3(sp + vec3(3.1)) * 0.65 + fbm3(sp * 2.7 + 9.0) * 0.35;
		float lee = clamp(dot(n, wd) * 3.0, -1.0, 1.0);       // facing away from the wind: drifts
		float bands = sin(h * 0.9 + fbm3(p * 0.03) * 4.0) * 0.5 + 0.5;
		vec3 tone = mix(vec3(0.92, 0.9, 0.88), vec3(1.07, 1.04, 1.0), streak);
		tone *= mix(0.95, 1.05, bands);
		tone *= 1.0 + max(lee, 0.0) * 0.12 - max(-lee, 0.0) * 0.05;
		albedo = mix(albedo, albedo * tone, ash_area);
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
	float winter = smoothstep(0.66, 0.8, season) * (1.0 - smoothstep(0.92, 1.0, season));
	if (winter > 0.01) {
		float snowline = mix(70.0, 18.0, winter) + (fbm3(p * 0.05) - 0.5) * 10.0;
		float snow = smoothstep(snowline, snowline + 6.0, h) * smoothstep(0.55, 0.2, slope) * winter;
		snow = max(snow, winter * 0.35 * lush * smoothstep(0.45, 0.7, fbm3(p * 0.4)));  // frost
		vec3 snow_col = mix(vec3(0.82, 0.86, 0.92), vec3(0.95, 0.96, 0.98), fbm3(p * 1.7));
		albedo = mix(albedo, snow_col, snow);
		rough = mix(rough, 0.55, snow);
		nrm = normalize(mix(nrm, up, snow * 0.5));
	}
	float autumn_g = smoothstep(0.45, 0.6, season) * (1.0 - smoothstep(0.85, 0.95, season));
	albedo = mix(albedo, albedo * vec3(1.15, 0.95, 0.6), autumn_g * lush * 0.35);

	// Dead shores are ash-grey sand, not golden beaches.
	albedo = mix(albedo, albedo * vec3(0.55, 0.56, 0.6), w[4] * ash);

	// Ash settles on the upward faces of rock.
	float dust = ash * smoothstep(0.55, 0.9, dot(nrm, up)) * rock * 0.6;
	albedo = mix(albedo, vec3(0.19, 0.19, 0.195), dust);

	// Wet band along the shore and in damp, living soil.
	float wet = (1.0 - smoothstep(0.0, 0.9, h)) * (1.0 - under * 0.0) + moist * life * 0.25;
	wet = clamp(wet, 0.0, 1.0);
	albedo *= 1.0 - 0.35 * wet;
	rough = mix(rough, 0.25, wet * 0.8);

	// Life tints the ground subtly even where the grass layer is thin.
	albedo = mix(albedo, albedo * vec3(0.85, 1.05, 0.8), life * 0.3);

	// Distant forest: beyond the range where the real trees are drawn, living ground grows a canopy of
	// clumped crowns in the shading itself (like a forest seen from a plane), so the oasis still reads
	// as woodland from orbit. Crowns are bumps in the normal with dark gaps between them.
	float view_d = length(CAMERA_POSITION_WORLD - p);
	float canopy_k = smoothstep(380.0, 560.0, view_d) * smoothstep(0.5, 0.82, life) * (1.0 - rock) * (1.0 - beach);
	if (canopy_k > 0.01) {
		vec3 cp = p * 0.16;
		float c1 = fbm3(cp);
		float c2 = fbm3(cp * 2.3 + 11.0);
		float crown = smoothstep(0.38, 0.62, c1 * 0.7 + c2 * 0.3);
		vec3 tn = normalize(cross(up, abs(up.y) < 0.99 ? vec3(0.0, 1.0, 0.0) : vec3(1.0, 0.0, 0.0)));
		vec3 bn = cross(up, tn);
		float e = 0.6;
		float gx = fbm3((p + tn * e) * 0.16) - c1;
		float gy = fbm3((p + bn * e) * 0.16) - c1;
		vec3 cn = normalize(up - (tn * gx + bn * gy) * 6.0);
		vec3 leaf = mix(vec3(0.05, 0.1, 0.03), vec3(0.14, 0.22, 0.07), c2);
		leaf = mix(leaf, vec3(0.2, 0.24, 0.08), smoothstep(0.7, 0.9, c2) * 0.5); // sunlit crown tops
		leaf = mix(leaf * 0.35, leaf, crown);  // shadowed gaps between crowns
		albedo = mix(albedo, leaf, canopy_k);
		nrm = normalize(mix(nrm, cn, canopy_k));
		rough = mix(rough, 0.85, canopy_k);
	}

	v_cloud = cloud_shadow(p);
	if (live) {
		vec4 s2 = texture(surface2_map, d);
		vec2 lava = texture(lava_map, d).rg;
		// Fresh basalt: dark volcanic rock where lava set, weathering back as life returns.
		float basalt = s2.r * (1.0 - lush * 0.8);
		if (basalt > 0.01) {
			vec4 ba;
			vec3 bn;
			float br;
			if (use_textures) {
				layer_sample(8, p, dpdx, dpdy, n, tw_sharp, ba, bn, br);
			} else {
				ba = fallback_albedo(8, p);
				bn = n;
				br = FALLBACK_ROUGH[8];
			}
			albedo = mix(albedo, ba.rgb, basalt);
			nrm = normalize(mix(nrm, bn, basalt));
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
	if (debug_view == 1) albedo = surf.rgb;
	if (debug_view == 2) albedo = vec3(w[0] + w[7], w[1], w[4]);
	if (debug_view == 3) albedo = textureLod(albedo_array, vec3(UV, 0.0), 6.0).rgb; // raw ash sample
	ALBEDO = albedo;
	ROUGHNESS = rough;
	SPECULAR = 0.4;
	NORMAL = normalize((VIEW_MATRIX * vec4(nrm, 0.0)).xyz);
	float cavity = mix(0.75, 1.0, smoothstep(0.0, 0.6, dot(nrm, up)));
	AO = cavity;
	EMISSION = albedo * sky_ambient(p, nrm) * cavity;

	// Ash crystals: cold glints by day, a faint pale glow at night.
	float glint_cell = hash3(floor(p * 3.0));
	float glints = step(0.985, glint_cell) * crystal;
	vec3 V = normalize(CAMERA_POSITION_WORLD - p);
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
