// Ash crystals: pale selenite blades that look translucent and glow faintly at night.
// Opaque (no sorting issues); translucency is faked with a parallax "deep" layer of the fibre
// texture, light transmitted through the blade toward the viewer and a fresnel sky reflection.
//
// Vertex colours: G = per-crystal phase, B = ambient occlusion, A = 0 at the root, 1 at the tip.
// INSTANCE_CUSTOM.x = variation seed, INSTANCE_CUSTOM.y = ash dusting (zeros are fine).
shader_type spatial;
render_mode cull_back, specular_disabled;

#include "res://shaders/include/planet_light.gdshaderinc"

uniform sampler2D fibre_tex : source_color, filter_linear_mipmap_anisotropic, repeat_enable;
uniform sampler2D fibre_normal : hint_normal, filter_linear_mipmap_anisotropic, repeat_enable;
uniform vec4 surface_color : source_color = vec4(0.93, 0.94, 0.95, 1.0);
uniform vec4 deep_color : source_color = vec4(0.66, 0.72, 0.78, 1.0);
uniform float depth_scale = 0.18;          // parallax depth of the inner layer (UV units)
uniform vec4 transmit_color : source_color = vec4(0.85, 0.95, 1.0, 1.0);
uniform float transmission : hint_range(0.0, 3.0) = 1.2;
uniform float roughness : hint_range(0.0, 1.0) = 0.18;
uniform float glint : hint_range(0.0, 4.0) = 1.4;
uniform float reflection : hint_range(0.0, 2.0) = 0.6;
// Night glow (scaled by 1 - daylight()).
uniform vec4 glow_color : source_color = vec4(0.55, 0.78, 1.0, 1.0);
uniform float glow_night = 1.4;
uniform float glow_day = 0.04;
uniform float glow_pulse = 0.15;
uniform vec4 ash_color : source_color = vec4(0.6, 0.6, 0.59, 1.0);
uniform float ash_base : hint_range(0.0, 1.0) = 0.0;

varying vec3 v_world_normal;
varying float v_seed;
varying float v_ash;

void vertex() {
	v_seed = INSTANCE_CUSTOM.x;
	v_ash = clamp(INSTANCE_CUSTOM.y + ash_base, 0.0, 1.0);
	v_world_normal = normalize((MODEL_MATRIX * vec4(NORMAL, 0.0)).xyz);
}

void fragment() {
	vec3 world_pos = (INV_VIEW_MATRIX * vec4(VERTEX, 1.0)).xyz;
	vec3 up = normalize(world_pos);
	vec3 wn = normalize(v_world_normal);
	vec3 view_w = normalize((INV_VIEW_MATRIX * vec4(VIEW, 0.0)).xyz);
	float tip = COLOR.a;
	float phase = COLOR.g;

	// Surface fibres plus a deeper, blurrier layer offset along the view (fake refraction depth).
	vec3 surf = texture(fibre_tex, UV).rgb;
	vec2 par = vec2(dot(VIEW, TANGENT), dot(VIEW, BINORMAL));
	vec3 deep = textureLod(fibre_tex, UV * 0.7 - par * depth_scale + phase, 3.0).rgb;
	float fres = pow(1.0 - clamp(dot(NORMAL, VIEW), 0.0, 1.0), 3.0);
	vec3 col = mix(deep * deep_color.rgb * 1.15, surf * surface_color.rgb, 0.5 + 0.45 * fres);
	col *= 0.9 + 0.2 * v_seed;
	// Ash settles on upward facets and around the root.
	float ash = clamp(v_ash * (smoothstep(0.2, 0.8, dot(wn, up)) + (1.0 - tip) * 0.6), 0.0, 1.0);
	col = mix(col, ash_color.rgb, ash * 0.85);
	ALBEDO = col;
	ROUGHNESS = mix(roughness, 0.9, ash);
	NORMAL_MAP = texture(fibre_normal, UV).rgb;
	NORMAL_MAP_DEPTH = 0.35;
	float ao = COLOR.b;
	AO = ao;
	AO_LIGHT_AFFECT = 0.3;
	vec3 sky = sky_ambient(world_pos, wn);
	EMISSION += ALBEDO * sky * ao;
	// Sky reflection on the facets.
	vec3 r = reflect(-view_w, wn);
	EMISSION += sky_ambient(world_pos, r) * fres * reflection * (1.0 - ash) * ao;

	// Inner glow: strongest at night, brighter toward the root, gently pulsing per crystal.
	float night = 1.0 - daylight(world_pos);
	float pulse = 1.0 + glow_pulse * sin(TIME * 0.6 + phase * 6.2832 + v_seed * 4.0);
	float inner = (0.45 + 0.55 * (1.0 - tip)) * (0.5 + 0.9 * dot(deep, vec3(0.333)));
	// fracture planes and fibres catch more of the light
	float lines = smoothstep(0.82, 0.97, dot(surf, vec3(0.333)));
	float g = mix(glow_day, glow_night, night) * pulse * (inner + lines * 0.8) * (1.0 - ash * 0.7);
	EMISSION += glow_color.rgb * g * (0.45 + 0.55 * fres);
	BACKLIGHT = transmit_color.rgb * transmission * (1.0 - ash);
}

void light() {
	float ndl = dot(NORMAL, LIGHT);
	DIFFUSE_LIGHT += clamp(ndl * 0.7 + 0.3, 0.0, 1.0) * ATTENUATION * LIGHT_COLOR / PI;
	// Light passing through the blade.
	float through = pow(clamp(dot(VIEW, -LIGHT), 0.0, 1.0), 2.0);
	DIFFUSE_LIGHT += BACKLIGHT * (through * 0.7 + 0.15) * ATTENUATION * LIGHT_COLOR / PI;
	// Sharp facet glints.
	vec3 h = normalize(LIGHT + VIEW);
	float a = ROUGHNESS * ROUGHNESS;
	float nh = clamp(dot(NORMAL, h), 0.0, 1.0);
	float d = a * a / (PI * pow(nh * nh * (a * a - 1.0) + 1.0, 2.0));
	SPECULAR_LIGHT += d * glint * clamp(ndl, 0.0, 1.0) * ATTENUATION * LIGHT_COLOR * 0.25;
}
