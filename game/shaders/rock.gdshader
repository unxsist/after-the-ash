// Rocks, cliffs and ash mounds: object-space triplanar stone with detail normals, moss on the
// upward faces, ash settling on top, baked AO and edge wear.
//
// Vertex colours: B = ambient occlusion, A = convexity (edge wear).
// INSTANCE_CUSTOM.x = variation seed, INSTANCE_CUSTOM.y = ash dusting (zeros are fine).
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

varying vec3 v_obj_pos;
varying vec3 v_obj_nrm;
varying float v_seed;
varying float v_ash;

vec3 tri_sample(sampler2D t, vec3 p, vec3 w) {
	return texture(t, p.zy).rgb * w.x + texture(t, p.xz).rgb * w.y + texture(t, p.xy).rgb * w.z;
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
	v_seed = INSTANCE_CUSTOM.x;
	v_ash = clamp(INSTANCE_CUSTOM.y + ash_base, 0.0, 1.0);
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
	vec3 col = tri_sample(rock_tex, p, w) * tint.rgb;
	// Large-scale tonal variation so big faces aren't one flat colour.
	vec3 big = tri_sample(rock_tex, p * 0.13 + 3.1, w);
	col *= 0.75 + 0.5 * dot(big, vec3(0.333));
	col *= 1.0 + (v_seed - 0.5) * hue_variation * vec3(1.0, 0.8, 0.6);
	float lum = dot(col, vec3(0.3, 0.59, 0.11));
	vec3 n_obj = tri_normal(rock_normal, p, n0, w, detail_normal);

	vec3 world_pos = (INV_VIEW_MATRIX * vec4(VERTEX, 1.0)).xyz;
	vec3 up = normalize(world_pos);
	vec3 wn_geo = normalize(m * n0);
	float facing = dot(wn_geo, up);

	// Edge wear: lighter, smoother convex edges.
	float edge = smoothstep(0.45, 0.9, COLOR.a);
	col = mix(col, col * 1.35 + 0.04, edge * edge_wear);

	// Moss on the upward faces, broken up by the moss texture itself.
	vec3 mp = v_obj_pos * moss_scale;
	vec3 moss = tri_sample(moss_tex, mp, w) * moss_tint.rgb;
	float mn = dot(tri_sample(moss_tex, mp * 0.21 + 0.5, w), vec3(0.333));
	float moss_m = smoothstep(0.62, 0.86, facing * 0.55 + mn * 0.55 + moss_amount * 0.45 - edge * 0.2)
			* step(0.001, moss_amount);
	// Ash: settles on top first, then everywhere.
	vec3 ap = v_obj_pos * ash_scale;
	vec3 ash_t = tri_sample(ash_tex, ap, w);
	float an = dot(ash_t, vec3(0.333));
	float ash = clamp(v_ash * smoothstep(-0.35, 0.45, facing + (an - 0.5) * 0.8 + v_ash * 0.5) + ash_cover, 0.0, 1.0);
	moss_m *= 1.0 - ash;
	col = mix(col, moss, moss_m);
	col = mix(col, ash_t * ash_color.rgb, ash);
	vec3 n_ash = tri_normal(ash_normal, ap, n0, w, 0.6);
	n_obj = normalize(mix(n_obj, mix(n0, n_obj, 0.4), moss_m));
	n_obj = normalize(mix(n_obj, n_ash, ash));

	vec3 wn = normalize(m * n_obj);
	NORMAL = normalize((VIEW_MATRIX * vec4(wn, 0.0)).xyz);
	ALBEDO = col;
	ROUGHNESS = mix(roughness - edge * 0.15, 0.95, max(moss_m, ash));
	float ao = COLOR.b * (0.75 + 0.25 * smoothstep(0.1, 0.5, lum));
	AO = ao;
	AO_LIGHT_AFFECT = 0.35;
	EMISSION += ALBEDO * sky_ambient(world_pos, wn) * ao;
}
