// Villagers drawn from vertex animation textures (VAT), one MultiMesh per variant (see src/tribe/crowd.gd).
//
// Mesh: UV = atlas UV; UV2.x = VAT column; UV2.y = tint slot + 8 * load id + 32 * optional part (0-15)
// + 512 * rigid + 1024 * fine detail + 0.05 + 0.9 * ambient occlusion (baked at the rest pose).
// VAT: `vat` (half float) row r = frame r's object-space positions (A = visible); `vat_nrm` (RGBA8) the
// same layout holding normals * 0.5 + 0.5. clips[i] = (first row, frames, duration s, once): once-clips (lie)
// play once and hold their last frame.
// Rigid vertices (M8: head, hair, feet, beads, props) don't have a column of their own: UV2.x is their bone's
// three-texel column: (head, visible), (rotation quaternion), (rest head); the rest pose is in VERTEX / NORMAL.
//
// Per instance:
//   INSTANCE_CUSTOM.x = clip A + 32 * clip B + 1024 * floor(512 * phase of B)   (B = the clip we blend from)
//   INSTANCE_CUSTOM.y = crowd time at which clip A's phase was 0 (adjusted when the rate changes)
//   INSTANCE_CUSTOM.z = clip A playback rate
//   INSTANCE_CUSTOM.w = crowd time clip A started (the cross-fade from B runs for blend_time)
//   COLOR.r = palette index of dye A + 16 * B + 256 * C + 4096 * D + 65536 * parts 4-11 worn (one bit each)
//   COLOR.g = skin tone (multiplies the atlas skin, ~0.6..1.3) + 4 * hair tone (0..9, light to dark)
//             + 64 * weariness (0..15: thirst or hunger greys and dims them)
//   COLOR.b = carried load (0 none, 1 basket, 2 jar, 3 wood) + 4 * flags: 1 = no flowers,
//             2 = dissolving away since clip A started, 4 = dissolving in since clip A started,
//             8 / 16 / 32 = optional part 1 / 2 / 3 left off, 64 / 128 / 256 / 512 = dye A / B / C / D
//             uses the atlas's second pattern set
//             + 4096 * fade (0..255: passing away, the body dissolves into light)
//   COLOR.a = random seed 0..1 + glow (0..63: the warm glow before the fade, or a birth / arrival shimmer)
shader_type spatial;
render_mode cull_back, depth_draw_opaque;

#include "res://shaders/include/planet_light.gdshaderinc"

uniform sampler2D vat : filter_nearest, repeat_disable;
uniform sampler2D vat_nrm : filter_nearest, repeat_disable;
uniform sampler2D atlas : source_color, filter_linear_mipmap_anisotropic, repeat_disable;
uniform int frames_total = 1;
uniform vec4 clips[32];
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
// Fine detail (fingers, beads, earrings) collapses beyond this distance from the player's camera (M8).
uniform float detail_far = 55.0;
// Everyone has their own build: a little slimmer or stouter, from the seed (M8).
uniform float girth_var = 0.06;
// Hems move a little in the wind, whatever the clip does (M8; meters).
uniform float hem_sway = 0.012;
uniform float rim_strength = 0.45;
uniform float ground_bounce = 0.13;
uniform vec3 night_fill = vec3(0.07, 0.065, 0.078);
// Far villagers get a little extra ambient light so they read against the ground from the village views.
uniform float far_lift = 0.35;
uniform float lift_start = 18.0;
uniform float lift_end = 80.0;
// ... and their cloth gets a little more colour and light, so they don't melt into the ground (M8).
uniform float far_sat = 0.45;
uniform float far_bright = 0.16;
// Skin lets light wrap round into the shadow side, warm (cheap subsurface scattering).
uniform vec3 skin_wrap = vec3(0.6, 0.4, 0.32);
uniform float cloth_wrap = 0.35;
uniform float sheen_strength = 0.55;
// Lights behind a villager (the fire seen past the dancers) rim its silhouette.
uniform float back_rim = 0.8;
// Strong nearby lights (the village fire) are compressed above a knee so clothes keep their colours
// instead of burning out to orange-white (point and spot lights only; moderate light passes unchanged).
uniform float local_light_knee = 1.4;
uniform float local_light_soft = 0.6;
uniform float vertex_ao_strength = 0.85;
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
// 1 = palette by seed, 2 = atlas tint mask, 3 = per-instance colour data, 4 = instance custom data,
// 5 = baked ambient occlusion, 6 = material slots
uniform int debug_view = 0;

varying flat vec4 v_look;
varying flat int v_slot;
varying float v_ao;
varying vec3 v_world;
varying float v_cloud;
varying float v_fade;
varying float v_far;
varying vec3 v_dbg;
varying vec3 v_obj;
varying flat vec3 v_fx;  // weariness, fade, glow (0..1)

vec3 qrot(vec4 q, vec3 v) {
	return v + 2.0 * cross(q.xyz, cross(q.xyz, v) + q.w * v);
}

void sample_clip(int vid, bool rigid, vec3 rest, vec3 rest_n, vec4 c, float phase, out vec3 p, out vec3 n, out float vis) {
	float fr;
	float f0;
	int r1;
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
	float t = fr - f0;
	int r0 = int(c.x + f0);
	vec4 a = texelFetch(vat, ivec2(vid, r0), 0);
	vec4 b = texelFetch(vat, ivec2(vid, r1), 0);
	vis = min(a.w, b.w);
	if (rigid) {
		vec4 qa = texelFetch(vat, ivec2(vid + 1, r0), 0);
		vec4 qb = texelFetch(vat, ivec2(vid + 1, r1), 0);
		vec4 q = normalize(mix(qa, dot(qa, qb) < 0.0 ? -qb : qb, t));
		p = qrot(q, rest - texelFetch(vat, ivec2(vid + 2, 0), 0).xyz) + mix(a.xyz, b.xyz, t);
		n = qrot(q, rest_n);
		return;
	}
	p = mix(a.xyz, b.xyz, t);
	n = mix(texelFetch(vat_nrm, ivec2(vid, r0), 0).xyz, texelFetch(vat_nrm, ivec2(vid, r1), 0).xyz, t) * 2.0 - 1.0;
}

void vertex() {
	int vid = int(UV2.x + 0.5);
	float code = floor(UV2.y);
	float baked_ao = clamp((UV2.y - code - 0.05) / 0.9, 0.0, 1.0);
	int slot = int(mod(code, 8.0));
	int vload = int(mod(floor(code / 8.0), 4.0));
	int vpart = int(mod(floor(code / 32.0), 16.0));
	bool rigid = mod(floor(code / 512.0), 2.0) > 0.5;
	bool fine = code >= 1024.0;
	float cx = INSTANCE_CUSTOM.x + 0.5;
	int clip_a = int(mod(cx, 32.0));
	int clip_b = int(mod(floor(cx / 32.0), 32.0));
	float phase_b = floor(cx / 1024.0) / 512.0;
	vec4 ca = clips[clip_a];
	float phase_a = (crowd_time - INSTANCE_CUSTOM.y) * INSTANCE_CUSTOM.z / max(ca.z, 0.01);
	vec3 p, n;
	float vis;
	sample_clip(vid, rigid, VERTEX, NORMAL, ca, phase_a, p, n, vis);
	float blend = clamp((crowd_time - INSTANCE_CUSTOM.w) / blend_time, 0.0, 1.0);
	if (blend < 1.0) {
		vec3 pb, nb;
		float visb;
		sample_clip(vid, rigid, VERTEX, NORMAL, clips[clip_b], phase_b, pb, nb, visb);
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
	// the instance's carried load (UV2.y load id) or none; flowers and optional garments per instance
	int inst_load = int(mod(COLOR.b + 0.5, 4.0));
	int flags = int(mod(floor((COLOR.b + 0.5) / 4.0), 1024.0));
	v_fx = vec3(floor((COLOR.g + 0.001) / 64.0) / 15.0, floor((COLOR.b + 0.5) / 4096.0) / 255.0,
		floor(COLOR.a + 0.0001) / 63.0);
	if (vload > 0 && vload != inst_load) {
		vis = 0.0;
	}
	if (slot == 6 && (flags & 1) != 0) {
		vis = 0.0;
	}
	if (vpart > 0 && vpart < 4 && (flags & (4 << vpart)) != 0) {
		vis = 0.0;
	}
	// parts 4-11: worn only when the look's upper bits say so
	if (vpart >= 4 && ((int(COLOR.r + 0.5) >> (12 + vpart)) & 1) == 0) {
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
	if ((slot >= 2 && slot <= 4) || slot == 7) {
		float hem = max(1.0 - clamp(p.y / height, 0.0, 1.0) * 1.7, 0.0);
		float ph = fract(COLOR.a) * 40.0;
		p.xz += hem * hem * hem_sway * vec2(sin(crowd_time * 1.7 + ph + p.y * 6.0), cos(crowd_time * 1.3 + ph * 0.4 + p.x * 9.0));
	}
	v_obj = p;
	VERTEX = p * boost;
	VERTEX.xz *= 1.0 + girth_var * (fract(COLOR.a * 17.31) * 2.0 - 1.0);
	NORMAL = dot(n, n) > 1e-8 ? normalize(n) : vec3(0.0, 1.0, 0.0);
	v_dbg = vec3(float(clip_a) / 15.0, fract(phase_a), blend);
	v_look = COLOR;
	v_slot = slot;
	// second pattern set: the same garment rect, half an atlas to the right
	if ((slot >= 2 && slot <= 4) || slot == 7) {
		int dye_i = slot == 7 ? 3 : slot - 2;
		if ((flags & (64 << dye_i)) != 0 && UV.x < 0.5 && UV.y < 0.5) {
			UV.x += 0.5;
		}
	}
	// ground occlusion (feet and hems darker) times the baked occlusion (armpits, under hair and hems)
	float h = clamp(p.y / height, 0.0, 1.0);
	v_ao = mix(0.55, 1.0, smoothstep(0.0, 0.55, h)) * mix(1.0, baked_ao, vertex_ao_strength);
	if (debug_view == 5) {
		v_dbg = vec3(baked_ao);
	}
	v_world = (MODEL_MATRIX * vec4(VERTEX, 1.0)).xyz;
	v_cloud = cloud_shadow(origin);
}

vec3 pal(int i) {
	return palette[clamp(i, 0, 15)];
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
		float n = vnoise3(v_obj * dissolve_scale) * 0.7 + vnoise3(v_obj * dissolve_scale * 3.1 + 7.0) * 0.3;
		float thr = v_fx.y * (1.0 + edge_width * 2.0) - edge_width;
		if (n < thr) {
			discard;
		}
		edge = 1.0 - smoothstep(thr, thr + edge_width, n);
	}
	vec4 tex = texture(atlas, UV);
	vec3 col = tex.rgb;
	float seed = fract(v_look.a);
	int cols = int(v_look.r + 0.5);
	float skin = fract(v_look.g * 0.25) * 4.0;
	float hair_tone = floor(mod(v_look.g, 64.0) * 0.25 + 0.001) / 15.0;
	float rough = 0.85;
	float spec = 0.25;
	if ((v_slot >= 2 && v_slot <= 4) || v_slot == 7) {
		int dye_i = v_slot == 7 ? 3 : v_slot - 2;
		int idx = (cols >> (4 * dye_i)) & 15;
		vec3 dye = pal(idx);
		// keep the weave's light and shade, replace its colour (slightly uneven dye per instance)
		float lum = dot(col, vec3(0.3, 0.59, 0.11));
		vec3 dyed = dye * (lum / 0.68) * (0.94 + 0.12 * fract(seed * 7.13 + float(v_slot) * 0.37));
		col = mix(col, dyed, tex.a);
		rough = 0.92;
		spec = 0.15;
	} else if (v_slot == 0) {
		// the atlas alpha marks skin (face paint, eyes and lips keep their colours)
		col = mix(col, col * skin, tex.a);
		rough = 0.55;
		spec = 0.32;
	} else if (v_slot == 1) {
		// tone: as painted .. deep and warm; a few people have sun-bleached, auburn hair (M8)
		col = mix(col, col * vec3(0.55, 0.45, 0.4), hair_tone);
		float hair_lum = dot(col, vec3(0.3, 0.59, 0.11));
		col = mix(col, col * vec3(1.45, 1.05, 0.72), smoothstep(0.7, 1.0, fract(seed * 5.37)) * (1.0 - smoothstep(0.2, 0.45, hair_lum)));
		rough = 0.68;
		spec = 0.2;
	} else if (v_slot == 6) {
		rough = 0.7;
	}
	if (((v_slot >= 2 && v_slot <= 4) || v_slot == 7) && v_far > 0.0) {
		float cl = dot(col, vec3(0.3, 0.59, 0.11));
		col = max(mix(vec3(cl), col, 1.0 + far_sat * v_far), vec3(0.0)) * (1.0 + far_bright * v_far);
	}
	float weary = v_fx.x;
	if (weary > 0.0) {
		// tired: the colours drain toward an ashen grey, a little darker
		float l = dot(col, vec3(0.3, 0.59, 0.11));
		col = mix(col, vec3(l) * vec3(0.95, 0.95, 1.0), weary_desat * weary) * (1.0 - weary_dim * weary);
	}
	if (debug_view == 1) {
		col = pal(int(seed * 16.0));
	} else if (debug_view == 2) {
		col = vec3(tex.a);
	} else if (debug_view == 3) {
		col = vec3(fract(v_look.r / 16.0), fract(v_look.g * 0.25), clamp(v_look.b / 64.0, 0.0, 1.0));
	} else if (debug_view == 4 || debug_view == 5) {
		col = v_dbg;
	} else if (debug_view == 6) {
		col = vec3(float(v_slot & 1), float((v_slot >> 1) & 1), float((v_slot >> 2) & 1)) * 0.8 + 0.1;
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
	vec3 diff;
	if (v_slot == 0) {
		// skin: per-channel wrap, red light reaching furthest round the terminator
		diff = clamp((vec3(ndl) + skin_wrap) / (1.0 + skin_wrap), 0.0, 1.0);
	} else {
		float w = (v_slot == 1 || v_slot == 5) ? 0.15 : cloth_wrap;
		diff = vec3(clamp((ndl + w) / (1.0 + w), 0.0, 1.0));
	}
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
	if ((v_slot >= 2 && v_slot <= 4) || v_slot == 7) {
		// cloth sheen: woven fibres catch light at grazing angles, tinted by the dye
		float sheen = pow(1.0 - ndv, 4.0) * clamp(ndl * 0.5 + 0.5, 0.0, 1.0);
		SPECULAR_LIGHT += lc * sheen * sheen_strength * mix(ALBEDO, vec3(1.0), 0.35) * shade / PI;
	} else if (v_slot == 1) {
		// hair: a broad soft highlight band
		float band = pow(clamp(1.0 - abs(dot(NORMAL, h) - 0.75) * 3.0, 0.0, 1.0), 2.0);
		SPECULAR_LIGHT += lc * band * 0.12 * clamp(ndl + 0.2, 0.0, 1.0) * shade / PI;
	}
}
