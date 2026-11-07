// Shared surface code for the Bloom village kit (huts, hall, shrine, props): textured, lit by the
// planet (sun and moon with cloud and planet shadows, sky light as emission), plus the village's own
// light: lantern shells, glowing interiors and embers that Village.set_hour() turns up at dusk.
//
// Vertex colour (baked by art/blender/village): RGB = tint times ambient occlusion, A = sway weight.
// Tiling textures use UVs in metres times `uv_scale`.
#ifndef VILLAGE_COMMON_INC
#define VILLAGE_COMMON_INC

#include "res://shaders/include/planet_light.gdshaderinc"

uniform sampler2D albedo_tex : source_color, hint_default_white, filter_linear_mipmap_anisotropic, repeat_enable;
uniform sampler2D normal_tex : hint_normal, filter_linear_mipmap_anisotropic, repeat_enable;
uniform bool has_normal = false;
uniform vec4 tint : source_color = vec4(1.0);
uniform float uv_scale = 1.0;
uniform vec2 uv_scale2 = vec2(1.0, 1.0);
// Added after scaling (round unique textures centred on a platform: the plaza).
uniform vec2 uv_offset = vec2(0.0, 0.0);
uniform float normal_strength = 1.0;
// premium foundation: an optional unique ORM map (R = ambient occlusion, G = roughness) from lib/bake.py, for assets with their own bakes.
uniform sampler2D orm_tex : hint_default_white, filter_linear_mipmap_anisotropic, repeat_enable;
uniform bool has_orm = false;
uniform float roughness_value = 0.85;
uniform float specular_value = 0.35;
uniform float saturation = 1.0;
uniform float brightness = 1.0;
// Per instance (instance uniform `variant`, or INSTANCE_CUSTOM.x on MultiMeshes): hue and value shifts.
uniform float hue_variation = 0.08;
uniform float ambient_strength = 1.0;
// Object-space triplanar mapping instead of UVs (rocks and stones): repeats per metre.
uniform float triplanar = 0.0;
// Moss on up-facing surfaces (stones), from the moss texture.
uniform sampler2D moss_tex : source_color, filter_linear_mipmap_anisotropic, repeat_enable;
uniform float moss_amount = 0.0;
// Village light, driven by Village.set_hour(): 0 = none, 1 = lantern shell, 2 = interior, 3 = embers.
uniform int emit_mode = 0;
uniform vec4 emit_color : source_color = vec4(1.0, 0.55, 0.22, 1.0);
uniform float emit_energy = 0.0;
// Wind sway of cloth and hanging things (metres at weight 1 and |wind| = 1).
uniform float sway = 0.0;
uniform float flutter = 0.0;
// Banner atlas: the cloth picks one of `cells` columns by variant (0 = keep the baked cell).
uniform float cells = 0.0;
// M8 world: turf follows the year (the same formulas as the lawn and terrain.gdshader).
uniform float seasonal = 0.0;
global uniform float season;

instance uniform float variant = 0.0;
// Per building (VillageLife): 1 = its lanterns and hearth are lit, 0 = its people have gone to bed.
instance uniform float lit = 1.0;

varying vec3 v_world;
varying vec3 v_obj;
varying vec3 v_obj_n;
varying float v_cloud;
varying float v_var;
varying float v_flicker;

float v_hash(float n) {
	return fract(sin(n * 127.1) * 43758.5453);
}

float v_hash3(vec3 p) {
	return fract(sin(dot(p, vec3(127.1, 311.7, 74.7))) * 43758.5453);
}

// Firelight flicker for a light source near `p`: a few incommensurate sines.
float village_flicker(vec3 p, float t) {
	float h = v_hash3(floor(p * 1.5)) * 50.0;
	return 0.82 + 0.1 * sin(t * 7.3 + h) + 0.06 * sin(t * 13.7 + h * 1.7) + 0.05 * sin(t * 3.1 + h * 0.6);
}

// Wind sway of cloth and hanging things; returns the per-instance variant (0..1).
float village_sway(inout vec3 vertex, vec3 normal, vec4 col, mat4 model, float time, vec4 custom) {
	float vv = fract(variant + custom.x);
	if (col.a > 0.0 && (sway > 0.0 || flutter > 0.0)) {
		vec3 w = vec3(dot(wind, normalize(model[0].xyz)), dot(wind, normalize(model[1].xyz)),
				dot(wind, normalize(model[2].xyz)));
		w.y = 0.0;
		float ph = dot(model[3].xyz, vec3(0.13, 0.07, 0.11)) + vv * 6.0;
		float gust = 0.55 + 0.35 * sin(time * 0.8 + ph) + 0.2 * sin(time * 1.9 + ph * 1.3);
		vec3 q = floor(vertex * 4.0) * 0.25;
		float wave = sin(time * 2.4 + ph + q.x * 1.3 + q.z * 1.1 - vertex.y * 1.8);
		vec3 off = w * sway * col.a * gust * (0.65 + 0.35 * wave);
		off.y -= length(off) * 0.25;
		float fl = sin(time * 5.3 + ph * 2.0 + vertex.x * 3.1 + vertex.z * 2.3 - vertex.y * 2.7)
				+ 0.5 * sin(time * 8.9 + vertex.y * 5.0 + ph);
		off += normal * fl * flutter * col.a * (0.3 + length(wind));
		vertex += off;
	}
	return vv;
}

// Everything the surface needs from the vertex stage (varyings can only be written in vertex()).
#define VILLAGE_VERTEX \
	v_var = village_sway(VERTEX, NORMAL, COLOR, MODEL_MATRIX, TIME, INSTANCE_CUSTOM); \
	v_obj = VERTEX; \
	v_obj_n = NORMAL; \
	v_world = (MODEL_MATRIX * vec4(VERTEX, 1.0)).xyz; \
	v_cloud = cloud_shadow(v_world); \
	v_flicker = village_flicker(v_world, TIME);

vec4 village_sample(sampler2D tex, vec2 uv, vec3 obj, vec3 obj_n) {
	if (triplanar > 0.0) {
		vec3 b = pow(abs(obj_n), vec3(4.0));
		b /= b.x + b.y + b.z;
		vec3 p = obj * triplanar;
		return texture(tex, p.zy) * b.x + texture(tex, p.xz) * b.y + texture(tex, p.xy) * b.z;
	}
	return texture(tex, uv);
}

// Albedo, normal map, roughness and the village's own emission. `uv` is the mesh UV.
void village_surface(vec2 uv, vec4 col, vec3 view_normal, mat4 inv_view, float time, vec3 world, vec3 obj,
		vec3 obj_n, float vv, float flicker, out vec3 albedo, out vec3 emission, out float rough, out float ao,
		out vec3 nmap, out bool use_nmap) {
	vec2 st = uv * uv_scale * uv_scale2 + uv_offset;
	if (cells > 0.0) {
		// Banner cloth: shift the baked first cell to the variant's cell.
		st.x += floor(vv * cells) / cells;
	}
	vec4 t = village_sample(albedo_tex, st, obj, obj_n);
	vec3 c = t.rgb;
	float l = dot(c, vec3(0.3, 0.59, 0.11));
	c = mix(vec3(l), c, saturation) * brightness;
	// Per-instance variation: a little warmer/cooler and lighter/darker.
	float hv = (v_hash(vv * 31.0 + 0.5) - 0.5) * hue_variation;
	c *= vec3(1.0 + hv, 1.0 + hv * 0.4, 1.0 - hv * 0.6) * (1.0 + (vv - 0.5) * hue_variation);
	vec3 wn = normalize((inv_view * vec4(view_normal, 0.0)).xyz);
	if (moss_amount > 0.0) {
		vec3 up = normalize(world);
		float m = smoothstep(0.35, 0.9, dot(wn, up) + (village_sample(moss_tex, st * 0.7, obj, obj_n).g - 0.4) * 0.6);
		c = mix(c, village_sample(moss_tex, st * 0.9, obj, obj_n).rgb * 0.85, m * moss_amount);
	}
	albedo = c * tint.rgb * col.rgb;
	if (seasonal > 0.0) {
		float s_win = smoothstep(0.66, 0.8, season) * (1.0 - smoothstep(0.92, 1.0, season));
		float s_aut = smoothstep(0.45, 0.6, season) * (1.0 - smoothstep(0.85, 0.95, season));
		float s_spr = 1.0 - smoothstep(0.04, 0.2, season) + smoothstep(0.96, 1.0, season);
		albedo = mix(albedo, albedo * vec3(1.15, 0.95, 0.6), s_aut * 0.35 * seasonal);
		albedo = mix(albedo, albedo * vec3(1.04, 1.16, 0.82), s_spr * 0.6 * seasonal);
		float al = dot(albedo, vec3(0.3, 0.59, 0.11));
		albedo = mix(albedo, vec3(al) * vec3(1.42, 1.08, 0.54) + vec3(0.045, 0.03, 0.01), s_win * 0.82 * seasonal);
		// Frost in the hollows of the turf.
		albedo = mix(albedo, vec3(0.8, 0.84, 0.9), s_win * 0.28 * seasonal * smoothstep(0.25, 0.5, l));
	}
	ao = clamp(max(col.r, max(col.g, col.b)), 0.0, 1.0);
	rough = roughness_value;
	float orm_glow = 0.0;  // premium props: ORM.b is a baked glow mask (lantern windows, embers) where a material has emit_mode 1
	if (has_orm) {  // premium foundation
		vec3 orm = texture(orm_tex, st).rgb;
		albedo *= orm.r;  // (sky light arrives as emission below, so occlusion has to darken it here)
		ao *= orm.r;
		rough = orm.g;
		orm_glow = orm.b;
	}
	use_nmap = has_normal;
	nmap = has_normal ? village_sample(normal_tex, st, obj, obj_n).rgb : vec3(0.5, 0.5, 1.0);
	emission = albedo * sky_ambient(world, wn) * ambient_strength;
	if (emit_mode > 0 && emit_energy > 0.0) {
		float e = emit_energy * flicker * (emit_mode == 3 ? 1.0 : lit);
		if (emit_mode == 1) {
			// Gourd lantern: the shell glows from inside, brightest through the carved pattern.
			float pat = smoothstep(0.35, 0.75, l);
			vec3 amber = mix(emit_color.rgb * vec3(1.0, 0.75, 0.5), emit_color.rgb, pat);
			if (has_orm) {
				// premium props: the mask says where it shines: a dim honey through the shell, full amber in the windows
				pat = orm_glow;
				amber = mix(emit_color.rgb * vec3(1.0, 0.72, 0.42), emit_color.rgb * vec3(1.0, 0.95, 0.8), smoothstep(0.2, 0.9, pat));
				emission += amber * e * pat * 1.5;
			} else {
				emission += amber * e * (0.3 + 1.2 * pat) * (0.6 + 0.4 * col.g);
			}
		} else if (emit_mode == 2) {
			// Hut interior lit by the hearth: warm, brighter low down.
			float low = 1.0 - smoothstep(0.0, 2.2, obj.y);
			emission += emit_color.rgb * e * (0.25 + 0.75 * low) * (0.5 + 0.5 * l);
		} else {
			// Embers: glowing cracks in the charcoal.
			// (M8 world: glowing only in patches: every dark furrow of the bark glowing read as a ladder of orange stripes.)
				float ember_patch = smoothstep(0.1, 0.75, sin(obj.x * 7.3 + obj.y * 5.1 + 1.7) * sin(obj.z * 6.7 + obj.y * 4.3) + 0.45);
				float crack = (1.0 - smoothstep(0.05, 0.16, l)) * ember_patch;
			float pulse = 0.7 + 0.3 * sin(time * 1.7 + obj.x * 9.0 + obj.z * 7.0);
			emission += emit_color.rgb * e * (0.04 + crack * crack * 1.2) * pulse;
		}
	}
}

#endif
