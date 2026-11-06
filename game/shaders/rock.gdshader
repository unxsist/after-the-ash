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
