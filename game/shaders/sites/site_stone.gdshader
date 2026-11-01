// The fallen god's stone (sacred site: head, standing stones, dais). Weathered limestone (object-space
// triplanar) over a baked sculpt (UV normal map), plus a per-mesh mask texture:
//   R = crack glow, G = ambient occlusion, B = cavity, A = carved glyphs.
// State, driven by SacredSite: `ash` dusting that crumbles away, `moss` creeping into the hollows, and
// the glyph / crack light kindling behind a travelling ignition front (`ignite`, 0..1 along
// `ignite_mode`: 0 up the stone, 1 outward from `ignite_origin`, 2 inward toward it).
shader_type spatial;
render_mode cull_back, specular_schlick_ggx;

#include "res://shaders/include/planet_light.gdshaderinc"

uniform sampler2D stone_tex : source_color, filter_linear_mipmap_anisotropic, repeat_enable;
uniform sampler2D stone_normal : hint_normal, filter_linear_mipmap_anisotropic, repeat_enable;
uniform sampler2D baked_normal : hint_normal, filter_linear_mipmap_anisotropic, repeat_disable;
uniform sampler2D mask_tex : filter_linear_mipmap_anisotropic, repeat_disable;
uniform sampler2D ash_tex : source_color, filter_linear_mipmap_anisotropic, repeat_enable;
uniform sampler2D ash_normal : hint_normal, filter_linear_mipmap_anisotropic, repeat_enable;
uniform sampler2D moss_tex : source_color, filter_linear_mipmap_anisotropic, repeat_enable;

uniform vec4 tint : source_color = vec4(1.0);
uniform float tex_scale = 0.42;          // limestone repeats per metre
uniform float detail_normal : hint_range(0.0, 2.0) = 0.55;
uniform float baked_strength : hint_range(0.0, 2.0) = 1.0;
uniform float roughness : hint_range(0.0, 1.0) = 0.82;
uniform float cavity_dark : hint_range(0.0, 1.0) = 0.45;
uniform float seed = 0.0;

// --- state ---
uniform float ash : hint_range(0.0, 1.0) = 1.0;
uniform vec4 ash_color : source_color = vec4(0.78, 0.77, 0.76, 1.0);
uniform float moss : hint_range(0.0, 1.0) = 0.0;
uniform float moss_scale = 0.9;
uniform vec4 moss_tint : source_color = vec4(0.82, 0.95, 0.62, 1.0);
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
uniform vec4 hot_color : source_color = vec4(1.0, 0.96, 0.86, 1.0);
uniform float glow_energy = 7.0;
uniform float halo = 0.9;                // light spilling onto the stone around the glyphs
uniform float pulse = 0.0;               // awake: a slow wave of light along the glyphs

varying vec3 v_obj;
varying vec3 v_obj_n;
varying vec3 v_world;

vec3 tri_sample(sampler2D t, vec3 p, vec3 w) {
	return texture(t, p.zy).rgb * w.x + texture(t, p.xz).rgb * w.y + texture(t, p.xy).rgb * w.z;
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

	// baked sculpt (tangent space) as the base normal, in object space
	vec3 nb = unpack_normal(texture(baked_normal, UV), baked_strength);
	vec3 nb_view = normalize(TANGENT * nb.x + BINORMAL * nb.y + NORMAL * nb.z);
	vec3 n0 = normalize(transpose(mn) * (INV_VIEW_MATRIX * vec4(nb_view, 0.0)).xyz);

	vec3 p = v_obj * tex_scale + seed * 13.0;
	vec3 col = tri_sample(stone_tex, p, w) * tint.rgb;
	vec3 big = tri_sample(stone_tex, p * 0.11 + 2.3, w);
	col *= 0.78 + 0.44 * dot(big, vec3(0.333));
	col *= 1.0 - cavity_dark * smoothstep(0.05, 0.6, cav);
	vec3 n_obj = tri_normal(stone_normal, p, n0, w, detail_normal);

	vec3 world_pos = v_world;
	vec3 up = normalize(world_pos);
	vec3 wn_geo = normalize(mn * n0);
	float facing = dot(wn_geo, up);
	float ground = upright * (1.0 - smoothstep(-0.2, 1.4, v_obj.y));

	// moss: hollows, upward faces and the foot of the stones, spreading in patches
	vec3 mp = v_obj * moss_scale;
	vec3 moss_c = tri_sample(moss_tex, mp, w) * moss_tint.rgb;
	float mn_noise = dot(tri_sample(moss_tex, mp * 0.17 + 0.4, w), vec3(0.333));
	float moss_site = cav * 0.9 + max(facing, 0.0) * 0.45 + ground * 0.7 + mn_noise * 0.6 - (1.0 - ao) * 0.2;
	float moss_m = smoothstep(1.55 - moss * 1.1, 1.7 - moss * 1.1, moss_site) * step(0.001, moss);

	// ash: lies on top and in the hollows; it crumbles away in patches as the stone wakes
	vec3 ap = v_obj * 0.3;
	vec3 ash_t = tri_sample(ash_tex, ap, w) * ash_color.rgb;
	float an = dot(tri_sample(ash_tex, ap * 0.37 + 1.7, w), vec3(0.333));
	float lies = smoothstep(-0.25, 0.55, facing + cav * 0.8 + (an - 0.5) * 0.7) * 0.85 + 0.25;
	float crumble = smoothstep(an * 0.7 + 0.15, an * 0.7 + 0.3, ash * 1.1);
	float ash_m = clamp(lies * crumble, 0.0, 1.0);
	col = mix(col, moss_c, moss_m * (1.0 - ash_m));
	col = mix(col, ash_t, ash_m);
	vec3 n_ash = tri_normal(ash_normal, ap * 3.0, n0, w, 0.5);
	n_obj = normalize(mix(n_obj, mix(n0, n_obj, 0.3), moss_m));
	n_obj = normalize(mix(n_obj, n_ash, ash_m * 0.8));

	vec3 wn = normalize(mn * n_obj);
	NORMAL = normalize((VIEW_MATRIX * vec4(wn, 0.0)).xyz);
	ALBEDO = col;
	ROUGHNESS = mix(roughness, 0.95, max(moss_m, ash_m));
	float ao_c = ao * mix(1.0, 0.6, ground);
	AO = ao_c;
	AO_LIGHT_AFFECT = 0.4;
	EMISSION = ALBEDO * sky_ambient(world_pos, wn) * ao_c;

	// glyph and crack light, behind the ignition front
	float fd = front_dist(v_obj);
	float front = ignite * (ignite_extent + ignite_band) - ignite_band * 0.5;
	float lit = 1.0 - smoothstep(front - 0.25, front + 0.1, fd);
	float hot = smoothstep(front - ignite_band, front, fd) * lit;
	float wave = 1.0 + pulse * (0.35 * sin(TIME * 1.3 - fd * 0.9 + seed * 6.0) + 0.15 * sin(TIME * 0.37 + seed * 3.0));
	float glyph = smoothstep(0.15, 0.6, mk.a) * glyph_glow;
	float crack = smoothstep(0.1, 0.55, mk.r) * crack_glow;
	float g = (glyph + crack) * lit * wave * (1.0 - ash_m * 0.85);
	vec3 gcol = mix(glow_color.rgb, hot_color.rgb, clamp(hot * 1.4 + g * 0.08, 0.0, 1.0));
	EMISSION += gcol * g * glow_energy * (1.0 + hot * 1.6);
	// the soft spill of that light on the surrounding stone (wide mip of the masks)
	vec4 wide = textureLod(mask_tex, UV, 4.5);
	float spill = (smoothstep(0.0, 0.25, wide.a) * glyph_glow + smoothstep(0.0, 0.25, wide.r) * crack_glow) * lit * wave;
	EMISSION += ALBEDO * glow_color.rgb * spill * halo * glow_energy * 0.22;
}
