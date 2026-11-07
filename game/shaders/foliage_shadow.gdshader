// The shadow proxy of a premium plant (art/blender/veg_lobed.py): an opaque body plus coarse wood, drawn only in the shadow passes
// (SHADOW_CASTING_SETTING_SHADOWS_ONLY in Scatter and the village): cards cast nothing, so alpha-tested overdraw stays out of every cascade.
// Grows, withers, sways and bares in winter like what it stands for. CUSTOM0.xyz = the vertex minus its lobe's centre (zero on wood).
shader_type spatial;
render_mode cull_back, unshaded;

#include "res://shaders/include/planet_light.gdshaderinc"
#include "res://shaders/include/foliage_common.gdshaderinc"

void vertex() {
	float seed = fract(INSTANCE_CUSTOM.x);
	vec4 g = growth_state(INSTANCE_CUSTOM);
	float s = body_scale(g, seed);
	VERTEX = VERTEX - CUSTOM0.xyz * (1.0 - s);
	VERTEX = growth_vertex(VERTEX, g, seed);
	VERTEX += wind_offset(COLOR, MODEL_MATRIX, seed, TIME) * growth_scale(g);
	if (s <= 0.001 && dot(CUSTOM0.xyz, CUSTOM0.xyz) > 1e-6) {
		VERTEX = vec3(0.0);  // the crown has gone: no shadow
	}
}

void fragment() {
	ALBEDO = vec3(0.0);
}
