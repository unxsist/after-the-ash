// Villagers (Meshy models since 2026-11-07) skinned on the GPU from bone columns, one MultiMesh per variant and
// distance band (see src/tribe/crowd.gd and art/blender/villagers/meshy_villager.py).
//
// Mesh: UV = texture UV (the model's own for the body, the villager atlas for props); UV2.y = tint slot + 8 * load
// id + 32 * optional part (0-15) + 1024 * fine detail + 2048 * model texture + 4096 * far version (smooth normals, no
// normal map) + 0.05 + 0.9 * ambient occlusion (baked at the rest pose); CUSTOM0 = up to four bone columns, CUSTOM1 = their weights.
// VAT (`vat`, RGBA32F): bone b owns columns 2b (translation, visible) and 2b + 1 (rotation quaternion); row r = frame r.
// clips[i] = (first row, frames, duration s, once): once-clips (lie) play once and hold their last frame. A rest vertex
// p moves to  sum_k w_k * (q_k * p + translation_k).
// Textures: `albedo` is an array of colour layers (the model's own, then garments recoloured); `normal_tex` holds the
// tangent-space normal (OpenGL convention) and in alpha the material class (1 skin, 0.5 hair, 0 cloth).
//
// Per instance:
//   INSTANCE_CUSTOM.x = clip A + 32 * clip B + 1024 * floor(512 * phase of B)   (B = the clip we blend from)
//   INSTANCE_CUSTOM.y = crowd time at which clip A's phase was 0 (adjusted when the rate changes)
//   INSTANCE_CUSTOM.z = clip A playback rate
//   INSTANCE_CUSTOM.w = crowd time clip A started (the cross-fade from B runs for blend_time)
//   COLOR.r = colour layer
//   COLOR.g = skin tone (~0.85..1.25) + 4 * hair tone (0..9, as painted .. darker) + 64 * weariness (0..15)
//   COLOR.b = carried load (0 none, 1 basket, 2 jar, 3 wood) + 4 * flags: 2 = dissolving away since clip A started,
//             4 = dissolving in since clip A started  + 4096 * fade (0..255: passing away, the body dissolves into light)
//   COLOR.a = random seed 0..1 + glow (0..63: the warm glow before the fade, or a birth / arrival shimmer)
shader_type spatial;
render_mode cull_back, depth_draw_opaque;

#include "res://shaders/include/planet_light.gdshaderinc"

uniform sampler2D vat : filter_nearest, repeat_disable;
uniform sampler2DArray albedo : source_color, filter_linear_mipmap_anisotropic, repeat_disable;
uniform sampler2D normal_tex : filter_linear_mipmap_anisotropic, repeat_disable;
uniform sampler2D atlas : source_color, filter_linear_mipmap_anisotropic, repeat_disable;
uniform float normal_strength = 1.0;
uniform float binormal_sign = 1.0;
uniform int frames_total = 1;
uniform vec4 clips[32];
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
// Fine detail collapses beyond this distance from the player's camera (M8).
uniform float detail_far = 55.0;
// Everyone has their own build: a little slimmer or stouter, from the seed (M8).
uniform float girth_var = 0.05;
uniform float height_var = 0.0;
// Cloth that would sink into the ground (kneeling in a long robe) folds out on it instead (meters above the origin).
uniform float ground_y = 0.015;
uniform float rim_strength = 0.4;
uniform float ground_bounce = 0.13;
uniform vec3 night_fill = vec3(0.07, 0.065, 0.078);
// Far villagers get a little extra ambient light so they read against the ground from the village views.
uniform float far_lift = 0.3;
uniform float lift_start = 18.0;
uniform float lift_end = 80.0;
// ... and their clothes a little more colour and light, so they don't melt into the ground (M8).
uniform float far_sat = 0.35;
uniform float far_bright = 0.12;
// Skin lets light wrap round into the shadow side, warm (cheap subsurface scattering).
uniform vec3 skin_wrap = vec3(0.55, 0.36, 0.28);
uniform float cloth_wrap = 0.3;
uniform float sheen_strength = 0.4;
// Lights behind a villager (the fire seen past the dancers) rim its silhouette.
uniform float back_rim = 0.8;
// Strong nearby lights (the village fire) are compressed above a knee so clothes keep their colours
// instead of burning out to orange-white (point and spot lights only; moderate light passes unchanged).
uniform float local_light_knee = 1.4;
uniform float local_light_soft = 0.6;
uniform float vertex_ao_strength = 0.75;
// Passing away (Crowd.fade_away) and arrivals (Crowd.appear_glow): a warm glow, then a dissolve with a bright edge.
uniform vec3 glow_color : source_color = vec3(1.0, 0.82, 0.56);
uniform float glow_energy = 1.5;
uniform float rim_glow = 2.4;
uniform vec3 edge_color : source_color = vec3(1.0, 0.86, 0.62);
uniform float edge_energy = 5.0;
uniform float edge_width = 0.07;
uniform float dissolve_scale = 7.0;
// Weariness (Crowd.set_weary): desaturated, a little grey and dim, less rim light.
uniform float weary_desat = 0.55;
uniform float weary_dim = 0.22;
// 1 = layer by instance, 2 = material class, 3 = per-instance colour data, 4 = instance custom data,
// 5 = baked ambient occlusion, 6 = normals (view space)
uniform int debug_view = 0;

varying flat vec4 v_look;
varying flat int v_slot;
varying flat float v_model;
varying flat float v_far_mesh;
varying float v_ao;
varying vec3 v_world;
varying float v_cloud;
varying float v_fade;
varying float v_far;
varying vec3 v_dbg;
varying vec3 v_obj;
varying flat vec3 v_fx;  // weariness, fade, glow (0..1)
varying float v_skin;  // set in fragment: how much of this texel is skin (light())

vec3 qrot(vec4 q, vec3 v) {
	return v + 2.0 * cross(q.xyz, cross(q.xyz, v) + q.w * v);
}

// The two VAT rows a clip's phase falls between, and how far between.
void clip_rows(vec4 c, float phase, out int r0, out int r1, out float t) {
	float fr;
	float f0;
	if (c.w > 0.5) {
		// once: frame 0 .. last over the duration, then hold the last
		fr = clamp(phase, 0.0, 1.0) * (c.y - 1.0);
		f0 = min(floor(fr), c.y - 2.0);
		r1 = int(c.x + f0 + 1.0);
	} else {
		fr = fract(phase) * c.y;
		f0 = floor(fr);
		r1 = int(c.x + mod(f0 + 1.0, c.y));
	}
	t = fr - f0;
	r0 = int(c.x + f0);
}

void skin(vec4 bones, vec4 weights, vec3 rest, vec3 rest_n, vec3 rest_t, vec3 rest_b, vec4 c, float phase, out vec3 p,
		out vec3 n, out vec3 tg, out vec3 bt, out float vis) {
	int r0;
	int r1;
	float t;
	clip_rows(c, phase, r0, r1, t);
	p = vec3(0.0);
	n = vec3(0.0);
	tg = vec3(0.0);
	bt = vec3(0.0);
	vis = 1.0;
	for (int k = 0; k < 4; k++) {
		float w = weights[k];
		if (w <= 0.0) {
			continue;
		}
		int col = int(bones[k] + 0.5);
		vec4 ha = texelFetch(vat, ivec2(col, r0), 0);
		vec4 hb = texelFetch(vat, ivec2(col, r1), 0);
		vec4 qa = texelFetch(vat, ivec2(col + 1, r0), 0);
		vec4 qb = texelFetch(vat, ivec2(col + 1, r1), 0);
		vec4 q = normalize(mix(qa, dot(qa, qb) < 0.0 ? -qb : qb, t));
		p += w * (qrot(q, rest) + mix(ha.xyz, hb.xyz, t));
		n += w * qrot(q, rest_n);
		tg += w * qrot(q, rest_t);
		bt += w * qrot(q, rest_b);
		if (k == 0) {
			vis = min(ha.w, hb.w);
		}
	}
}

void vertex() {
	float code = floor(UV2.y);
	float baked_ao = clamp((UV2.y - code - 0.05) / 0.9, 0.0, 1.0);
	int slot = int(mod(code, 8.0));
	int vload = int(mod(floor(code / 8.0), 4.0));
	bool fine = mod(floor(code / 1024.0), 2.0) > 0.5;
	bool model_tex = mod(floor(code / 2048.0), 2.0) > 0.5;
	v_far_mesh = code >= 4096.0 ? 1.0 : 0.0;
	float cx = INSTANCE_CUSTOM.x + 0.5;
	int clip_a = int(mod(cx, 32.0));
	int clip_b = int(mod(floor(cx / 32.0), 32.0));
	float phase_b = floor(cx / 1024.0) / 512.0;
	vec4 ca = clips[clip_a];
	float phase_a = (crowd_time - INSTANCE_CUSTOM.y) * INSTANCE_CUSTOM.z / max(ca.z, 0.01);
	vec3 p, n, tg, bt;
	float vis;
	skin(CUSTOM0, CUSTOM1, VERTEX, NORMAL, TANGENT, BINORMAL, ca, phase_a, p, n, tg, bt, vis);
	float blend = clamp((crowd_time - INSTANCE_CUSTOM.w) / blend_time, 0.0, 1.0);
	if (blend < 1.0) {
		vec3 pb, nb, tgb, btb;
		float visb;
		skin(CUSTOM0, CUSTOM1, VERTEX, NORMAL, TANGENT, BINORMAL, clips[clip_b], phase_b, pb, nb, tgb, btb, visb);
		float w = smoothstep(0.0, 1.0, blend);
		if (vis > 0.5 && visb > 0.5) {
			p = mix(pb, p, w);
			n = mix(nb, n, w);
			tg = mix(tgb, tg, w);
			bt = mix(btb, bt, w);
		} else if (visb > 0.5) {
			// a prop only the old clip shows: it stays in the old pose until halfway
			p = pb;
			n = nb;
			tg = tgb;
			bt = btb;
			vis = step(w, 0.5);
		} else if (vis > 0.5) {
			vis = step(0.5, w);
		}
	}
	if (model_tex && p.y < ground_y) {
		// a robe or skirt under a kneeling body folds out on the ground instead of sinking into it
		float under = ground_y - p.y;
		p.y = ground_y + under * 0.06;
		vec2 out_dir = length(p.xz) > 1e-4 ? normalize(p.xz) : vec2(0.0, 1.0);
		p.xz += out_dir * under * 0.3;
	}
	// the instance's carried load (UV2.y load id) or none
	int inst_load = int(mod(COLOR.b + 0.5, 4.0));
	int flags = int(mod(floor((COLOR.b + 0.5) / 4.0), 1024.0));
	v_fx = vec3(floor((COLOR.g + 0.001) / 64.0) / 15.0, floor((COLOR.b + 0.5) / 4096.0) / 255.0,
		floor(COLOR.a + 0.0001) / 63.0);
	if (vload > 0 && vload != inst_load) {
		vis = 0.0;
	}
	vec3 origin = MODEL_MATRIX[3].xyz;
	float d = distance(origin, view_origin);
	if (fine && d > detail_far) {
		vis = 0.0;
	}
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
	v_far = smoothstep(lift_start, lift_end, d);
	if (vis < 0.5 || v_fade <= 0.0) {
		p = vec3(0.0);  // collapsed: nothing to rasterize
	}
	v_obj = p;
	VERTEX = p * boost;
	float seed = fract(COLOR.a);
	VERTEX.xz *= 1.0 + girth_var * (fract(seed * 17.31) * 2.0 - 1.0);
	VERTEX.y *= 1.0 + height_var * (fract(seed * 7.77) * 2.0 - 1.0);
	NORMAL = dot(n, n) > 1e-8 ? normalize(n) : vec3(0.0, 1.0, 0.0);
	TANGENT = dot(tg, tg) > 1e-8 ? normalize(tg) : vec3(1.0, 0.0, 0.0);
	BINORMAL = dot(bt, bt) > 1e-8 ? normalize(bt) : vec3(0.0, 0.0, 1.0);
	v_dbg = vec3(float(clip_a) / 15.0, fract(phase_a), blend);
	v_look = COLOR;
	v_slot = slot;
	v_model = model_tex ? 1.0 : 0.0;
	// ground occlusion (feet and hems darker) times the baked occlusion (armpits, under hair and hems)
	float h = clamp(p.y / height, 0.0, 1.0);
	v_ao = mix(0.6, 1.0, smoothstep(0.0, 0.5, h)) * mix(1.0, baked_ao, vertex_ao_strength);
	if (debug_view == 5) {
		v_dbg = vec3(baked_ao);
	}
	v_world = (MODEL_MATRIX * vec4(VERTEX, 1.0)).xyz;
}

float hash(vec2 p) {
	return fract(sin(dot(p, vec2(12.9898, 78.233))) * 43758.5453);
}

float hash3(vec3 p) {
	vec3 q = fract(p * vec3(0.1031, 0.1030, 0.0973));
	q += dot(q, q.yxz + 33.33);
	return fract((q.x + q.y) * q.z);
}

float vnoise3(vec3 p) {
	vec3 i = floor(p);
	vec3 f = fract(p);
	f = f * f * (3.0 - 2.0 * f);
	return mix(mix(mix(hash3(i), hash3(i + vec3(1, 0, 0)), f.x), mix(hash3(i + vec3(0, 1, 0)), hash3(i + vec3(1, 1, 0)), f.x), f.y),
		mix(mix(hash3(i + vec3(0, 0, 1)), hash3(i + vec3(1, 0, 1)), f.x), mix(hash3(i + vec3(0, 1, 1)), hash3(i + vec3(1, 1, 1)), f.x), f.y), f.z);
}

void fragment() {
	if (v_fade < 1.0) {
		// dissolve out at the edge of the view range
		if (hash(floor(FRAGCOORD.xy)) > v_fade) {
			discard;
		}
	}
	// passing away: the body breaks up into light (noise in the clip's space, so the pattern stays on the body)
	float edge = 0.0;
	if (v_fx.y > 0.0) {
		float nz = vnoise3(v_obj * dissolve_scale) * 0.7 + vnoise3(v_obj * dissolve_scale * 3.1 + 7.0) * 0.3;
		float thr = v_fx.y * (1.0 + edge_width * 2.0) - edge_width;
		if (nz < thr) {
			discard;
		}
		edge = 1.0 - smoothstep(thr, thr + edge_width, nz);
	}
	float seed = fract(v_look.a);
	vec3 col;
	float rough = 0.85;
	float spec = 0.25;
	float skin_k = 0.0;
	float hair_k = 0.0;
	if (v_model > 0.5) {
		col = texture(albedo, vec3(UV, v_look.r)).rgb;
		vec4 nm = texture(normal_tex, UV);
		skin_k = smoothstep(0.7, 0.95, nm.a);
		hair_k = 1.0 - smoothstep(0.15, 0.4, abs(nm.a - 0.5));
		// per-person skin and hair tones, kept subtle on painted skin
		float tone = fract(v_look.g * 0.25) * 4.0;
		col *= mix(1.0, clamp(mix(1.0, tone, 0.45), 0.85, 1.15), skin_k);
		float hair_tone = floor(mod(v_look.g, 64.0) * 0.25 + 0.001) / 15.0;
		col = mix(col, col * vec3(0.6, 0.52, 0.48), hair_tone * hair_k);
		// the normal map (Meshy's, OpenGL convention) in the skinned tangent frame, as Godot's NORMAL_MAP would apply it,
		// but here so the ambient and rim terms below use it too: Meshy's mesh is flat-shaded (its normals are the
		// faces'), the map carries all the smoothness. The far version has smooth normals of its own and no map.
		if (v_far_mesh < 0.5) {
			vec2 nxy = (nm.rg * 2.0 - 1.0) * normal_strength;
			float nz = sqrt(max(0.0, 1.0 - dot(nxy, nxy)));
			NORMAL = normalize(TANGENT * nxy.x + BINORMAL * binormal_sign * nxy.y + NORMAL * nz);
		}
		rough = mix(mix(0.9, 0.62, hair_k), 0.55, skin_k);
		spec = mix(mix(0.12, 0.22, hair_k), 0.3, skin_k);
	} else {
		col = texture(atlas, UV).rgb;
		rough = v_slot == 6 ? 0.7 : 0.8;
		spec = 0.2;
	}
	v_skin = skin_k;
	// (per pixel, not per vertex: the vertex stage runs for every pass and every shadow cascade)
	v_cloud = cloud_shadow(v_world);
	if (v_far > 0.0) {
		float cl = dot(col, vec3(0.3, 0.59, 0.11));
		float cloth = 1.0 - skin_k;
		col = max(mix(vec3(cl), col, 1.0 + far_sat * v_far * cloth), vec3(0.0)) * (1.0 + far_bright * v_far * cloth);
	}
	float weary = v_fx.x;
	if (weary > 0.0) {
		// tired: the colours drain toward an ashen grey, a little darker
		float l = dot(col, vec3(0.3, 0.59, 0.11));
		col = mix(col, vec3(l) * vec3(0.95, 0.95, 1.0), weary_desat * weary) * (1.0 - weary_dim * weary);
	}
	if (debug_view == 1) {
		col = vec3(fract(v_look.r * 0.37), fract(v_look.r * 0.61), fract(v_look.r * 0.83));
	} else if (debug_view == 2) {
		col = vec3(skin_k, hair_k, 1.0 - skin_k - hair_k);
	} else if (debug_view == 3) {
		col = vec3(fract(v_look.r / 16.0), fract(v_look.g * 0.25), clamp(v_look.b / 64.0, 0.0, 1.0));
	} else if (debug_view == 4 || debug_view == 5) {
		col = v_dbg;
	} else if (debug_view == 6) {
		col = NORMAL * 0.5 + 0.5;
	}
	ALBEDO = col;
	ROUGHNESS = rough;
	SPECULAR = spec;
	vec3 wn = normalize((INV_VIEW_MATRIX * vec4(NORMAL, 0.0)).xyz);
	AO = v_ao;
	AO_LIGHT_AFFECT = 0.35;
	vec3 sky = sky_ambient(v_world, wn);
	EMISSION = ALBEDO * sky * v_ao * (1.0 + far_lift * v_far);
	// warm sunlight thrown back up from the sunlit ground under chins and hems, and a little moonlight at night so the
	// people stay readable from the god's view (M8)
	float below = clamp(-dot(wn, normalize(v_world)) * 0.5 + 0.5, 0.0, 1.0);
	float day_k = daylight(v_world);
	EMISSION += ALBEDO * sun_color.rgb * day_k * below * below * ground_bounce * mix(0.5, 1.0, v_ao);
	EMISSION += ALBEDO * night_fill * (1.0 - day_k);
	// a gentle rim so the little people separate from the ground (sky-coloured, warmer toward the sun)
	vec3 view_w = normalize((INV_VIEW_MATRIX * vec4(VIEW, 0.0)).xyz);
	float rim = pow(1.0 - clamp(dot(wn, view_w), 0.0, 1.0), 3.0);
	float toward_sun = clamp(dot(-view_w, sun_direction) * 0.5 + 0.5, 0.0, 1.0);
	vec3 rim_col = sky * 0.8 + sun_color.rgb * daylight(v_world) * toward_sun * 0.6;
	EMISSION += rim_col * rim * rim_strength * mix(ALBEDO, vec3(0.6), 0.5) * mix(0.6, 1.0, v_ao) * (1.0 - 0.5 * weary);
	float glow = max(v_fx.z, edge);
	if (glow > 0.0) {
		// lit from within: the body keeps its own colours, warmed and brightened, with a soft gold halo at the
		// silhouette; then the bright edge where it breaks up into light
		float g = v_fx.z;
		vec3 own = mix(ALBEDO, vec3(dot(ALBEDO, vec3(0.3, 0.59, 0.11))), 0.3) * glow_color;
		ALBEDO = mix(ALBEDO, ALBEDO * glow_color, 0.5 * g);
		EMISSION += own * glow_energy * g + glow_color * rim_glow * pow(rim, 1.5) * g
			+ edge_color * edge_energy * edge * edge;
	}
	if (debug_view != 0) {
		EMISSION = ALBEDO;
	}
}

void light() {
	// debug views are unlit (EMISSION = ALBEDO)
	float shade = debug_view != 0 ? 0.0 : ATTENUATION;
	if (LIGHT_IS_DIRECTIONAL) {
		shade *= v_cloud * planet_shadow(v_world, (INV_VIEW_MATRIX * vec4(LIGHT, 0.0)).xyz);
	}
	float ndl = dot(NORMAL, LIGHT);
	float ndv = clamp(dot(NORMAL, VIEW), 0.0, 1.0);
	// skin: per-channel wrap, red light reaching furthest round the terminator; cloth a little wrap
	vec3 diff_skin = clamp((vec3(ndl) + skin_wrap) / (1.0 + skin_wrap), 0.0, 1.0);
	vec3 diff_cloth = vec3(clamp((ndl + cloth_wrap) / (1.0 + cloth_wrap), 0.0, 1.0));
	vec3 diff = mix(diff_cloth, diff_skin, v_skin);
	// lights behind the villager rim its outline (the fire beyond a ring of dancers)
	float back = clamp(dot(LIGHT, -VIEW), 0.0, 1.0);
	float rim = pow(1.0 - ndv, 3.0) * back * back_rim * (LIGHT_IS_DIRECTIONAL ? 0.35 : 1.0);
	vec3 lc = LIGHT_COLOR;
	if (!LIGHT_IS_DIRECTIONAL) {
		vec3 l = lc * shade;
		float m = max(max(l.r, l.g), l.b);
		if (m > local_light_knee) {
			float over = m - local_light_knee;
			lc *= (local_light_knee + over / (1.0 + over * local_light_soft)) / m;
		}
	}
	DIFFUSE_LIGHT += lc * (diff + rim) * shade / PI;
	vec3 h = normalize(LIGHT + VIEW);
	float ndh = clamp(dot(NORMAL, h), 0.0, 1.0);
	float gloss = mix(8.0, 48.0, 1.0 - ROUGHNESS);
	SPECULAR_LIGHT += lc * pow(ndh, gloss) * SPECULAR_AMOUNT * 0.5 * clamp(ndl, 0.0, 1.0) * shade / PI;
	// cloth sheen: woven fibres catch light at grazing angles, tinted by the dye
	float sheen = pow(1.0 - ndv, 4.0) * clamp(ndl * 0.5 + 0.5, 0.0, 1.0) * (1.0 - v_skin);
	SPECULAR_LIGHT += lc * sheen * sheen_strength * mix(ALBEDO, vec3(1.0), 0.35) * shade / PI;
}
