// The opaque body of a premium crown (art/blender/veg_lobed.py): the field's level set under the cards. No alpha and no discard, so it is the
// cheap part of a crown, and it stops see-through holes. Same colour pipeline, wind and light as the cards (foliage_common.gdshaderinc).
// CUSTOM0.xyz = the vertex minus its lobe's centre (winter, growth and withering shrink a lobe toward it), .w = the lobe's sway phase.
shader_type spatial;
render_mode cull_back, depth_draw_opaque, specular_disabled;

#include "res://shaders/include/planet_light.gdshaderinc"
#include "res://shaders/include/foliage_common.gdshaderinc"

uniform sampler2D albedo_tex : source_color, filter_linear_mipmap_anisotropic, repeat_enable;
// Metres per texture repeat of the leaf mass.
uniform float tex_size = 4.0;
// A darker, cooler core: this is the shade between the cards, and a brighter one would read as a plastic ball between the leaves.
uniform float body_value : hint_range(0.2, 1.2) = 0.72;

varying vec3 v_up;
varying vec3 v_world_normal;
varying vec3 v_obj;
varying vec3 v_obj_n;
varying float v_seed;
varying float v_ash;
varying flat vec4 v_growth;

void vertex() {
	v_seed = fract(INSTANCE_CUSTOM.x);
	v_ash = clamp(INSTANCE_CUSTOM.y + ash_base, 0.0, 1.0);
	v_growth = growth_state(INSTANCE_CUSTOM);
	v_obj = VERTEX;
	v_obj_n = NORMAL;
	float s = body_scale(v_growth, v_seed);
	VERTEX = VERTEX - CUSTOM0.xyz * (1.0 - s);
	VERTEX = growth_vertex(VERTEX, v_growth, v_seed);
	vec3 off = wind_offset(COLOR, MODEL_MATRIX, v_seed, TIME);
	if (lobe_sway > 0.0) {
		off += lobe_offset(CUSTOM0.w, COLOR.r, MODEL_MATRIX, v_seed, TIME);
	}
	VERTEX += off * growth_scale(v_growth);
	bool out_of_range = false;
	if (lod_role != 0.0) {
		float m = lod_mix(MODEL_MATRIX[3].xyz, CAMERA_POSITION_WORLD);
		// (bodies swap at the middle of the hand-over: near and far ones are the same shape)
		out_of_range = (lod_role < 0.0 && m >= 0.5) || (lod_role > 0.0 && m < 0.5);
	}
	if (out_of_range || s <= 0.001) {
		VERTEX = vec3(0.0);  // no pixels
	}
	v_up = normalize((MODEL_MATRIX * vec4(VERTEX, 1.0)).xyz);
	v_world_normal = normalize((MODEL_MATRIX * vec4(NORMAL, 0.0)).xyz);
}

void fragment() {
	float dist = length(VERTEX);
	float calm = smoothstep(calm_begin, calm_end, dist);
	// Triplanar in object space (a body has no UVs worth having).
	vec3 w = abs(v_obj_n);
	w = pow(w, vec3(4.0));
	w /= w.x + w.y + w.z;
	vec3 p = v_obj / tex_size;
	vec3 t = texture(albedo_tex, p.zy).rgb * w.x + texture(albedo_tex, p.xz).rgb * w.y + texture(albedo_tex, p.xy).rgb * w.z;
	vec3 base = t * tint.rgb * body_value * mix(shade_cool.rgb, shade_warm.rgb, smoothstep(0.2, 0.85, COLOR.b));
	vec3 wn = normalize(v_world_normal);
	vec3 world_pos = (INV_VIEW_MATRIX * vec4(VERTEX, 1.0)).xyz;
	vec3 up = normalize(world_pos);
	float turn = 0.0;
	float dry = 0.0;
	float ash = 0.0;
	float card = COLOR.g;
	vec3 col = foliage_color(base, card, v_seed, calm, v_growth, v_ash, wn, up, turn, dry, ash);
	ALBEDO = col;
	ROUGHNESS = 0.8;
	NORMAL = normalize((VIEW_MATRIX * vec4(wn, 0.0)).xyz);
	float ao = COLOR.b;
	AO = ao;
	AO_LIGHT_AFFECT = 0.55;
	EMISSION += ALBEDO * sky_ambient(world_pos, wn) * ao * ambient_strength;
	BACKLIGHT = mix(mix(translucency_color.rgb, vec3(0.9, 0.5, 0.12), turn), vec3(0.75, 0.45, 0.12), dry) * translucency * 0.4 * (1.0 - ash * 0.8);
}

void light() {
	float shade = mix(ATTENUATION, 1.0, shadow_soften);  // as the cards: the gaps between them must not read as black holes
	if (LIGHT_IS_DIRECTIONAL) shade *= smoothstep(-0.05, 0.05, dot(v_up, (INV_VIEW_MATRIX * vec4(LIGHT, 0.0)).xyz));
	float ndl = dot(NORMAL, LIGHT);
	float diff = clamp((ndl + wrap) / (1.0 + wrap), 0.0, 1.0);
	diff *= diff * 0.6 + 0.4;
	DIFFUSE_LIGHT += diff * shade * LIGHT_COLOR / PI;
	float through = pow(clamp(dot(VIEW, -LIGHT), 0.0, 1.0), 2.0);
	float back = clamp(-ndl * 0.5 + 0.5, 0.0, 1.0);
	DIFFUSE_LIGHT += BACKLIGHT * (through * (0.6 + 0.6 * back) + back * 0.2) * shade * LIGHT_COLOR / PI;
}
