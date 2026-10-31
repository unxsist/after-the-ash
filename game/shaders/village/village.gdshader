// Opaque village surfaces (walls, wood, roof, thatch, stone, clay, lanterns). See village_common.
shader_type spatial;
render_mode depth_draw_opaque;

#include "res://shaders/village/village_common.gdshaderinc"

void vertex() {
	village_vertex(VERTEX, NORMAL, COLOR, MODEL_MATRIX, TIME, INSTANCE_CUSTOM);
}

void fragment() {
	vec3 alb, em, nm;
	float r, ao;
	bool use_nm;
	village_surface(UV, COLOR, NORMAL, INV_VIEW_MATRIX, TIME, alb, em, r, ao, nm, use_nm);
	ALBEDO = alb;
	EMISSION = em;
	ROUGHNESS = r;
	SPECULAR = specular_value;
	AO = ao;
	AO_LIGHT_AFFECT = 0.25;
	if (use_nm) {
		NORMAL_MAP = nm;
		NORMAL_MAP_DEPTH = normal_strength;
	}
}

void light() {
	float shade = ATTENUATION;
	if (LIGHT_IS_DIRECTIONAL) {
		shade *= v_cloud * planet_shadow(v_world, (INV_VIEW_MATRIX * vec4(LIGHT, 0.0)).xyz);
	}
	planet_light(NORMAL, LIGHT, VIEW, LIGHT_COLOR, shade, ROUGHNESS, DIFFUSE_LIGHT, SPECULAR_LIGHT);
}
