// Liora's body since 2026-11-07: the Meshy model (art/blender/heroine/meshy_liora.py) with its own painted colour, normal
// and roughness/metal maps, lit like the rest of her (heroine_common: sky as emission, the ember's glow, the rim, the far
// lift, the spirit glide's `dissolve`).
//
// `mask_tex`: R skin, G Meshy's roughness, B Meshy's metalness (the gold thread), A hair. Skin wraps the light further in
// red than in blue and scatters warm light at the terminator (as heroine_skin), and further still for the ember's point
// light; cloth has a soft wrap and a sheen at grazing angles; the hair strips are a dark, matte layer under the hair cards
// (heroine_meshy_hair); the gold thread glints.
//
// The blink: `face_map` (meshy_face_liora.py) says where each texel lies inside an eye (R, G: across and up, -1.5..1.5;
// B: inside). `blink` (0..1, set by the heroine) brings the upper lid down over the painted eye: the skin above the eye,
// darker in the crease and toward its rim, with a lash line along its edge.
shader_type spatial;
render_mode cull_disabled;

#include "res://shaders/heroine/heroine_common.gdshaderinc"

uniform sampler2D albedo_tex : source_color, filter_linear_mipmap_anisotropic, repeat_disable;
uniform sampler2D normal_tex : hint_normal, filter_linear_mipmap_anisotropic, repeat_disable;
uniform sampler2D mask_tex : filter_linear_mipmap_anisotropic, repeat_disable;
uniform sampler2D face_map : filter_linear, repeat_disable, hint_default_black;
// The braids' hair: a painted plait (GPT image, liora_braid.png) laid along each braid by UV2 (meshy_liora.braid_uv2:
// U across its front, V down it in repeats; UV2.y is 1 off the braids).
uniform sampler2D braid_tex : source_color, filter_linear_mipmap_anisotropic, repeat_enable;
uniform float braid_strength : hint_range(0.0, 1.0) = 0.85;
// Wherever a strip shows between the hair cards it carries painted strands (hair_strands.png, GPT image), falling
// straight down round her head (model space), so no smooth band of colour reads as paper.
uniform sampler2D strands_tex : source_color, filter_linear_mipmap_anisotropic, repeat_enable;
uniform float strands_tile = 0.07;
uniform float normal_strength : hint_range(0.0, 2.0) = 1.0;
// (Meshy's maps are OpenGL style, +Y up)
uniform float binormal_sign = 1.0;
uniform vec4 tint : source_color = vec4(1.0);
uniform float saturation : hint_range(0.0, 1.5) = 1.0;
uniform vec3 wrap_rgb = vec3(0.42, 0.22, 0.15);
// The staff's ember is a point light a forearm from her face: with the sun's narrow wrap it drew a hard line of shade
// down her far cheek, where Meshy's face turns from its front to its side in one row of triangles. Point lights wrap
// further on skin, with a smooth (zero-slope) terminator; red wraps furthest, as light scattered under skin does.
uniform vec3 wrap_point = vec3(0.95, 0.7, 0.58);
uniform vec4 sss_color : source_color = vec4(0.9, 0.4, 0.25, 1.0);
uniform float sss : hint_range(0.0, 1.0) = 0.25;
uniform float skin_roughness : hint_range(0.0, 1.0) = 0.62;
uniform float cloth_wrap : hint_range(0.0, 1.0) = 0.3;
uniform float sheen : hint_range(0.0, 2.0) = 0.45;
uniform float hair_spec : hint_range(0.0, 2.0) = 0.05;
uniform float hair_roughness : hint_range(0.0, 1.0) = 0.9;
uniform float hair_tame : hint_range(0.0, 1.0) = 0.9;
uniform float hair_under : hint_range(0.0, 1.0) = 0.5;
uniform float metal_spec : hint_range(0.0, 4.0) = 1.4;
uniform float ao_direct : hint_range(0.0, 1.0) = 0.5;
uniform float blink : hint_range(0.0, 1.0) = 0.0;
uniform vec4 lid_color : source_color = vec4(0.51, 0.35, 0.25, 1.0);
uniform vec4 lash_color : source_color = vec4(0.06, 0.04, 0.035, 1.0);

varying float v_ao;
varying float v_skin;
varying float v_hair;
varying float v_metal;
varying vec3 v_albedo;

void vertex() {
	HERO_VERTEX_COMMON
}

// The upper lid over an eye. q: where in the eye's box (-1..1 corner to corner, bottom to top). Returns how much lid
// covers the texel; `lash` is the dark line along its edge.
float lid_cover(vec2 q, float b, out float lash, out float shade) {
	float span = sqrt(max(1.0 - q.x * q.x, 0.0));
	// the opening's top and bottom at this point across (an almond); the lid's edge travels from the top to the closed
	// eye's line a little below the middle, curving down like a closed eye
	float top = 0.98 * span;
	float closed = -0.38 * span - 0.04;
	float edge = mix(top + 0.06, closed, b);
	float inside = 1.0 - smoothstep(1.0, 1.1, abs(q.x));
	float cover = smoothstep(edge - 0.035, edge + 0.035, q.y) * inside;
	// past the opening's top the painted lid is already there: only draw where the eye was open
	cover *= 1.0 - smoothstep(top + 0.18, top + 0.32, q.y);
	lash = (1.0 - smoothstep(0.0, 0.16, abs(q.y - edge))) * inside * smoothstep(0.08, 0.35, b) * (1.0 - smoothstep(0.85, 1.05, abs(q.x)));
	// the lid's skin: lit on its rounded front, darker toward its rim and in the corners
	shade = mix(0.82, 1.04, smoothstep(edge, edge + 0.7, q.y)) * mix(1.0, 0.86, smoothstep(0.5, 1.0, abs(q.x)));
	return cover * step(0.01, b);
}

void fragment() {
	vec3 col = texture(albedo_tex, UV).rgb;
	vec4 mk = texture(mask_tex, UV);
	float skin = mk.r;
	float hair = mk.a;
	float metal = mk.b;
	vec3 nm = texture(normal_tex, UV).rgb;
	// (Meshy's normal map leans differently on every triangle: on her skin it drew the face's facets, so the skin keeps
	// its smooth normals and the painted shading; the hair keeps a little of it, the cloth all of it, for the weave)
	vec2 nxy = (nm.rg * 2.0 - 1.0) * normal_strength * (1.0 - smoothstep(0.06, 0.3, skin)) * (1.0 - 0.7 * hair);
	// her hair is a deep dark brown (Meshy painted it with copper streaks); since the polish the strips lie under the hair
	// cards (heroine_meshy_hair), the shadowed depth between the locks
	col = mix(col, mix(vec3(dot(col, vec3(0.3, 0.59, 0.11))), col, 0.65) * hair_under, hair * hair_tame);
	if (hair > 0.05 && UV2.y < 1.5) {
		vec2 suv = vec2(atan(v_local.x, v_local.z) * 0.1, -v_local.y) / strands_tile;
		float sl = dot(texture(strands_tex, suv).rgb, vec3(0.3, 0.59, 0.11));
		col *= mix(1.0, clamp(sl / 0.018, 0.35, 2.2), hair);
	}
	if (UV2.y > 1.5 && hair > 0.05) {
		vec4 bt = texture(braid_tex, UV2);
		vec3 bc = mix(vec3(dot(bt.rgb, vec3(0.3, 0.59, 0.11))), bt.rgb, 0.6) * 0.85;
		col = mix(col, bc, hair * bt.a * braid_strength);
	}
	float lid = 0.0;
	if (blink > 0.01) {
		vec4 fm = texture(face_map, UV);
		if (fm.b > 0.85) {
			vec2 q = fm.rg * 3.0 - 1.5;
			float lash, shade;
			lid = lid_cover(q, blink, lash, shade);
			col = mix(col, lid_color.rgb * shade, lid);
			col = mix(col, lash_color.rgb, lash * 0.9);
			nxy *= 1.0 - lid;
			skin = mix(skin, 1.0, lid);
		}
	}
	col = mix(vec3(dot(col, vec3(0.3, 0.59, 0.11))), col, saturation) * tint.rgb;
	// the normal map in the skinned tangent frame, before the ambient and rim terms (Godot's NORMAL_MAP would come after)
	float nz = sqrt(max(0.0, 1.0 - dot(nxy, nxy)));
	NORMAL = normalize(TANGENT * nxy.x + BINORMAL * binormal_sign * nxy.y + NORMAL * nz);
	// (the vertex occlusion is soft on her skin: Meshy's face triangles are big, and the painted face has its shading)
	float ao = mix(1.0, COLOR.g, mix(0.8, 0.25, skin));
	v_ao = ao;
	v_skin = skin;
	v_hair = hair;
	v_metal = metal;
	v_albedo = col;
	ALBEDO = col;
	ROUGHNESS = mix(mix(clamp(mk.g, 0.45, 1.0), hair_roughness, hair), skin_roughness, skin);
	SPECULAR = mix(mix(0.3, 0.06, hair), 0.35, skin);
	AO = ao;
	AO_LIGHT_AFFECT = 0.0;
	EMISSION = hero_ambient(col, NORMAL, VIEW, INV_VIEW_MATRIX, ao);
	HERO_DISSOLVE
}

void light() {
	float shade = hero_shade(ATTENUATION, LIGHT_IS_DIRECTIONAL, LIGHT, INV_VIEW_MATRIX);
	float occ = mix(1.0, v_ao, ao_direct);
	float ndl = dot(NORMAL, LIGHT);
	// skin: per-channel wrap and a warm scatter near the terminator; cloth and hair a softer wrap
	vec3 w = wrap_rgb;
	vec3 diff_skin = clamp((vec3(ndl) + w) / ((1.0 + w) * (1.0 + w)), 0.0, 1.0);
	if (!LIGHT_IS_DIRECTIONAL) {
		vec3 t = clamp((vec3(ndl) + wrap_point) / (1.0 + wrap_point), 0.0, 1.0);
		diff_skin = t * t * (3.0 - 2.0 * t) * 0.85;
	}
	float scatter = smoothstep(-w.r, 0.3, ndl) * (1.0 - smoothstep(0.0, 0.55, ndl));
	diff_skin += sss_color.rgb * scatter * sss;
	vec3 diff_cloth = vec3(clamp((ndl + cloth_wrap) / ((1.0 + cloth_wrap) * (1.0 + cloth_wrap)), 0.0, 1.0));
	vec3 diff = mix(diff_cloth, diff_skin, v_skin);
	DIFFUSE_LIGHT += LIGHT_COLOR * diff * shade * occ / PI;
	// specular: GGX with Fresnel for skin and cloth, a tinted glint on the gold thread
	float spec = hero_ggx(NORMAL, LIGHT, VIEW, ROUGHNESS, 0.04) * mix(mix(0.6, 0.1, v_hair), 0.8, v_skin);
	SPECULAR_LIGHT += LIGHT_COLOR * spec * shade * occ * SPECULAR_AMOUNT;
	if (v_metal > 0.05) {
		float g = hero_ggx(NORMAL, LIGHT, VIEW, max(ROUGHNESS * 0.7, 0.25), 1.0);
		SPECULAR_LIGHT += LIGHT_COLOR * v_albedo * g * v_metal * metal_spec * shade * occ;
	}
	// hair: a long, soft, warm highlight (a cheap stand-in for strands)
	if (v_hair > 0.05) {
		vec3 h = normalize(LIGHT + VIEW);
		float s = pow(clamp(dot(NORMAL, h), 0.0, 1.0), 24.0) * clamp(ndl * 0.5 + 0.5, 0.0, 1.0);
		SPECULAR_LIGHT += LIGHT_COLOR * vec3(0.9, 0.75, 0.6) * s * hair_spec * v_hair * shade * occ;
	}
	// cloth: woven fibres catch the light at grazing angles, tinted by the dye
	float ndv = clamp(dot(NORMAL, VIEW), 0.0, 1.0);
	float sh = pow(1.0 - ndv, 4.0) * clamp(ndl * 0.5 + 0.5, 0.0, 1.0) * (1.0 - v_skin) * (1.0 - v_hair);
	SPECULAR_LIGHT += LIGHT_COLOR * sh * sheen * mix(v_albedo, vec3(1.0), 0.35) * shade / PI;
}
