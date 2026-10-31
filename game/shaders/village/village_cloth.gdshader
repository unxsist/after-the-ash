// Two-sided cloth (door hangings, banners, ribbons): sways in the planet's wind, light shines
// through it a little. See village_common.
shader_type spatial;
render_mode depth_draw_opaque, cull_disabled;

#include "res://shaders/village/village_common.gdshaderinc"

uniform float translucency = 0.35;

void vertex() {
	village_vertex(VERTEX, NORMAL, COLOR, MODEL_MATRIX, TIME, INSTANCE_CUSTOM);
}

void fragment() {
	vec3 alb, em, nm;
	float r, ao;
	bool use_nm;
	// NORMAL is already flipped on back faces (cull_disabled).
	village_surface(UV, COLOR, NORMAL, INV_VIEW_MATRIX, TIME, alb, em, r, ao, nm, use_nm);
	ALBEDO = alb;
	EMISSION = em;
	ROUGHNESS = r;
	SPECULAR = specular_value;
	AO = ao;
	AO_LIGHT_AFFECT = 0.2;
	BACKLIGHT = alb * translucency;
}

void light() {
	float shade = ATTENUATION;
	if (LIGHT_IS_DIRECTIONAL) {
		shade *= v_cloud * planet_shadow(v_world, (INV_VIEW_MATRIX * vec4(LIGHT, 0.0)).xyz);
	}
	planet_light(NORMAL, LIGHT, VIEW, LIGHT_COLOR, shade, ROUGHNESS, DIFFUSE_LIGHT, SPECULAR_LIGHT);
	// Light through the cloth from behind.
	float back = clamp(-dot(NORMAL, LIGHT), 0.0, 1.0);
	DIFFUSE_LIGHT += BACKLIGHT * back * shade * LIGHT_COLOR / PI;
}
