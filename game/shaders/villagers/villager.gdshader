// Villagers drawn from vertex animation textures (VAT), one MultiMesh per variant (see src/tribe/crowd.gd).
//
// Mesh: UV = atlas UV; UV2.x = VAT column (the vertex's index in the bake), UV2.y = tint slot + 8 * load id.
// VAT (half float): rows [0, frames_total) hold object-space positions (A = visible), rows
// [frames_total, 2 * frames_total) the normals. clips[i] = (first row, frames, duration s, 0).
//
// Per instance:
//   INSTANCE_CUSTOM.x = clip A + 8 * clip B + 64 * floor(512 * phase of B)   (B = the clip we blend from)
//   INSTANCE_CUSTOM.y = crowd time at which clip A's phase was 0 (adjusted when the rate changes)
//   INSTANCE_CUSTOM.z = clip A playback rate
//   INSTANCE_CUSTOM.w = crowd time clip A started (the cross-fade from B runs for blend_time)
//   COLOR.r = palette index of cloth A + 16 * cloth B + 256 * cloth C
//   COLOR.g = skin tone (multiplies the atlas skin, ~0.6..1.3) + 4 * hair tone (0..1, light to dark)
//   COLOR.b = carried load (0 none, 1 basket, 2 jar, 3 wood) + 4 * flags (1 = no flowers,
//             2 = dissolving away since clip A started, 4 = dissolving in since clip A started)
//   COLOR.a = random seed 0..1
shader_type spatial;
render_mode cull_back, depth_draw_opaque;

#include "res://shaders/include/planet_light.gdshaderinc"

uniform sampler2D vat : filter_nearest, repeat_disable;
uniform sampler2D atlas : source_color, filter_linear_mipmap_anisotropic, repeat_disable;
uniform int frames_total = 1;
uniform vec4 clips[8];
uniform vec3 palette[16];
uniform float crowd_time = 0.0;
uniform float blend_time = 0.25;
uniform float height = 1.7;
// Distance fade (from view_origin, the player's camera, so the shadow passes agree) and a readability
// boost that makes far villagers a little larger.
uniform vec3 view_origin = vec3(0.0, 1000.0, 0.0);
uniform float fade_start = 260.0;
uniform float fade_end = 340.0;
uniform float far_boost = 0.6;
uniform float boost_start = 22.0;
uniform float boost_end = 170.0;
uniform float rim_strength = 0.45;
uniform float wrap = 0.4;
// 1 = palette by seed, 2 = atlas tint mask, 3 = per-instance colour data, 4 = instance custom data
uniform int debug_view = 0;

varying flat vec4 v_look;
varying float v_ao;
varying vec3 v_world;
varying float v_cloud;
varying float v_fade;
varying vec3 v_dbg;

void sample_clip(int vid, vec4 c, float phase, out vec3 p, out vec3 n, out float vis) {
	float fr = fract(phase) * c.y;
	float f0 = floor(fr);
	float t = fr - f0;
	int r0 = int(c.x + f0);
	int r1 = int(c.x + mod(f0 + 1.0, c.y));
	vec4 a = texelFetch(vat, ivec2(vid, r0), 0);
	vec4 b = texelFetch(vat, ivec2(vid, r1), 0);
	p = mix(a.xyz, b.xyz, t);
	vis = min(a.w, b.w);
	n = mix(texelFetch(vat, ivec2(vid, r0 + frames_total), 0).xyz, texelFetch(vat, ivec2(vid, r1 + frames_total), 0).xyz, t);
}

void vertex() {
	int vid = int(UV2.x + 0.5);
	int slot = int(mod(UV2.y + 0.5, 8.0));
	int vload = int((UV2.y + 0.5) / 8.0);
	float cx = INSTANCE_CUSTOM.x + 0.5;
	int clip_a = int(mod(cx, 8.0));
	int clip_b = int(mod(floor(cx / 8.0), 8.0));
	float phase_b = floor(cx / 64.0) / 512.0;
	vec4 ca = clips[clip_a];
	float phase_a = (crowd_time - INSTANCE_CUSTOM.y) * INSTANCE_CUSTOM.z / max(ca.z, 0.01);
	vec3 p, n;
	float vis;
	sample_clip(vid, ca, phase_a, p, n, vis);
	float blend = clamp((crowd_time - INSTANCE_CUSTOM.w) / blend_time, 0.0, 1.0);
	if (blend < 1.0) {
		vec3 pb, nb;
		float visb;
		sample_clip(vid, clips[clip_b], phase_b, pb, nb, visb);
		float w = smoothstep(0.0, 1.0, blend);
		if (vis > 0.5 && visb > 0.5) {
			p = mix(pb, p, w);
			n = mix(nb, n, w);
		} else if (visb > 0.5) {
			// a prop only the old clip shows: it stays in the old pose until halfway
			p = pb;
			n = nb;
			vis = step(w, 0.5);
		} else if (vis > 0.5) {
			vis = step(0.5, w);
		}
	}
	// the instance's carried load (UV2.y load id) or none; flowers can be switched off per instance
	int inst_load = int(mod(COLOR.b + 0.5, 4.0));
	int flags = int((COLOR.b + 0.5) / 4.0);
	if (vload > 0 && vload != inst_load) {
		vis = 0.0;
	}
	if (slot == 6 && (flags & 1) != 0) {
		vis = 0.0;
	}
	vec3 origin = MODEL_MATRIX[3].xyz;
	float d = distance(origin, view_origin);
	v_fade = 1.0 - smoothstep(fade_start, fade_end, d);
	// stepping into a hut (flag 2) or out of it (flag 4): a short dissolve from the clip's start
	float since = clamp((crowd_time - INSTANCE_CUSTOM.w) / 0.6, 0.0, 1.0);
	if ((flags & 2) != 0) {
		v_fade = min(v_fade, 1.0 - since);
	}
	if ((flags & 4) != 0) {
		v_fade = min(v_fade, since);
	}
	float boost = 1.0 + far_boost * pow(clamp((d - boost_start) / (boost_end - boost_start), 0.0, 1.0), 0.7);
	if (vis < 0.5 || v_fade <= 0.0) {
		p = vec3(0.0);  // collapsed: nothing to rasterize
	}
	VERTEX = p * boost;
	NORMAL = dot(n, n) > 1e-8 ? normalize(n) : vec3(0.0, 1.0, 0.0);
	v_dbg = vec3(float(clip_a) / 7.0, fract(phase_a), blend);
	v_look = COLOR;
	// ground occlusion: feet and hems a little darker, plus the crook of the body
	float h = clamp(p.y / height, 0.0, 1.0);
	v_ao = mix(0.55, 1.0, smoothstep(0.0, 0.55, h));
	v_world = (MODEL_MATRIX * vec4(VERTEX, 1.0)).xyz;
	v_cloud = cloud_shadow(origin);
}

vec3 pal(int i) {
	return palette[clamp(i, 0, 15)];
}

float hash(vec2 p) {
	return fract(sin(dot(p, vec2(12.9898, 78.233))) * 43758.5453);
}

void fragment() {
	if (v_fade < 1.0) {
		// dissolve out at the edge of the view range
		if (hash(floor(FRAGCOORD.xy)) > v_fade) {
			discard;
		}
	}
	vec4 tex = texture(atlas, UV);
	vec3 col = tex.rgb;
	int v_slot = int(mod(UV2.y + 0.5, 8.0));
	float seed = v_look.a;
	int cols = int(v_look.r + 0.5);
	float skin = fract(v_look.g * 0.25) * 4.0;
	float hair_tone = floor(v_look.g * 0.25 + 0.001) / 15.0;
	float rough = 0.85;
	float spec = 0.25;
	if (v_slot >= 2 && v_slot <= 4) {
		int idx = v_slot == 2 ? (cols & 15) : (v_slot == 3 ? ((cols >> 4) & 15) : ((cols >> 8) & 15));
		vec3 dye = pal(idx);
		// keep the weave's light and shade, replace its colour (slightly uneven dye per instance)
		float lum = dot(col, vec3(0.3, 0.59, 0.11));
		vec3 dyed = dye * (lum / 0.68) * (0.94 + 0.12 * fract(seed * 7.13 + float(v_slot) * 0.37));
		col = mix(col, dyed, tex.a);
		rough = 0.92;
		spec = 0.15;
	} else if (v_slot == 0) {
		col *= skin;
		rough = 0.55;
		spec = 0.35;
	} else if (v_slot == 1) {
		col = mix(col, col * vec3(0.55, 0.45, 0.4), hair_tone);
		rough = 0.45;
		spec = 0.5;
	} else if (v_slot == 6) {
		rough = 0.7;
	}
	if (debug_view == 1) {
		col = pal(int(seed * 16.0));
	} else if (debug_view == 2) {
		col = vec3(tex.a);
	} else if (debug_view == 3) {
		col = vec3(fract(v_look.r / 16.0), fract(v_look.g * 0.25), clamp(v_look.b / 8.0, 0.0, 1.0));
	} else if (debug_view == 4) {
		col = v_dbg;
	}
	ALBEDO = col;
	ROUGHNESS = rough;
	SPECULAR = spec;
	vec3 wn = normalize((INV_VIEW_MATRIX * vec4(NORMAL, 0.0)).xyz);
	AO = v_ao;
	AO_LIGHT_AFFECT = 0.3;
	vec3 sky = sky_ambient(v_world, wn);
	EMISSION = ALBEDO * sky * v_ao;
	// a gentle rim so the little people separate from the ground (sky-coloured, warmer toward the sun)
	vec3 view_w = normalize((INV_VIEW_MATRIX * vec4(VIEW, 0.0)).xyz);
	float rim = pow(1.0 - clamp(dot(wn, view_w), 0.0, 1.0), 3.0);
	float toward_sun = clamp(dot(-view_w, sun_direction) * 0.5 + 0.5, 0.0, 1.0);
	vec3 rim_col = sky * 0.8 + sun_color.rgb * daylight(v_world) * toward_sun * 0.6;
	EMISSION += rim_col * rim * rim_strength * mix(ALBEDO, vec3(0.6), 0.5);
}

void light() {
	float shade = ATTENUATION;
	if (LIGHT_IS_DIRECTIONAL) {
		shade *= v_cloud * planet_shadow(v_world, (INV_VIEW_MATRIX * vec4(LIGHT, 0.0)).xyz);
	}
	float ndl = dot(NORMAL, LIGHT);
	float diff = clamp((ndl + wrap) / (1.0 + wrap), 0.0, 1.0);
	DIFFUSE_LIGHT += LIGHT_COLOR * diff * shade / PI;
	vec3 h = normalize(LIGHT + VIEW);
	float ndh = clamp(dot(NORMAL, h), 0.0, 1.0);
	float gloss = mix(8.0, 48.0, 1.0 - ROUGHNESS);
	SPECULAR_LIGHT += LIGHT_COLOR * pow(ndh, gloss) * SPECULAR_AMOUNT * 0.5 * clamp(ndl, 0.0, 1.0) * shade / PI;
}
