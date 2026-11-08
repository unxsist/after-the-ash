// Deer on healed land, skinned on the GPU from bone columns (art/blender/fauna/deer.py, deer_rig.py; src/fauna/fauna.gd draws them), the villagers' way: a rest vertex p moves to
// sum_k w_k * (q_k * p + translation_k), bone b's columns being 2b (translation) and 2b + 1 (rotation quaternion), row = frame.
// Mesh: UV = the coat (projected from the concept, deer_paint.py); UV2.y = 1 on the far versions (no normal map); CUSTOM0 = up to four bone columns, CUSTOM1 = their weights.
// clips[i] = (first row, frames, duration s, once): once-clips play once and hold their last frame.
// Per instance (the CPU owns the clocks, there are only a handful of deer):
//   INSTANCE_CUSTOM.x = clip A + 32 * clip B, .y = phase of A (0..1), .z = phase of B, .w = blend from B to A (0..1)
//   COLOR.r = coat (0..1), COLOR.g = per-deer seed
shader_type spatial;
render_mode cull_back, depth_draw_opaque;

#include "res://shaders/include/planet_light.gdshaderinc"

uniform sampler2D vat : filter_nearest, repeat_disable;
uniform sampler2D albedo_tex : source_color, filter_linear_mipmap_anisotropic, repeat_disable;
uniform sampler2D normal_tex : filter_linear_mipmap_anisotropic, repeat_disable;
uniform sampler2D orm_tex : filter_linear_mipmap_anisotropic, repeat_disable;
uniform vec4 clips[8];
uniform float normal_strength = 1.0;
uniform float binormal_sign = 1.0;
// The concept's golden ochre under the game's warm sun: a gain in linear colour.
uniform vec3 coat_gain = vec3(0.84, 0.98, 1.2);  // (the concept's tawny tan, not hot orange)
// Wave 2: from far the near gain's blue push turned the herd pale pink (like pigs at 55-95 m, low@11): far deer take a warm gain instead, faded in by distance (v_far).
uniform vec3 far_coat_gain = vec3(0.9, 0.86, 0.8);  // (1, 0.9, 0.75 leaned terracotta at village-far; wave 2b: 0.96, 0.9, 0.78 read tan-orange, like cattle, at low)
// Wave 2b: a red deer from far is a grey-brown back over dark legs, not one even tan: far deer darken their legs (rest height below the belly) and the top of the back.
uniform float far_leg_dark = 0.4;
uniform float far_back_dark = 0.22;
uniform float coat_sat = 0.8;  // (the pairwise critique, both orders: the render is more orange than the concept's ochre)
// How warm or grey a coat can be, from the instance's coat value (0 = a greyer, duller coat, 1 = a redder one).
uniform vec3 coat_grey = vec3(0.94, 0.96, 0.98);
// A look's own tone (the stag's sheet came out paler than the doe's; a stag is the darker animal).
uniform vec3 look_tone = vec3(1.0);
uniform vec3 coat_red = vec3(1.05, 0.98, 0.9);
// Far readability: deer are drawn a little larger and brighter from far (meters from the player's camera), as the villagers are.
uniform vec3 view_origin = vec3(0.0, 1000.0, 0.0);
uniform float far_boost = 0.42;
uniform float boost_start = 30.0;
uniform float boost_end = 170.0;
uniform float far_lift = 0.2;
uniform float far_light = 0.4;
uniform float far_sat = -0.15;  // (0.25 went terracotta from the village cameras; wave 2b: a little greyer)
uniform float far_back_lift = 0.15;  // (wave 2b: 0.15, the back reads darker) the sunlit back from far, by day (send-back round: 1.6; wave 2: 0.3, with the warm far gain the backs no longer need much)
uniform float far_sky_grey = 0.7;  // wave 2: from far, the violet dusk sky on the coat turned the herd mauve: part of the sky light is taken at its luminance
uniform vec3 night_rim = vec3(0.8, 0.88, 1.05);  // moonlit outline at night
// Wave 2: the eyes (UV2.x).
uniform vec3 eye_ball = vec3(0.014, 0.0095, 0.007);
uniform vec3 eye_lid = vec3(0.04, 0.029, 0.023);
uniform vec3 eye_sky = vec3(0.55, 0.6, 0.66);
// Fur: light wraps round the terminator, and a soft sheen at grazing angles (the short hairs catching light on the silhouette).
uniform vec3 fur_wrap = vec3(0.34, 0.27, 0.24);
uniform float sheen_strength = 0.1;
uniform float rim_strength = 0.2;
uniform float ground_bounce = 0.32;
// Painterly value range: the sun a little softer on fur and a warm fill in the shade, so the saturated coat neither bleaches in the sun nor sinks to dark red in the shade.
uniform float sun_soft = 0.72;
uniform vec3 shade_fill = vec3(0.24, 0.225, 0.205);
uniform vec3 night_fill = vec3(0.05, 0.05, 0.06);
uniform float ao_strength = 0.9;
// The shadow caster (the farthest mesh, its own material) drawn this much inside the skin on the body, so a deer doesn't speckle its own flanks with shadow where the sun grazes them.
uniform float shadow_inset = 0.0;
// From the god camera the near grass stands in front of the legs and the deer is a brown slug on the meadow. What's low on the animal (legs, a grazing muzzle) is drawn this many metres toward the camera, each vertex along its own
// view ray: nothing moves on screen, it only wins against the blades in front of it. 0 on the shadow caster (its camera is the sun).
uniform float grass_lift = 0.4;
// 1 = baked AO, 2 = normals (view space), 3 = clip phase, 4 = the painted albedo, 5 = roughness
uniform int debug_view = 0;

varying vec3 v_world;
varying float v_cloud;
varying float v_far;
varying flat float v_far_mesh;
varying float v_eye;
varying float v_rest_y;
varying flat vec2 v_look;
varying vec3 v_dbg;

vec3 qrot(vec4 q, vec3 v) {
	return v + 2.0 * cross(q.xyz, cross(q.xyz, v) + q.w * v);
}

void clip_rows(vec4 c, float phase, out int r0, out int r1, out float t) {
	float fr;
	float f0;
	if (c.w > 0.5) {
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

void skin(vec4 bones, vec4 weights, vec3 rest, vec3 rest_n, vec3 rest_t, vec3 rest_b, vec4 c, float phase, out vec3 p, out vec3 n, out vec3 tg, out vec3 bt) {
	int r0;
	int r1;
	float t;
	clip_rows(c, phase, r0, r1, t);
	p = vec3(0.0);
	n = vec3(0.0);
	tg = vec3(0.0);
	bt = vec3(0.0);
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
	}
}

void vertex() {
	v_far_mesh = UV2.y > 0.5 ? 1.0 : 0.0;
	v_eye = UV2.x;  // wave 2: 1 = the eyeball, 0.5 = its lids (near mesh only)
	float cx = INSTANCE_CUSTOM.x + 0.5;
	int clip_a = int(mod(cx, 32.0));
	int clip_b = int(mod(floor(cx / 32.0), 32.0));
	vec3 p, n, tg, bt;
	float rest_y = VERTEX.y;
	v_rest_y = rest_y;
	skin(CUSTOM0, CUSTOM1, VERTEX, NORMAL, TANGENT, BINORMAL, clips[clip_a], INSTANCE_CUSTOM.y, p, n, tg, bt);
	float blend = clamp(INSTANCE_CUSTOM.w, 0.0, 1.0);
	if (blend < 1.0) {
		vec3 pb, nb, tgb, btb;
		skin(CUSTOM0, CUSTOM1, VERTEX, NORMAL, TANGENT, BINORMAL, clips[clip_b], INSTANCE_CUSTOM.z, pb, nb, tgb, btb);
		float w = smoothstep(0.0, 1.0, blend);
		p = mix(pb, p, w);
		n = mix(nb, n, w);
		tg = mix(tgb, tg, w);
		bt = mix(btb, bt, w);
	}
	float d = distance(MODEL_MATRIX[3].xyz, view_origin);
	float boost = 1.0 + far_boost * pow(clamp((d - boost_start) / (boost_end - boost_start), 0.0, 1.0), 0.7);
	v_far = smoothstep(18.0, 80.0, d);
	VERTEX = p * boost;
	NORMAL = dot(n, n) > 1e-8 ? normalize(n) : vec3(0.0, 1.0, 0.0);
	if (shadow_inset > 0.0) {
		VERTEX -= NORMAL * shadow_inset * smoothstep(0.42, 0.72, rest_y) * (1.0 - smoothstep(1.3, 1.45, rest_y));
	}
	if (grass_lift > 0.0) {
		float low = 1.0 - smoothstep(0.3, 0.75, p.y);
		if (low > 0.0) {
			vec3 lw = (MODEL_MATRIX * vec4(VERTEX, 1.0)).xyz;
			vec3 to_cam = INV_VIEW_MATRIX[3].xyz - lw;
			float cam_d = length(to_cam);
			lw += to_cam / max(cam_d, 1e-3) * min(grass_lift * low, cam_d * 0.5);
			VERTEX = (inverse(MODEL_MATRIX) * vec4(lw, 1.0)).xyz;
		}
	}
	TANGENT = dot(tg, tg) > 1e-8 ? normalize(tg) : vec3(1.0, 0.0, 0.0);
	BINORMAL = dot(bt, bt) > 1e-8 ? normalize(bt) : vec3(0.0, 0.0, 1.0);
	v_look = COLOR.rg;
	v_dbg = vec3(float(clip_a) / 7.0, fract(INSTANCE_CUSTOM.y), blend);
	v_world = (MODEL_MATRIX * vec4(VERTEX, 1.0)).xyz;
}

void fragment() {
	vec3 col = texture(albedo_tex, UV).rgb;
	vec4 orm = texture(orm_tex, UV);
	float wet = 1.0 - smoothstep(0.35, 0.65, orm.g);  // nose, eye, horn
	// (the coat's gain leaves cream and white alone: on them it turned salmon pink)
	float pale = smoothstep(0.3, 0.55, dot(col, vec3(0.3, 0.59, 0.11)));
	col = mix(mix(mix(vec3(dot(col, vec3(0.3, 0.59, 0.11))), col, coat_sat) * mix(coat_gain, far_coat_gain, v_far), col * vec3(1.0, 0.97, 0.9), pale), col, wet);
	// every deer its own coat: a little greyer or redder, a little lighter or darker
	col *= mix(coat_grey, coat_red, v_look.r) * look_tone;
	col *= 0.94 + 0.12 * v_look.g;
	// wave 2: real eyes. A dark, wet eyeball (the iris is all but black in a deer) in a ring of bare dark lid skin.
	float ball = step(0.75, v_eye);
	float eye_k = step(0.25, v_eye);
	if (eye_k > 0.5) {
		col = mix(eye_lid, eye_ball, ball);
		wet = 1.0;
	}
	if (v_far_mesh < 0.5) {
		// (the wet nose pad and eye are smooth: the fur's baked bumps there broke the highlight into pale flecks on the nose)
		vec2 nxy = (texture(normal_tex, UV).rg * 2.0 - 1.0) * normal_strength * (1.0 - 0.8 * wet) * (1.0 - eye_k);
		float nz = sqrt(max(0.0, 1.0 - dot(nxy, nxy)));
		NORMAL = normalize(TANGENT * nxy.x + BINORMAL * binormal_sign * nxy.y + NORMAL * nz);
	}
	if (v_far > 0.0) {
		float cl = dot(col, vec3(0.3, 0.59, 0.11));
		col = max(mix(vec3(cl), col, 1.0 + far_sat * v_far), vec3(0.0));
		// (from far above a deer is a back and nothing else, about 30 pixels of it: a lighter tan reads against the grass, the dark back read as a brown stub)
		col *= 1.0 + far_light * v_far * smoothstep(0.05, 0.5, daylight(v_world));  // (by day: at dusk a lightened herd stood out of the dark grass like lanterns)
		// wave 2b: dark legs and a darker back (the top of the body, by its world normal), from far only
		vec3 wn_f = normalize((INV_VIEW_MATRIX * vec4(NORMAL, 0.0)).xyz);
		col *= 1.0 - far_leg_dark * v_far * (1.0 - smoothstep(0.38, 0.62, v_rest_y));
		col *= 1.0 - far_back_dark * v_far * smoothstep(0.35, 0.85, dot(wn_f, normalize(v_world))) * step(0.62, v_rest_y);
	}
	float ao = mix(1.0, orm.r, ao_strength);
	v_cloud = cloud_shadow(v_world);
	if (debug_view == 1) {
		col = vec3(ao);
	} else if (debug_view == 2) {
		col = NORMAL * 0.5 + 0.5;
	} else if (debug_view == 3) {
		col = v_dbg;
	} else if (debug_view == 4) {
		col = texture(albedo_tex, UV).rgb;
	} else if (debug_view == 5) {
		col = vec3(orm.g);
	}
	ALBEDO = col;
	ROUGHNESS = mix(orm.g, mix(0.42, 0.04, ball), eye_k);
	SPECULAR = mix(0.03, mix(0.16, 0.5, ball), wet);  // (wave 2: at 0.5 the bright sky mirrored in the top of the wet nose read as a pale grey fleck; the eye keeps it, as its catch light)
	AO = ao;
	AO_LIGHT_AFFECT = 0.4;
	vec3 wn = normalize((INV_VIEW_MATRIX * vec4(NORMAL, 0.0)).xyz);
	vec3 sky = sky_ambient(v_world, wn);
	float day_k = daylight(v_world);
	// Colour fades in the dark: at night the saturated coat under blue sky light stayed a warm brown, pasted onto a blue land. (Only in the sky light; the coat's colour returns with the day.)
	float coat_lum = dot(ALBEDO, vec3(0.3, 0.59, 0.11));
	vec3 night_albedo = mix(vec3(coat_lum), ALBEDO, mix(0.62, 1.0, smoothstep(0.0, 0.3, day_k)));  // (a floor of 0.28 turned the herd purple at dusk under the violet sky)
	vec3 sky_c = mix(sky, vec3(dot(sky, vec3(0.3, 0.59, 0.11))), far_sky_grey * v_far);
	EMISSION = night_albedo * sky_c * ao * (1.0 + far_lift * v_far) * mix(0.72, 1.0, smoothstep(0.0, 0.3, day_k));  // (in the dusk the herd was a shade brighter than the land it stood on)
	// warm light thrown back up from the sunlit ground under the belly and neck; a little moonlight so they stay readable at night
	float below = clamp(-dot(wn, normalize(v_world)) * 0.5 + 0.5, 0.0, 1.0);
	EMISSION += ALBEDO * mix(sun_color.rgb, vec3(dot(sun_color.rgb, vec3(0.3, 0.59, 0.11))), 0.8) * day_k * day_k * below * below * ground_bounce * mix(0.5, 1.0, ao);
	EMISSION += ALBEDO * night_fill * (1.0 - day_k);
	EMISSION += ALBEDO * shade_fill * day_k * day_k * mix(0.5, 1.0, ao) * mix(1.0, 0.0, wet);  // (squared: gone by dusk, or the herd glows orange against a violet evening)
	// the soft outline of short fur against the land
	vec3 view_w = normalize((INV_VIEW_MATRIX * vec4(VIEW, 0.0)).xyz);
	float rim = pow(1.0 - clamp(dot(wn, view_w), 0.0, 1.0), 3.0);
	EMISSION += sky * ALBEDO * rim * rim_strength * mix(0.6, 1.0, ao);
	// From the god camera (42-95 m) a deer is its back: the sunlit back lifts a little, so the herd reads as lit animals on the meadow, not brown shapes. By day only, far only.
	vec3 up_w = normalize(v_world);
	float back = smoothstep(0.2, 0.8, dot(wn, up_w)) * clamp(dot(wn, sun_direction) * 1.5, 0.0, 1.0);
	EMISSION += ALBEDO * mix(sun_color.rgb, vec3(dot(sun_color.rgb, vec3(0.3, 0.59, 0.11))), 0.7) * back * far_back_lift * v_far * smoothstep(0.1, 0.5, day_k) * v_cloud;
	// At night the outline catches the moon, faintly: a herd you see, not one you find (cool, on the edge only).
	float moon_k = clamp(dot(up_w, moon_direction) * 3.0, 0.0, 1.0);
	EMISSION += night_rim * rim * (1.0 - smoothstep(0.0, 0.25, day_k)) * mix(0.35, 1.0, moon_k) * mix(0.5, 1.0, v_far) * mix(vec3(coat_lum), ALBEDO, 0.4);
	// the eye's catch light: the bright sky above, mirrored in a wet ball (the sun alone only shines in it at one angle)
	EMISSION += eye_sky * ball * pow(max(dot(reflect(-view_w, wn), up_w), 0.0), 18.0) * mix(0.15, 1.0, day_k);
	if (debug_view != 0) {
		EMISSION = ALBEDO;
	}
}

void light() {
	float shade = debug_view != 0 ? 0.0 : ATTENUATION;
	if (LIGHT_IS_DIRECTIONAL) {
		shade *= v_cloud * planet_shadow(v_world, (INV_VIEW_MATRIX * vec4(LIGHT, 0.0)).xyz);
	}
	float ndl = dot(NORMAL, LIGHT);
	// the low sun's orange on a coat that's already warm goes hot: part of the light's colour is left out
	vec3 lc = mix(LIGHT_COLOR, vec3(dot(LIGHT_COLOR, vec3(0.3, 0.59, 0.11))), 0.8);
	float ndv = clamp(dot(NORMAL, VIEW), 0.0, 1.0);
	vec3 diff = clamp((vec3(ndl) + fur_wrap) / (1.0 + fur_wrap), 0.0, 1.0);
	diff = 1.0 - (1.0 - diff) * (1.0 - diff) * (1.0 - diff);  // the lit side stays one painted plane: small bumps near the terminator don't flash as hot stripes
	DIFFUSE_LIGHT += lc * diff * shade * sun_soft / PI;
	vec3 h = normalize(LIGHT + VIEW);
	float ndh = clamp(dot(NORMAL, h), 0.0, 1.0);
	float gloss = mix(6.0, 140.0, pow(1.0 - ROUGHNESS, 2.0));
	// only eye, nose and hoof shine: on matte fur this broad white lobe was the varnished look and the pale patches on hip and shoulder (SPECULAR_AMOUNT is the light's, it doesn't know the material)
	float shine = mix(0.012, 0.7, 1.0 - smoothstep(0.35, 0.65, ROUGHNESS));
	shine *= v_eye > 0.75 ? 1.0 : 0.3;  // (wave 2: the sun on the flat top of the wet nose was a broad grey smear; the eyeball keeps its full shine)
	SPECULAR_LIGHT += LIGHT_COLOR * pow(ndh, gloss) * SPECULAR_AMOUNT * shine * clamp(ndl, 0.0, 1.0) * shade / PI;
	// fur sheen: the hairs catch the sun at grazing angles, in their own colour
	float sheen = pow(1.0 - ndv, 3.5) * clamp(ndl * 0.5 + 0.6, 0.0, 1.0);
	SPECULAR_LIGHT += lc * sheen * sheen_strength * ALBEDO * shade / PI;
}
