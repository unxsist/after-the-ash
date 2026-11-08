// Rocks, cliffs and ash mounds: object-space triplanar stone with detail normals, moss on the
// upward faces, ash settling on top, baked AO and edge wear.
//
// Vertex colours: B = ambient occlusion, A = convexity (edge wear).
// INSTANCE_CUSTOM.x = growth seconds + variation seed (fraction), .y = ash dusting, .z = birth time,
// .w = withering start (see "Growth and withering"; zeros are fine). Ash mounds grow with their
// crystals (crystal.gdshader has the same growth).
shader_type spatial;
render_mode cull_back, specular_schlick_ggx;

#include "res://shaders/include/planet_light.gdshaderinc"

uniform sampler2D rock_tex : source_color, filter_linear_mipmap_anisotropic, repeat_enable;
uniform sampler2D rock_normal : hint_normal, filter_linear_mipmap_anisotropic, repeat_enable;
uniform sampler2D moss_tex : source_color, filter_linear_mipmap_anisotropic, repeat_enable;
uniform sampler2D ash_tex : source_color, filter_linear_mipmap_anisotropic, repeat_enable;
uniform sampler2D ash_normal : hint_normal, filter_linear_mipmap_anisotropic, repeat_enable;
// Per-rock normal map baked from the high-poly sculpt (UV mapped).
uniform sampler2D baked_normal : hint_normal, filter_linear_mipmap_anisotropic, repeat_disable;
uniform float baked_strength : hint_range(0.0, 2.0) = 1.0;
uniform vec4 tint : source_color = vec4(1.0);
uniform float tex_scale = 0.55;          // texture repeats per meter
uniform float detail_normal : hint_range(0.0, 2.0) = 0.9;
uniform float roughness : hint_range(0.0, 1.0) = 0.86;
uniform float hue_variation : hint_range(0.0, 0.5) = 0.12;
uniform float edge_wear : hint_range(0.0, 1.0) = 0.25;
uniform float moss_amount : hint_range(0.0, 1.0) = 0.45;
uniform float moss_scale = 1.6;
uniform vec4 moss_tint : source_color = vec4(0.9, 0.95, 0.8, 1.0);
uniform vec4 ash_color : source_color = vec4(1.0);  // multiplies the ash texture
uniform float ash_base : hint_range(0.0, 1.0) = 0.0;
uniform float ash_cover : hint_range(0.0, 1.0) = 0.0;  // ash everywhere (mounds)
uniform float ash_scale = 0.25;
// premium stone (art/blender/rocks_premium.py): a per-rock mask baked from the high poly: R = AO, G = curvature (0.5 flat, above convex, below concave), B = ochre stain,
// A = per-block tone on steep faces, moss sites on what faces up. With has_mask off (the other rocks, the ash mounds) everything below is skipped and the vertex colours work as before.
uniform sampler2D baked_mask : hint_default_white, filter_linear_mipmap_anisotropic, repeat_disable;
uniform float has_mask = 0.0;
uniform float cavity_dark : hint_range(0.0, 1.0) = 0.35;  // dirt in the joints and steps
uniform float streak_dark : hint_range(0.0, 1.0) = 0.3;   // the ochre stain's strength: iron from the joints, where the rain ran (mask B)
uniform vec4 streak_tint : source_color = vec4(0.62, 0.6, 0.6, 1.0);
uniform float tone_amount : hint_range(0.0, 1.0) = 0.3;   // each block or bed a little different
uniform float foot_dark : hint_range(0.0, 1.0) = 0.45;    // the foot goes dark and earthy where it meets the ground
uniform vec2 foot_y = vec2(0.0, 0.8);   // stone wave 2: object heights where the foot band fades out (the outcrop is sunk about 1 m, so its ground line is higher up)
uniform vec4 foot_tint : source_color = vec4(0.62, 0.55, 0.46, 1.0);
uniform sampler2D lichen_tex : source_color, hint_default_transparent, filter_linear_mipmap_anisotropic, repeat_enable;
uniform float lichen_amount : hint_range(0.0, 1.0) = 0.0;
uniform float lichen_scale = 0.33;
uniform float lichen_sat = 1.0;                           // quiet colonies: never lime against the ash
uniform float lichen_value = 1.0;
uniform float top_bleach : hint_range(0.0, 1.0) = 0.3;    // sun-bleached top planes: the value group that reads from far away
uniform float moss_patch = 0.5;                           // higher: fewer, smaller patches
uniform float sat_ash : hint_range(0.0, 1.0) = 1.0;       // saturation of the bare stone on dead land: it keys to the ash and its light, not the concept's warm sand
uniform float sat_life : hint_range(0.0, 1.0) = 1.0;      // and on living land, where it may read warmer
uniform vec4 life_tint : source_color = vec4(1.0);        // the pale stone that keys to the ash blows out to white on green: a little darker and warmer there
uniform float ash_top_lo = 0.3;                           // how up-facing a surface must be to start holding ash, and to hold it fully (a dip slope is steep enough to shed it)
uniform float ash_top_hi = 0.72;
uniform float moss_face_lo = 0.52;                        // how up-facing a surface must be for moss patches (a dip slope's per-block mask would give rectangles)
uniform float moss_soft = 0.055;                          // how wide the edge of a moss patch is, and how much the moss's own texture breaks it (a clean edge reads as icing)
uniform float moss_break = 0.3;
uniform float moss_joint = 0.0;                           // moss in the joints and hollows, in broken runs
uniform float wet_band = 0.0;                             // stone rollout: on the coast: metres above the sea the stone stays dark and wet, with a pale salt line over it (0: skipped)
uniform float salt_amount = 0.5;
uniform float grain_amount = 0.0;                         // stone rollout: the swatch again at a finer scale: the crystal grain up close (0: skipped)
uniform float grain_scale = 3.3;
uniform float tex_contrast = 1.0;                         // the swatch's big strokes can be calmed (the outcrop's plates): towards tex_mean, its mean in linear light
uniform float tex_mean = 0.17;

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

varying vec3 v_obj_pos;
varying vec3 v_obj_nrm;
varying vec3 v_up;
varying float v_cloud;
varying float v_seed;
varying float v_ash;

vec3 tri_sample(sampler2D t, vec3 p, vec3 w) {
	return texture(t, p.zy).rgb * w.x + texture(t, p.xz).rgb * w.y + texture(t, p.xy).rgb * w.z;
}

vec4 tri_sample4(sampler2D t, vec3 p, vec3 w) {
	return texture(t, p.zy) * w.x + texture(t, p.xz) * w.y + texture(t, p.xy) * w.z;
}

// Normal maps are imported as two-channel (RG), so rebuild Z.
vec3 unpack_normal(vec4 c, float strength) {
	vec2 xy = c.xy * 2.0 - 1.0;
	return vec3(xy * strength, sqrt(max(0.0, 1.0 - dot(xy, xy))));
}

// Whiteout-blended triplanar normal in object space.
vec3 tri_normal(sampler2D t, vec3 p, vec3 n, vec3 w, float strength) {
	vec3 tx = unpack_normal(texture(t, p.zy), strength);
	vec3 ty = unpack_normal(texture(t, p.xz), strength);
	vec3 tz = unpack_normal(texture(t, p.xy), strength);
	tx = vec3(tx.xy + n.zy, abs(tx.z) * n.x);
	ty = vec3(ty.xy + n.xz, abs(ty.z) * n.y);
	tz = vec3(tz.xy + n.xy, abs(tz.z) * n.z);
	return normalize(tx.zyx * w.x + ty.xzy * w.y + tz.xyz * w.z);
}

// The instance's orientation. MODEL_MATRIX in fragment() lacks the MultiMesh instance transform,
// so it is taken here, in vertex(), where it is complete.
varying vec3 v_basis_x;
varying vec3 v_basis_y;
varying vec3 v_basis_z;

void vertex() {
	v_basis_x = normalize(MODEL_MATRIX[0].xyz);
	v_basis_y = normalize(MODEL_MATRIX[1].xyz);
	v_basis_z = normalize(MODEL_MATRIX[2].xyz);
	v_obj_pos = VERTEX;
	v_obj_nrm = NORMAL;
	v_seed = fract(INSTANCE_CUSTOM.x);
	v_ash = clamp(INSTANCE_CUSTOM.y + ash_base, 0.0, 1.0);
	VERTEX = growth_vertex(VERTEX, growth_state(INSTANCE_CUSTOM), v_seed);
	vec3 world_v = (MODEL_MATRIX * vec4(VERTEX, 1.0)).xyz;
	v_up = normalize(world_v);
	v_cloud = cloud_shadow(world_v);
}

void fragment() {
	mat3 m = mat3(normalize(v_basis_x), normalize(v_basis_y), normalize(v_basis_z));
	vec3 ng = normalize(v_obj_nrm);
	vec3 w = pow(abs(ng), vec3(4.0));
	w /= w.x + w.y + w.z;
	// Baked sculpt detail (tangent space) as the base normal, in object space.
	vec3 nb = unpack_normal(texture(baked_normal, UV), baked_strength);
	vec3 nb_view = normalize(TANGENT * nb.x + BINORMAL * nb.y + NORMAL * nb.z);
	vec3 n0 = normalize(transpose(m) * (INV_VIEW_MATRIX * vec4(nb_view, 0.0)).xyz);
	vec3 p = v_obj_pos * tex_scale + v_seed * 17.0;
	vec3 col = mix(vec3(tex_mean), tri_sample(rock_tex, p, w), tex_contrast) * tint.rgb;
	// Large-scale tonal variation so big faces aren't one flat colour.
	vec3 big = tri_sample(rock_tex, p * 0.13 + 3.1, w);
	col *= 0.75 + 0.5 * dot(big, vec3(0.333));
	col *= 1.0 + (v_seed - 0.5) * hue_variation * vec3(1.0, 0.8, 0.6);
	if (grain_amount > 0.0) {
		// (one projection, the dominant one: grain has no direction a seam would show, and these rocks are many)
		vec3 pg = p * grain_scale + 1.7;
		vec2 guv = w.x > w.y && w.x > w.z ? pg.zy : (w.y > w.z ? pg.xz : pg.xy);
		col *= 1.0 + (dot(texture(rock_tex, guv).rgb, vec3(0.333)) - 0.42) * grain_amount;
	}
	float lum = dot(col, vec3(0.3, 0.59, 0.11));
	col = mix(vec3(lum), col, mix(1.0, mix(sat_life, sat_ash, smoothstep(0.1, 0.6, v_ash)), has_mask));
	col *= mix(vec3(1.0), life_tint.rgb, has_mask * (1.0 - smoothstep(0.1, 0.6, v_ash)));
	vec3 n_obj = tri_normal(rock_normal, p, n0, w, detail_normal);

	vec3 world_pos = (INV_VIEW_MATRIX * vec4(VERTEX, 1.0)).xyz;
	vec3 up = normalize(world_pos);
	vec3 wn_geo = normalize(m * n0);
	float facing = dot(wn_geo, up);

	// premium stone: the baked mask, or the vertex colours standing in for it.
	vec4 mk = has_mask > 0.5 ? texture(baked_mask, UV) : vec4(COLOR.b, 0.5, 0.0, 0.5);
	float foot = has_mask > 0.5 ? 1.0 - smoothstep(foot_y.x, foot_y.y, v_obj_pos.y) : 0.0;
	float cav = has_mask > 0.5 ? 1.0 - smoothstep(0.26, 0.47, mk.g) : 0.0;
	col *= 1.0 + (mk.a - 0.5) * tone_amount * 2.0 * has_mask;
	col *= mix(vec3(1.0), mix(vec3(0.93, 0.97, 1.05), vec3(1.05, 1.0, 0.92), mk.a), has_mask);
	col *= mix(vec3(1.0), streak_tint.rgb, smoothstep(0.34, 0.95, mk.b) * streak_dark * has_mask * (1.0 - 0.55 * smoothstep(0.35, 0.8, facing)));
	col *= 1.0 - cav * cavity_dark;
	col = mix(col, col * vec3(1.3, 1.27, 1.2) + vec3(0.025), smoothstep(0.35, 0.85, facing) * top_bleach * has_mask);
	col = mix(col, col * foot_tint.rgb, foot * foot_dark);
	float wet_m = 0.0;
	if (wet_band > 0.0) {
		float hs = length(world_pos) - planet_radius + (dot(big, vec3(0.333)) - 0.45) * wet_band * 0.9;
		wet_m = 1.0 - smoothstep(wet_band * 0.55, wet_band, hs);
		float salt = smoothstep(wet_band * 0.8, wet_band * 1.05, hs) * (1.0 - smoothstep(wet_band * 1.1, wet_band * 2.2, hs));
		col = mix(col, col * 1.28 + vec3(0.05), salt * salt_amount);
		col *= mix(vec3(1.0), vec3(0.4, 0.45, 0.48), wet_m);
	}
	// lichen: crusts on the open faces, out of the rain's way (site_lichen.png carries its coverage in alpha)
	if (lichen_amount > 0.0) {
		vec4 lc = tri_sample4(lichen_tex, v_obj_pos * lichen_scale + v_seed * 3.0, w);
		float lm = smoothstep(0.35, 0.8, lc.a) * smoothstep(0.42, 0.58, dot(big, vec3(0.333)) + (lichen_amount - 0.5) * 0.3) * (1.0 - clamp(mk.b * 2.0, 0.0, 1.0)) * (1.0 - foot);
		col = mix(col, mix(vec3(dot(lc.rgb, vec3(0.3, 0.59, 0.11))), lc.rgb, lichen_sat) * lichen_value, lm * lichen_amount);
	}

	// Edge wear: lighter, smoother convex edges.
	float edge = has_mask > 0.5 ? smoothstep(0.56, 0.76, mk.g) : smoothstep(0.45, 0.9, COLOR.a);
	col = mix(col, col * 1.35 + 0.04, edge * edge_wear);

	// Moss on the upward faces, broken up by the moss texture itself.
	vec3 mp = v_obj_pos * moss_scale;
	vec3 moss = tri_sample(moss_tex, mp, w) * moss_tint.rgb;
	float mn = dot(tri_sample(moss_tex, mp * 0.21 + 0.5, w), vec3(0.333));
	float moss_m = smoothstep(0.62, 0.86, facing * 0.55 + mn * 0.55 + moss_amount * 0.45 - edge * 0.2)
			* step(0.001, moss_amount);
	if (has_mask > 0.5) {
		// premium stone: moss only where it can sit: faces that look up, away from edges, in the sheltered parts of a ledge; none on the steep faces
		moss_m *= smoothstep(moss_face_lo, moss_face_lo + 0.28, facing) * (1.0 - edge) * smoothstep(0.25, 0.6, mk.r) * (1.0 - foot);
		// and in patches, where the water sits (the rain map's sources are patchy on purpose)
		moss_m *= smoothstep(moss_patch - moss_soft, moss_patch + moss_soft, mk.a + (mn - 0.35) * moss_break);
		moss_m = max(moss_m, moss_joint * smoothstep(0.25, 0.8, cav) * smoothstep(0.3, 0.46, mn) * (1.0 - foot));
	}
	// Ash: settles on top first, then everywhere.
	vec3 ap = v_obj_pos * ash_scale;
	vec3 ash_t = tri_sample(ash_tex, ap, w);
	float an = dot(ash_t, vec3(0.333));
	float ash = clamp(v_ash * smoothstep(-0.35, 0.45, facing + (an - 0.5) * 0.8 + v_ash * 0.5) + ash_cover, 0.0, 1.0);
	if (has_mask > 0.5) {
		// premium stone: ash settles on what faces up and in the hollows and drifts up the foot, so the stone belongs to the ground; steep calm faces stay stone even on dead land.
		// The drifts follow the mask's patches: a whole top under one even coat read as grey icing on a cake.
		float drift = mix(0.55, 1.0, smoothstep(0.3, 0.6, mk.a + (an - 0.5) * 0.9));
		ash = clamp(min(v_ash * 1.6, 1.0) * max(smoothstep(ash_top_lo, ash_top_hi, facing + (an - 0.5) * 0.7) * drift, max(cav * 0.8, smoothstep(0.2, 0.95, foot + (an - 0.5) * 0.6))) + ash_cover, 0.0, 1.0);
	}
	moss_m *= 1.0 - ash;
	col = mix(col, moss, moss_m);
	col = mix(col, ash_t * ash_color.rgb, ash);
	vec3 n_ash = tri_normal(ash_normal, ap, n0, w, 0.6);
	n_obj = normalize(mix(n_obj, mix(n0, n_obj, 0.4), moss_m));
	n_obj = normalize(mix(n_obj, n_ash, ash));

	vec3 wn = normalize(m * n_obj);
	NORMAL = normalize((VIEW_MATRIX * vec4(wn, 0.0)).xyz);
	ALBEDO = col;
	ROUGHNESS = mix(mix(roughness - edge * 0.15, 0.42, wet_m), 0.95, max(moss_m, ash));
	float ao = mk.r * (0.75 + 0.25 * smoothstep(0.1, 0.5, lum));
	AO = ao;
	AO_LIGHT_AFFECT = 0.35;
	EMISSION += ALBEDO * sky_ambient(world_pos, wn) * max(ao, 0.3);  // (M8 world: the floor: baked AO near 0 made pitch-black patches with hard edges)
}

// M8 world: the planet's own shadow and the clouds' (see bark.gdshader).
void light() {
	float shade = ATTENUATION;
	if (LIGHT_IS_DIRECTIONAL) {
		shade *= v_cloud * smoothstep(-0.05, 0.05, dot(v_up, (INV_VIEW_MATRIX * vec4(LIGHT, 0.0)).xyz));
	}
	planet_light(NORMAL, LIGHT, VIEW, LIGHT_COLOR, shade, ROUGHNESS, DIFFUSE_LIGHT, SPECULAR_LIGHT);
}
