// Trodden earth, tilled soil and the village lawn laid over the terrain (paths, worn patches, the
// meadow the village keeps where the wild wood was cleared). The meshes hug the
// ground a few centimetres above it; edges fade out raggedly so the earth seems worn into the grass.
// COLOR.r = distance from the edge (0 at the edge, 1 inside), COLOR.g = wear (darker, more compacted).
// UV = texture coordinates in metres.
// Two shaders use this: village_ground.gdshader (blended, for the fraying edges) and village_ground_solid.gdshader
// (opaque: define VILLAGE_GROUND_SOLID first; the lawn's fully covered quads, see VillageGround.add_grid).
#include "res://shaders/include/planet_light.gdshaderinc"

uniform sampler2D albedo_tex : source_color, filter_linear_mipmap_anisotropic, repeat_enable;
uniform sampler2D normal_tex : hint_normal, filter_linear_mipmap_anisotropic, repeat_enable;
uniform float uv_scale = 0.5;
uniform vec4 tint : source_color = vec4(1.0);
uniform float saturation = 1.0;
uniform vec4 wear_tint : source_color = vec4(0.82, 0.74, 0.66, 1.0);
uniform float edge_soft = 0.45;
uniform float raggedness = 0.6;
uniform float opacity = 1.0;
uniform float normal_strength = 0.8;
uniform float roughness_value = 0.95;
// M8 world: the lawn follows the year like the ground and grass around it (terrain.gdshader's formulas).
uniform float seasonal = 0.0;
global uniform float season;

varying vec3 v_world;
varying float v_cloud;

void vertex() {
	v_world = (MODEL_MATRIX * vec4(VERTEX, 1.0)).xyz;
	v_cloud = cloud_shadow(v_world);
}

void fragment() {
	vec2 st = UV * uv_scale;
	vec4 t = texture(albedo_tex, st);
	// Low-frequency breakup from the same texture, sampled far apart and blurred by mip level.
	float n1 = texture(albedo_tex, UV * 0.071 + vec2(0.37, 0.11)).g;
	float n2 = texture(albedo_tex, UV * 0.23 + vec2(0.71, 0.53)).r;
	float rag = (n1 - 0.45) * 1.2 + (n2 - 0.45) * 0.6;
	float a = smoothstep(0.0, edge_soft, COLOR.r + rag * raggedness * (1.0 - COLOR.r) - 0.12);
	vec3 c = mix(vec3(dot(t.rgb, vec3(0.3, 0.59, 0.11))), t.rgb, saturation) * tint.rgb;
	c = mix(c, c * wear_tint.rgb, COLOR.g * (0.6 + 0.4 * n2));
	if (seasonal > 0.0) {
		// M8 world: the lawn isn't a carpet: broad, soft drifts of deeper green and sunlit dry grass (the same image, far
		// down its mips, as smooth noise), like terrain.gdshader's meadows around it.
		float drift = textureLod(albedo_tex, UV * 0.0171 + vec2(0.13, 0.41), 6.0).g + textureLod(albedo_tex, UV * 0.0417, 5.0).r - textureLod(albedo_tex, vec2(0.5), 11.0).g * 2.0;
		c *= mix(vec3(0.74, 0.92, 0.72), vec3(1.14, 1.06, 0.74), smoothstep(-0.05, 0.05, drift * 1.6));
		float winter = smoothstep(0.66, 0.8, season) * (1.0 - smoothstep(0.92, 1.0, season));
		float autumn = smoothstep(0.45, 0.6, season) * (1.0 - smoothstep(0.85, 0.95, season));
		float spring = 1.0 - smoothstep(0.04, 0.2, season) + smoothstep(0.96, 1.0, season);
		c = mix(c, c * vec3(1.15, 0.95, 0.6), autumn * 0.35 * seasonal);
		c = mix(c, c * vec3(1.04, 1.16, 0.82), spring * 0.6 * seasonal);
		float l = dot(c, vec3(0.3, 0.59, 0.11));
		c = mix(c, vec3(l) * vec3(1.26, 1.04, 0.64) + vec3(0.035, 0.025, 0.012), winter * 0.82 * seasonal);
		// Hoar frost in broad soft drifts, on the grass tips (the same idea as the terrain's: no hard white patches).
		float frost = winter * mix(0.05, 0.36, smoothstep(-0.14, 0.16, drift)) * (0.55 + 0.45 * smoothstep(0.08, 0.3, l)) * seasonal;
		c = mix(c, vec3(0.82, 0.86, 0.92), frost);
	}
	ALBEDO = c;
#ifndef VILLAGE_GROUND_SOLID
	ALPHA = clamp(a * opacity, 0.0, 1.0);
#endif
	ROUGHNESS = roughness_value;
	SPECULAR = 0.2;
	NORMAL_MAP = texture(normal_tex, st).rgb;
	NORMAL_MAP_DEPTH = normal_strength;
	vec3 wn = normalize((INV_VIEW_MATRIX * vec4(NORMAL, 0.0)).xyz);
	EMISSION = ALBEDO * sky_ambient(v_world, wn);
}

void light() {
	float shade = ATTENUATION;
	if (LIGHT_IS_DIRECTIONAL) {
		shade *= v_cloud * planet_shadow(v_world, (INV_VIEW_MATRIX * vec4(LIGHT, 0.0)).xyz);
	}
	planet_light(NORMAL, LIGHT, VIEW, LIGHT_COLOR, shade, ROUGHNESS, DIFFUSE_LIGHT, SPECULAR_LIGHT);
}
