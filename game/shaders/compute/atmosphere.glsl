#[versions]

transmittance = "#define MODE_TRANSMITTANCE";
clouds = "#define MODE_CLOUDS";
cloud_resolve = "#define MODE_CLOUD_RESOLVE";
composite = "#define MODE_COMPOSITE";

#[compute]
#version 450

#VERSION_DEFINES

// Atmosphere + volumetric clouds, applied to the rendered frame (AtmosphereEffect, post-transparent).
// Three passes (M7 light):
//   transmittance  a small table of the air's transmittance toward the sun by altitude and sun angle
//              (128 x 64, every frame), so the scattering steps fetch it instead of marching to the sun
//   clouds     march the cloud shell at a reduced resolution (P.quality.x = 1, 2 or 4) into a texture:
//              luminance, transmittance, the clouds' mean distance and the depth the texel used
//   resolve    blends the march with its own reprojected history, clamped to the neighbourhood: at half resolution
//              the march's per-frame jitter would otherwise show as a diagonal mesh, and crawl under FSR 2
//   composite  per pixel: ambient occlusion and contact shadows on the lit scene, the clouds upsampled with
//              depth-aware weights, then single-scattered Rayleigh/Mie light (sun and moon) along the view
//              ray up to the scene depth:
//                out = (scene * T + S) * Tc + clouds * T_front + S_front * (1 - Tc)
// Works the same from the ground and from orbit, and the planet's shadow makes the night side dark.

layout(local_size_x = 8, local_size_y = 8, local_size_z = 1) in;

layout(set = 0, binding = 2, std140) uniform Params {
	mat4 inv_proj;
	mat4 cam_xform;
	vec4 cam_pos;    // xyz, w = time
	vec4 sun;        // xyz = direction to the sun, w = intensity
	vec4 moon;       // xyz = direction to the moon, w = intensity of the moonlit sky
	vec4 radii;      // planet, atmosphere top, cloud bottom, cloud top
	vec4 rayleigh;   // rgb = scattering per meter, w = scale height
	vec4 mie;        // x = scattering per meter, y = scale height, z = g, w = extinction/scattering
	vec4 cloud;      // x = coverage, y = density, z = shape scale (1/m), w = detail scale (1/m)
	vec4 cloud_wind; // xyz = offset in shape-noise space, w = weather rotation (radians)
	vec4 screen;     // width, height, frame, cloud steps
	vec4 extra;      // x = clouds on, y = star veil, z = debug view, w = atmosphere steps
	vec4 focus;      // xyz = the point the camera looks at, w = how strongly clouds clear in front of it
	vec4 storm[4];   // xyz = centre direction, w = intensity (0 = none)
	vec4 storm_radius; // angular radius of each storm
	vec4 storm_flash;  // lightning brightness inside each storm (0 = none)
	mat4 proj;       // view to clip (the renderer's), for the contact shadows
	vec4 quality;    // x = cloud resolution divisor, y = light steps, z = scattering octaves, w = contact steps
	vec4 sun_light;  // rgb = the sun's light on the ground (colour x energy, 0 when it casts no shadow), w = AO strength
	vec4 cloud_size; // xy = size of the cloud texture, zw = the clearing's direction .xy (M8 sacred)
	mat4 prev_view_proj; // last frame's world to clip, for the clouds' history
	vec4 resolve;    // x = the history is valid, y = its weight, z = the clearing's direction .z, w = its strength (M8 sacred)
	vec4 beam;       // M8 sacred: an awake site's column of light. xyz = its foot (world), w = intensity (0 = none)
	vec4 beam_shape; // x = how high it reaches now (m), y = the height it fades out by (m)
	vec4 echo_sphere; // M8 sacred: xyz = where the fallen god's echo hangs in the sky, w = its radius (0 = none)
	// M8 world's params (the order among other parts' additions doesn't matter, as long as atmosphere_effect.gd's
	// _params() appends in the same order; resolve.zw and cloud_size.zw are not used here):
	vec4 grade_shadow; // rgb = tint of the shadows, w = the luminance where it ends
	vec4 grade_light;  // rgb = tint of the lights, w = the luminance where it is full
	vec4 weather;      // x = how overcast the sky is at the camera's focus (0..1); y = cloud_press; z, w = cloud_bank
} P;
#if !defined(MODE_TRANSMITTANCE) && !defined(MODE_CLOUD_RESOLVE)
layout(set = 0, binding = 1) uniform sampler2D depth_tex;
layout(set = 0, binding = 3) uniform sampler3D shape_tex;
#endif

const float PI = 3.14159265;

vec2 sphere_hit(vec3 ro, vec3 rd, float r) {
	float b = dot(ro, rd);
	float c = dot(ro, ro) - r * r;
	float h = b * b - c;
	if (h < 0.0) return vec2(1e9, -1e9);
	h = sqrt(h);
	return vec2(-b - h, -b + h);
}

float phase_rayleigh(float mu) {
	return 3.0 / (16.0 * PI) * (1.0 + mu * mu);
}
float phase_hg(float mu, float g) {
	float g2 = g * g;
	return (1.0 - g2) / (4.0 * PI * pow(max(1.0 + g2 - 2.0 * g * mu, 1e-4), 1.5));
}

// Interleaved gradient noise, varied per frame so TAA averages the banding away.
float ign(vec2 px, float frame) {
	px += 5.588238 * mod(frame, 64.0);
	return fract(52.9829189 * fract(0.06711056 * px.x + 0.00583715 * px.y));
}

// Optical depth (Rayleigh, Mie) from a point toward the sun, or -1 if the planet blocks the sun.
vec2 sun_optical_depth(vec3 pos, vec3 sd) {
	float R = P.radii.x;
	vec2 ph = sphere_hit(pos, sd, R);
	if (ph.x > 0.0 && ph.x < 1e8) return vec2(-1.0);
	float t1 = sphere_hit(pos, sd, P.radii.y).y;
	const int N = 8;
	float dt = t1 / float(N);
	vec2 od = vec2(0.0);
	for (int i = 0; i < N; i++) {
		float h = length(pos + sd * dt * (float(i) + 0.5)) - R;
		od += exp(-max(h, 0.0) / vec2(P.rayleigh.w, P.mie.y)) * dt;
	}
	return od;
}

vec3 transmittance_of(vec2 od) {
	return exp(-(P.rayleigh.rgb * od.x + P.mie.x * P.mie.w * od.y));
}

const vec2 LUT_SIZE = vec2(128.0, 64.0);

#if !defined(MODE_TRANSMITTANCE) && !defined(MODE_CLOUD_RESOLVE)
layout(set = 0, binding = 13) uniform sampler2D transmittance_lut;

// The air's transmittance from a point to the sun (black where the planet hides the sun), from the table.
vec3 sun_transmittance(vec3 pos) {
	float r = length(pos);
	float mu = dot(pos / r, P.sun.xyz);
	float h = clamp((r - P.radii.x) / (P.radii.y - P.radii.x), 0.0, 1.0);
	vec2 uv = vec2(mu * 0.5 + 0.5, sqrt(h));
	uv = (uv * (LUT_SIZE - 1.0) + 0.5) / LUT_SIZE;
	return textureLod(transmittance_lut, uv, 0.0).rgb;
}
#endif

// Physical scattering on a planet this small barely reddens the light, so warm it by hand as the
// local sun nears the horizon (and a touch of rose just before it sets).
vec3 golden_hour(vec3 pos) {
	float e = dot(normalize(pos), P.sun.xyz);
	vec3 gold = mix(vec3(0.95, 0.45, 0.42), vec3(1.0, 0.72, 0.48), smoothstep(-0.04, 0.1, e));
	gold *= smoothstep(-0.22, -0.02, e); // after sunset the glow fades out
	return mix(gold, vec3(1.0), smoothstep(0.1, 0.42, e));
}

// The moon's light (a cool silver blue), relative to its sky intensity.
const vec3 MOON_COLOR = vec3(0.55, 0.67, 1.0);

// Storm clouds gathered by Rain spells: 0..1 at a point.
float storm_at(vec3 p) {
	vec3 d = normalize(p);
	float s = 0.0;
	for (int i = 0; i < 4; i++) {
		if (P.storm[i].w <= 0.0) continue;
		float ang = acos(clamp(dot(d, P.storm[i].xyz), -1.0, 1.0));
		s = max(s, P.storm[i].w * (1.0 - smoothstep(P.storm_radius[i] * 0.55, P.storm_radius[i] * 1.3, ang)));
	}
	return s;
}

vec3 view_ray(vec2 uv, float depth, out vec3 view_pos) {
	vec4 vp = P.inv_proj * vec4(uv * 2.0 - 1.0, depth, 1.0);
	view_pos = vp.xyz / vp.w;
	vec4 far = P.inv_proj * vec4(uv * 2.0 - 1.0, 0.5, 1.0);
	vec3 view_dir = normalize(far.xyz / far.w);
	return normalize((P.cam_xform * vec4(view_dir, 0.0)).xyz);
}

#ifdef MODE_TRANSMITTANCE
// --- Transmittance table -----------------------------------------------------------------------

layout(rgba16f, set = 0, binding = 13) uniform restrict writeonly image2D lut_img;

void main() {
	ivec2 p = ivec2(gl_GlobalInvocationID.xy);
	if (p.x >= int(LUT_SIZE.x) || p.y >= int(LUT_SIZE.y)) return;
	vec2 uv = vec2(p) / (LUT_SIZE - 1.0);
	float mu = uv.x * 2.0 - 1.0;
	float r = P.radii.x + uv.y * uv.y * (P.radii.y - P.radii.x);
	vec3 pos = vec3(0.0, r, 0.0);
	vec3 sd = vec3(sqrt(max(1.0 - mu * mu, 0.0)), mu, 0.0);
	vec2 od = sun_optical_depth(pos, sd);
	imageStore(lut_img, p, vec4(od.x < 0.0 ? vec3(0.0) : transmittance_of(od), 1.0));
}
#endif

#ifdef MODE_CLOUDS
// --- Clouds (reduced resolution) ---------------------------------------------------------------

layout(set = 0, binding = 4) uniform sampler3D detail_tex;
layout(set = 0, binding = 5) uniform samplerCube weather_tex;
// rgb = cloud luminance, a = transmittance; and x = mean cloud distance, y = the scene distance used.
layout(rgba16f, set = 0, binding = 7) uniform restrict writeonly image2D cloud_img;
layout(rg32f, set = 0, binding = 8) uniform restrict writeonly image2D cloud_aux;

float remap(float v, float a, float b, float c, float d) {
	return c + (v - a) / (b - a) * (d - c);
}

float cloud_height_frac(vec3 p) {
	return (length(p) - P.radii.z) / (P.radii.w - P.radii.z);
}

// The weather map drifts around the planet's axis.
vec3 weather_dir(vec3 p) {
	float a = P.cloud_wind.w;
	vec3 d = normalize(p);
	return vec3(d.x * cos(a) - d.z * sin(a), d.y, d.x * sin(a) + d.z * cos(a));
}

// Lightning: the light of a flash inside a storm cloud at a point (a soft glow around the strike).
float flash_at(vec3 p) {
	vec3 d = normalize(p);
	float f = 0.0;
	for (int i = 0; i < 4; i++) {
		if (P.storm_flash[i] <= 0.0) continue;
		float ang = acos(clamp(dot(d, P.storm[i].xyz), -1.0, 1.0));
		f = max(f, P.storm_flash[i] * exp(-pow(ang / (P.storm_radius[i] * 0.45), 2.0)));
	}
	return f;
}

float cloud_density(vec3 p, bool detail) {
	float hf = cloud_height_frac(p);
	if (hf < 0.0 || hf > 1.0) return 0.0;
	vec4 wm = textureLod(weather_tex, weather_dir(p), 0.0);
	float storm = storm_at(p);
	// Rain clouds: a wide, low, flat-topped bank rather than a towering cumulus.
	wm.r = max(wm.r, storm * 0.95);
	wm.g = max(wm.g, storm * 0.45);
	// M8 integration: a bank of cloud over the point the camera looks at (the opening's descent flies through it).
	if (P.weather.w > 0.0) {
		float bank = P.weather.w * (1.0 - smoothstep(P.weather.z * 0.45, P.weather.z, acos(clamp(dot(normalize(p), normalize(P.focus.xyz)), -1.0, 1.0))));
		wm.r = max(wm.r, bank);
		wm.g = max(wm.g, bank);
	}
	// Coverage slider: 0.5 keeps the map as is, higher grows every cloud system.
	float cov = clamp(wm.r + (P.cloud.x - 0.5) * 0.8, 0.0, 1.0);
	// M8 sacred: an awake site opens the sky around its column of light (SacredSite, AtmosphereEffect.clearing).
	if (P.resolve.w > 0.0) {
		float ang = acos(clamp(dot(normalize(p), vec3(P.cloud_size.zw, P.resolve.z)), -1.0, 1.0));
		cov *= 1.0 - P.resolve.w * (1.0 - smoothstep(0.2, 0.55, ang));
	}
	if (cov <= 0.02) return 0.0;
	// Cumulus profile: flat bottoms, rounded tops, taller where the weather says so.
	float top = mix(0.42, 1.0, wm.g);
	float profile = smoothstep(0.0, 0.06, hf) * (1.0 - smoothstep(top * 0.55, top, hf));
	vec3 q = p * P.cloud.z + P.cloud_wind.xyz;
	vec4 s = textureLod(shape_tex, q, 0.0);
	float fbm_w = s.g * 0.625 + s.b * 0.25 + s.a * 0.125;
	float base = remap(s.r, fbm_w - 1.0, 1.0, 0.0, 1.0);
	base = clamp(remap(base * profile, 1.0 - cov, 1.0, 0.0, 1.0), 0.0, 1.0);
	if (base <= 0.0 || !detail) return base;
	// M8 world: cauliflower billows, lobes of about 14 m (the shape noise at 3.3 times its density) carved into the
	// silhouette. Without them the outline is the shape noise's one big soft lobe, and every cloud reads as a smooth
	// kidney bean. Only where the cloud is thin: the hearts stay solid. Stronger low in the cloud, wispier on top.
	vec4 bw = textureLod(shape_tex, p * P.cloud.z * 3.3 + P.cloud_wind.xyz * 1.6 + vec3(0.37, 0.11, 0.73), 0.0);
	float billow = bw.r * 0.75 + bw.g * 0.25;
	base = clamp(remap(base, (1.0 - billow) * 0.62 * (1.0 - smoothstep(0.25, 0.9, hf) * 0.4), 1.0, 0.0, 1.0), 0.0, 1.0);
	if (base <= 0.0) return 0.0;
	vec3 dq = p * P.cloud.w + P.cloud_wind.xyz * 3.0;
	vec3 dn = textureLod(detail_tex, dq, 0.0).rgb;
	float dfbm = dn.r * 0.625 + dn.g * 0.25 + dn.b * 0.125;
	// Ultra: a finer octave of detail on top, for crisper, more sculpted edges.
	if (P.quality.z > 2.5) {
		vec3 dn2 = textureLod(detail_tex, dq * 2.7 + vec3(0.31), 0.0).rgb;
		dfbm = mix(dfbm, dn2.r * 0.625 + dn2.g * 0.375, 0.3);
	}
	float dmod = mix(dfbm, 1.0 - dfbm, clamp(hf * 5.0, 0.0, 1.0));
	// Strong edge erosion: wispy, torn edges instead of cotton balls; dense cores stay.
	float eroded_d = clamp(remap(base, dmod * 0.92, 1.0, 0.0, 1.0), 0.0, 1.0);
	// (M8 world: a steep rise, so the edge follows the detail noise's threshold: crisp, sculpted outlines. On the slow
	// rise of the big shape noise every cloud had a wide soft rim and looked out of focus.)
	eroded_d = clamp(eroded_d * 2.0, 0.0, 1.0);
	// (Dense hearts, not thin veils: an optically thin cloud has no shaded side, it reads as a flat pale blob.)
	return eroded_d * (0.5 + 1.1 * eroded_d);
}

// Cloud shell segment along a ray, clipped to the scene.
vec2 cloud_segment(vec3 ro, vec3 rd, float scene_t) {
	float rc = length(ro);
	vec2 inner = sphere_hit(ro, rd, P.radii.z);
	vec2 outer = sphere_hit(ro, rd, P.radii.w);
	float t0, t1;
	if (outer.y < 0.0 || outer.x > 1e8) return vec2(-1.0);
	if (rc < P.radii.z) {
		t0 = inner.y;
		t1 = outer.y;
	} else if (rc < P.radii.w) {
		t0 = 0.0;
		t1 = (inner.x > 0.0 && inner.x < 1e8) ? inner.x : outer.y;
	} else {
		t0 = outer.x;
		t1 = (inner.x > 0.0 && inner.x < 1e8) ? inner.x : outer.y;
	}
	// The ocean/planet body blocks clouds behind it even where depth says sky.
	vec2 pl = sphere_hit(ro, rd, P.radii.x);
	if (pl.x > 0.0 && pl.x < 1e8) t1 = min(t1, pl.x);
	t1 = min(t1, scene_t);
	return t0 < t1 ? vec2(t0, t1) : vec2(-1.0);
}

void march_clouds(vec3 ro, vec3 rd, float scene_t, float jitter, out vec3 lum, out float trans, out float mean_t) {
	lum = vec3(0.0);
	trans = 1.0;
	mean_t = 1e9;
	if (P.extra.x < 0.5) return;
	vec2 seg = cloud_segment(ro, rd, scene_t);
	if (seg.x < 0.0) return;
	float len = seg.y - seg.x;
	// About one step per 3.5 m, between a floor and the quality cap.
	int steps = int(clamp(len / 3.5, 16.0, P.screen.w));
	float dt = len / float(steps);
	float mu = dot(rd, P.sun.xyz);
	int light_steps = int(P.quality.y);
	int octaves = int(P.quality.z);
	float ph = mix(phase_hg(mu, 0.75), phase_hg(mu, -0.25), 0.35);
	// Phase functions of the multiple-scattering octaves (Wrenninge): each less forward than the last.
	float ph1 = mix(phase_hg(mu, 0.375), phase_hg(mu, -0.125), 0.35);
	float ph2 = mix(phase_hg(mu, 0.19), phase_hg(mu, -0.06), 0.35);
	float sigma = P.cloud.y;
	float t = seg.x + dt * jitter;
	// A camera up in the cloud layer would otherwise look through a wall of fog (a storm most of all).
	float rc_cam = length(ro);
	float in_shell = smoothstep(P.radii.z - 14.0, P.radii.z + 2.0, rc_cam) * (1.0 - smoothstep(P.radii.w + 8.0, P.radii.w + 34.0, rc_cam));
	float near_clear = mix(mix(80.0, 190.0, in_shell), 16.0, P.weather.y);
	float near_start = mix(18.0, 1.5, P.weather.y);
	float wsum = 0.0;
	float tsum = 0.0;
	for (int i = 0; i < steps; i++) {
		if (t > seg.y || trans < 0.01) break;
		vec3 pos = ro + rd * t;
		float cheap = cloud_density(pos, false);
		if (cheap <= 0.0) {
			t += dt;
			continue;
		}
		float dens = cloud_density(pos, true);
		float storm = storm_at(pos);
		dens *= 1.0 + storm * 2.5;
		// Clouds never press against the lens, and they part between the camera and what it looks
		// at, so the player can always see the ground they are working on.
		dens *= smoothstep(near_start, near_clear, t);
		if (P.focus.w > 0.0) {
			vec3 to_focus = P.focus.xyz - ro;
			float fd = length(to_focus);
			float along = dot(pos - ro, to_focus) / fd;
			if (along < fd) {
				float off_axis = length((pos - ro) - to_focus * (along / fd));
				float hole = 1.0 - smoothstep(0.12, 0.38, off_axis / max(along, 1.0));
				dens *= 1.0 - hole * P.focus.w * smoothstep(fd, fd * 0.6, along) * (1.0 - storm * 0.3);
			}
		}
		if (dens > 0.001) {
			vec3 up = normalize(pos);
			// Light: march toward the sun through the cloud, then through the air.
			vec3 sun_t = sun_transmittance(pos);
			vec3 sun_light = vec3(0.0);
			if (sun_t.g > 1e-4) {
				float ld = 0.0;
				float ls = (P.radii.w - P.radii.z) * 0.12;
				vec3 lp = pos;
				for (int j = 0; j < 8; j++) {
					if (j >= light_steps) break;
					lp += P.sun.xyz * ls;
					ld += cloud_density(lp, j < 2) * ls;
					ls *= 1.6;
				}
				float tau = ld * sigma;
				float scatter;
				if (octaves <= 1) {
					scatter = max(exp(-tau), exp(-tau * 0.2) * 0.62) * ph;  // (M8 world: see below)
				} else {
					// Octaves of multiple scattering: light that bounced inside the cloud reaches deeper
					// and spreads wider, so interiors glow and the sunward edges keep their silver.
					// (M8 world: more of the bounced light, reaching further in: with crisp edges the hearts went dark
					// behind a thin white rim, like a sticker. Real cumulus glows through.)
					scatter = exp(-tau) * ph * 1.3 + 0.52 * exp(-tau * 0.2) * ph1;
					if (octaves > 2) scatter += 0.14 * exp(-tau * 0.0625) * ph2;
				}
				float powder = 1.0 - exp(-dens * sigma * 12.0);
				// (Below the point where tops burn out to flat white, so the shading between sun and shade stays visible.)
				sun_light = P.sun.w * sun_t * golden_hour(pos) * scatter * mix(1.0, powder, 0.5) * 1.3;
			}
			float hf = cloud_height_frac(pos);
			float day = smoothstep(-0.15, 0.3, dot(up, P.sun.xyz));
			// The base of a real cloud is dark: what light gets that deep has been scattered away.
			sun_light *= mix(0.45, 1.0, smoothstep(0.02, 0.5, hf));
			vec3 ambient = mix(vec3(0.10, 0.13, 0.20), vec3(0.50, 0.60, 0.78), hf * hf) * day * 0.34 * (1.0 + 2.2 * P.weather.y) + vec3(0.006, 0.009, 0.016);
			// Moonlit tops at night: silver above, dark below.
			float moon_vis = smoothstep(-0.05, 0.2, dot(up, P.moon.xyz)) * (1.0 - day);
			ambient += MOON_COLOR * moon_vis * mix(0.012, 0.05, hf);
			// Storm clouds are heavy and grey-blue inside.
			vec3 S = (sun_light * (1.0 - storm * 0.8) + ambient * mix(vec3(1.0), vec3(0.42, 0.46, 0.55), storm)) * dens * sigma;
			// Storm banks are slate grey even from above.
			S *= 1.0 - storm * 0.55;
			S += vec3(0.75, 0.8, 1.0) * flash_at(pos) * storm * 6.0 * dens * sigma;
			float sample_t = exp(-dens * sigma * dt);
			// Energy-conserving integration (Hillaire).
			lum += trans * (S - S * sample_t) / max(dens * sigma, 1e-5);
			wsum += trans * (1.0 - sample_t);
			tsum += trans * (1.0 - sample_t) * t;
			trans *= sample_t;
		}
		t += dt;
	}
	if (wsum > 1e-4) mean_t = tsum / wsum;
}

void main() {
	ivec2 cp = ivec2(gl_GlobalInvocationID.xy);
	ivec2 csize = ivec2(P.cloud_size.xy);
	if (cp.x >= csize.x || cp.y >= csize.y) return;
	ivec2 size = ivec2(P.screen.xy);
	int div = int(P.quality.x);
	// The farthest depth in the block (reversed Z: the smallest), so clouds behind thin things still
	// render; the composite pass sorts out which pixels they belong to.
	ivec2 base = cp * div;
	float depth = 1.0;
	for (int y = 0; y < 4; y++) {
		if (y >= div) break;
		for (int x = 0; x < 4; x++) {
			if (x >= div) break;
			depth = min(depth, texelFetch(depth_tex, min(base + ivec2(x, y), size - 1), 0).r);
		}
	}
	vec2 uv = (vec2(base) + 0.5 * float(div)) / vec2(size);
	vec3 view_pos;
	vec3 rd = view_ray(uv, depth, view_pos);
	vec3 ro = P.cam_pos.xyz;
	float scene_t = depth <= 0.0 ? 1e9 : length(view_pos);
	float jitter = ign(vec2(cp), P.screen.z);
	vec3 cl;
	float tc;
	float tmean;
	march_clouds(ro, rd, scene_t, jitter, cl, tc, tmean);
	imageStore(cloud_img, cp, vec4(cl, tc));
	imageStore(cloud_aux, cp, vec4(tmean, scene_t, 0.0, 0.0));
}
#endif

#ifdef MODE_CLOUD_RESOLVE
// --- Clouds: temporal resolve ------------------------------------------------------------------

layout(rgba16f, set = 0, binding = 7) uniform restrict readonly image2D march_img;
layout(rg32f, set = 0, binding = 8) uniform restrict readonly image2D aux_img;
layout(set = 0, binding = 14) uniform sampler2D history_tex;
layout(rgba16f, set = 0, binding = 15) uniform restrict writeonly image2D resolved_img;

void main() {
	ivec2 cp = ivec2(gl_GlobalInvocationID.xy);
	ivec2 csize = ivec2(P.cloud_size.xy);
	if (cp.x >= csize.x || cp.y >= csize.y) return;
	// The neighbourhood: its range bounds the history, its tent filter takes out most of the jitter.
	vec4 cur = imageLoad(march_img, cp);
	vec4 mn = cur;
	vec4 mx = cur;
	vec4 sum = cur * 4.0;
	float sw = 4.0;
	for (int y = -1; y <= 1; y++) {
		for (int x = -1; x <= 1; x++) {
			if (x == 0 && y == 0) continue;
			vec4 c = imageLoad(march_img, clamp(cp + ivec2(x, y), ivec2(0), csize - 1));
			float w = (x == 0 || y == 0) ? 2.0 : 1.0;
			mn = min(mn, c);
			mx = max(mx, c);
			sum += c * w;
			sw += w;
		}
	}
	vec4 blurred = sum / sw;
	vec4 out_c = blurred;
	if (P.resolve.x > 0.5) {
		vec2 aux = imageLoad(aux_img, cp).xy;
		vec2 uv = (vec2(cp) + 0.5) / vec2(csize);
		vec3 view_pos;
		vec3 rd = view_ray(uv, 0.5, view_pos);
		// Where this texel's clouds are, or (no clouds) what it sees, up to the cloud shell's distance.
		float t = aux.x < 1e8 ? aux.x : min(aux.y, 700.0);
		vec4 clip = P.prev_view_proj * vec4(P.cam_pos.xyz + rd * t, 1.0);
		if (clip.w > 0.0) {
			vec2 prev = clip.xy / clip.w * 0.5 + 0.5;
			if (all(greaterThanEqual(prev, vec2(0.0))) && all(lessThanEqual(prev, vec2(1.0)))) {
				vec4 h = textureLod(history_tex, prev, 0.0);
				vec4 ext = (mx - mn) * 0.2;
				out_c = mix(mix(cur, blurred, 0.3), clamp(h, mn - ext, mx + ext), P.resolve.y);
			}
		}
	}
	imageStore(resolved_img, cp, out_c);
}
#endif

#ifdef MODE_COMPOSITE
// --- Composite (full resolution) ---------------------------------------------------------------

layout(rgba16f, set = 0, binding = 0) uniform image2D color_image;
// Where sunlight shines through (clear sky near the sun, seen past clouds and terrain), for the light
// shafts pass (light_shafts.glsl).
layout(r16f, set = 0, binding = 6) uniform restrict writeonly image2D shaft_img;
layout(rgba16f, set = 0, binding = 9) uniform restrict readonly image2D cloud_in;
layout(rg32f, set = 0, binding = 10) uniform restrict readonly image2D aux_in;
// Godot's SSAO result and the view-space normals of the depth prepass (white and unused when off).
layout(set = 0, binding = 11) uniform sampler2D ssao_tex;
layout(set = 0, binding = 12) uniform sampler2D normal_tex;

// The planet's sky light on a surface, as planet_light.gdshaderinc's sky_ambient().
vec3 sky_ambient(vec3 world_pos, vec3 world_normal) {
	vec3 up = normalize(world_pos);
	float e = dot(up, P.sun.xyz);
	float day = smoothstep(-0.12, 0.35, e);
	float dusk = smoothstep(-0.22, 0.0, e) * (1.0 - smoothstep(0.02, 0.32, e));
	vec3 sky = mix(vec3(0.022, 0.032, 0.062), vec3(0.33, 0.42, 0.58), day) + vec3(0.44, 0.30, 0.38) * dusk * 0.55
		+ vec3(0.1, 0.135, 0.27) * smoothstep(-0.42, -0.14, e) * (1.0 - smoothstep(-0.08, 0.1, e));
	float hemi = 0.5 + 0.5 * dot(world_normal, up);
	return mix(vec3(0.26, 0.23, 0.20) * day * 0.48, sky, hemi);
}

// Screen-space contact shadows: a short march toward the sun through the depth buffer catches what the
// shadow map is too coarse (or too biased) for: grass, stones, feet, the foot of every wall.
float contact_shadow(vec3 vpos, vec3 n_view, float dist, float jitter) {
	int n = int(P.quality.w);
	vec3 l = normalize(transpose(mat3(P.cam_xform)) * P.sun.xyz);
	float len = clamp(dist * 0.012, 0.25, 1.4);
	vec3 p0 = vpos + n_view * (0.02 + dist * 0.002);
	float step_len = len / float(n);
	float thick = 0.12 + len * 0.5;
	for (int i = 0; i < 16; i++) {
		if (i >= n) break;
		vec3 p = p0 + l * step_len * (float(i) + jitter);
		vec4 c = P.proj * vec4(p, 1.0);
		if (c.w <= 0.0) break;
		vec2 suv = c.xy / c.w * 0.5 + 0.5;
		if (any(lessThan(suv, vec2(0.0))) || any(greaterThan(suv, vec2(1.0)))) break;
		float sd = textureLod(depth_tex, suv, 0.0).r;
		vec4 sv = P.inv_proj * vec4(suv * 2.0 - 1.0, sd, 1.0);
		// View space looks down -z: a surface nearer the camera than the ray has a larger z.
		float dz = sv.z / sv.w - p.z;
		if (dz > 0.02 && dz < thick) {
			return 1.0 - float(i) / float(n) * 0.5;
		}
	}
	return 0.0;
}

// The clouds of the reduced-resolution pass at this pixel: the four nearest texels, weighted by distance
// on screen, by how alike their scene depth is to this pixel's, and only where the clouds lie in front.
void sample_clouds(ivec2 px, float scene_t, out vec3 cl, out float tc, out float tmean) {
	float div = P.quality.x;
	ivec2 csize = ivec2(P.cloud_size.xy);
	vec2 hp = (vec2(px) + 0.5) / div - 0.5;
	ivec2 b = ivec2(floor(hp));
	vec2 f = hp - vec2(b);
	float lt = log(max(scene_t, 1.0));
	vec4 acc = vec4(0.0);
	float wsum = 0.0;
	float msum = 0.0;
	float mw = 0.0;
	for (int i = 0; i < 4; i++) {
		ivec2 o = ivec2(i & 1, i >> 1);
		ivec2 q = clamp(b + o, ivec2(0), csize - 1);
		vec4 c = imageLoad(cloud_in, q);
		vec2 aux = imageLoad(aux_in, q).xy;
		float wb = (o.x == 1 ? f.x : 1.0 - f.x) * (o.y == 1 ? f.y : 1.0 - f.y);
		float wd = exp(-abs(log(max(aux.y, 1.0)) - lt) * 6.0);
		float w = wb * wd + 1e-5 * wb + 1e-7;
		// Clouds that lie behind this pixel's surface don't cover it.
		float front = aux.x > 1e8 ? 1.0 : smoothstep(aux.x * 0.75, aux.x * 1.0, scene_t);
		c.rgb *= front;
		c.a = mix(1.0, c.a, front);
		acc += c * w;
		wsum += w;
		if (aux.x < 1e8) {
			msum += aux.x * w;
			mw += w;
		}
	}
	acc /= wsum;
	cl = acc.rgb;
	tc = acc.a;
	tmean = mw > 0.0 ? msum / mw : scene_t;
}

// Auroras: rippling curtains in a ring around each pole, high in the atmosphere, on the night side.
vec3 aurora(vec3 ro, vec3 rd, float tmax) {
	float R = P.radii.x;
	vec2 outer = sphere_hit(ro, rd, R + 150.0);
	if (outer.y < 0.0 || outer.x > 1e8) return vec3(0.0);
	float t0 = max(outer.x, 0.0);
	float t1 = min(outer.y, tmax);
	vec2 inner = sphere_hit(ro, rd, R + 92.0);
	if (inner.x > 0.0 && inner.x < 1e8) t1 = min(t1, inner.x);
	// M8 world: most pixels can't see it, and each took 14 steps at night (about 0.3 ms at 1440p). Below the curtains'
	// base nothing shines: start where the ray leaves it. Ground seen from among the curtains: they're too faint to
	// show. From inside the air, a ray whose ends and middle all lie far from the polar ovals misses them.
	float rc = length(ro);
	if (rc < R + 92.0) t0 = max(t0, inner.y);
	if (t1 <= t0) return vec3(0.0);
	if (rc < R + 200.0) {
		if (tmax < 1e8) return vec3(0.0);
		vec3 e0 = normalize(ro + rd * t0);
		vec3 e1 = normalize(ro + rd * t1);
		vec3 em = normalize(ro + rd * (t0 + t1) * 0.5);
		if (max(max(abs(e0.y), abs(e1.y)), abs(em.y)) < 0.72) return vec3(0.0);
	}
	const int N = 14;
	float dt = (t1 - t0) / float(N);
	vec3 acc = vec3(0.0);
	float time = P.cam_pos.w;
	for (int i = 0; i < N; i++) {
		vec3 q = ro + rd * (t0 + dt * (float(i) + 0.5));
		float r = length(q);
		vec3 d = q / r;
		float night = smoothstep(-0.12, -0.35, dot(d, P.sun.xyz));
		if (night <= 0.0) continue;
		float lat = asin(clamp(d.y, -1.0, 1.0));
		float lon = atan(d.z, d.x);
		float oval = exp(-pow((abs(lat) - 1.12 - 0.05 * sin(lon * 3.0 + time * 0.05)) / 0.07, 2.0));
		if (oval < 0.01) continue;
		// Curtains: tall folds along the oval. Finer than the shape noise's big blobs, or from orbit they merge
		// into one smooth neon band.
		float n = textureLod(shape_tex, vec3(lon * 3.1 + time * 0.004, lat * 1.5, time * 0.003), 0.0).r;
		float n2 = textureLod(shape_tex, vec3(lon * 11.0 - time * 0.009, lat * 0.8 + 0.3, 0.5), 0.0).g;
		float curtain = pow(clamp(n * 1.35 - 0.35, 0.0, 1.0), 3.0) * pow(clamp(n2 * 1.5 - 0.2, 0.0, 1.0), 2.0);
		float hf = clamp((r - R - 92.0) / 58.0, 0.0, 1.0);
		// (M8 world: a cooler, softer green, and the curtain's base glows less: from high up it was a neon patch.)
		vec3 c = mix(vec3(0.2, 0.85, 0.6), vec3(0.5, 0.3, 0.95), smoothstep(0.25, 0.85, hf));
		acc += c * curtain * oval * night * pow(1.0 - hf, 1.2) * smoothstep(0.0, 0.08, hf);
	}
	// Seen from below, through the air: fainter and thinner than from orbit.
	float inside = 1.0 - smoothstep(R + 60.0, R + 160.0, length(ro));
	// From the ground only on a dark night sky (never in a twilight or day sky).
	float cam_night = smoothstep(-0.1, -0.35, dot(normalize(ro), P.sun.xyz));
	return acc * dt * 0.0062 * mix(1.0, 0.8 * cam_night, inside);
}

vec3 hue_rgb(float h) {
	return clamp(abs(fract(h + vec3(0.0, 2.0 / 3.0, 1.0 / 3.0)) * 6.0 - 3.0) - 1.0, 0.0, 1.0);
}

// Rainbows in the rain of a storm, with the sun behind the viewer: the primary bow at about 42 degrees
// from the antisolar point (red outside), a faint reversed secondary at about 51 degrees, and the
// brighter sky inside the bow.
vec3 rainbow(vec3 ro, vec3 rd, float scene_t) {
	float sun_up = dot(normalize(ro), P.sun.xyz);
	if (sun_up < -0.02) return vec3(0.0);
	float mask = 0.0;
	for (int i = 0; i < 4; i++) {
		if (P.storm[i].w <= 0.0 || P.storm_flash[i] < 0.0) continue;  // (a negative flash: dry, the ash wind's bank)
		// Where the view ray passes the storm's rain column (below the cloud base).
		vec3 c = P.storm[i].xyz * (P.radii.x + 30.0);
		float t = max(dot(c - ro, rd), 0.0);
		if (t > scene_t) continue;
		vec3 q = ro + rd * t;
		float ang = acos(clamp(dot(normalize(q), P.storm[i].xyz), -1.0, 1.0));
		float in_rain = 1.0 - smoothstep(P.storm_radius[i] * 0.5, P.storm_radius[i] * 1.2, ang);
		float below_cloud = 1.0 - smoothstep(P.radii.z - 10.0, P.radii.z + 10.0, length(q));
		mask = max(mask, P.storm[i].w * in_rain * below_cloud);
	}
	if (mask <= 0.0) return vec3(0.0);
	float a = degrees(acos(clamp(dot(rd, -P.sun.xyz), -1.0, 1.0)));
	vec3 bow = vec3(0.0);
	float x = (a - 40.2) / 2.3;               // 0 = violet (inside) .. 1 = red (outside)
	if (x > -0.2 && x < 1.2) {
		float band = smoothstep(-0.2, 0.15, x) * (1.0 - smoothstep(0.85, 1.2, x));
		bow += hue_rgb(mix(0.78, 0.0, clamp(x, 0.0, 1.0))) * band;
	}
	float x2 = (a - 50.2) / 3.2;              // secondary, reversed and fainter
	if (x2 > -0.2 && x2 < 1.2) {
		float band2 = smoothstep(-0.2, 0.15, x2) * (1.0 - smoothstep(0.85, 1.2, x2));
		bow += hue_rgb(mix(0.0, 0.78, clamp(x2, 0.0, 1.0))) * band2 * 0.35;
	}
	bow += vec3(0.5) * (1.0 - smoothstep(30.0, 40.5, a)) * smoothstep(5.0, 25.0, a) * 0.15; // bright inside
	// M8 world: a rainbow is a breath of colour in the rain against dark air, not a painted band: much weaker over the
	// land, and it needs the sun, so it fades as the storm closes in over the viewer.
	float ground = scene_t < 1e8 ? 0.22 : 1.0;
	return bow * mask * ground * (1.0 - 0.75 * P.weather.x) * P.sun.w * 0.012 * smoothstep(-0.02, 0.15, sun_up);
}

// M8 sacred: an awake site's column of light, drawn here because this pass paints the clouds over anything that has no
// depth (a beam on a mesh is cut to pieces by the clouds behind it). Light along the planet's normal from `beam.xyz`,
// dimmed only by the clouds in front of it, hidden by the land. It keeps a few pixels of width far away.
vec3 site_column(vec3 ro, vec3 rd, float scene_t, float tmean, float tc) {
	if (P.beam.w <= 0.0) return vec3(0.0);
	vec3 axis = normalize(P.beam.xyz);
	vec3 w0 = ro - P.beam.xyz;
	float b = dot(rd, axis);
	float denom = max(1.0 - b * b, 1e-4);
	float e = dot(axis, w0);
	float t = max((b * e - dot(rd, w0)) / denom, 0.0);
	float s = e + t * b;
	float dist = length(w0 + rd * t - axis * s);
	float along = smoothstep(0.0, 3.0, s) * (1.0 - smoothstep(P.beam_shape.y * 0.45, P.beam_shape.y, s))
		* (1.0 - smoothstep(P.beam_shape.x - 40.0, P.beam_shape.x, s));
	if (along <= 0.0) return vec3(0.0);
	float vis = 1.0 - smoothstep(scene_t - 2.0, scene_t + 3.0, t - 2.0);
	vis *= mix(tc, 1.0, smoothstep(t - 12.0, t + 12.0, tmean));
	float pix = t * 2.0 / (abs(P.proj[1][1]) * P.screen.y);
	float r_core = max(0.7, pix * 1.2);
	float flow = textureLod(shape_tex, vec3(dist * 0.035 + 0.1, s * 0.012 - P.cam_pos.w * 0.055, 0.37), 0.0).g;
	float core = exp(-pow(dist / r_core, 2.0)) * mix(0.7 / r_core, 1.0, 0.3);
	// A long tail, not a gaussian: the tone curve crushes faint light to black at a sharp knee, and a steep falloff
	// crossing that knee shows on a night sky as a hard edge beside the column.
	float d2 = dist / max(1.3, pix * 1.5);
	float glow = (0.35 + 0.65 * flow) / (1.0 + d2 * d2);
	// over a dark sky all of this is added to next to nothing: at night it needs far less to read as bright
	float day = smoothstep(-0.05, 0.25, dot(axis, P.sun.xyz));
	vec3 col = vec3(1.0, 0.95, 0.84) * core * 3.2 + vec3(1.0, 0.78, 0.46) * glow * mix(0.34, 0.8, day);
	// brightest where it leaves the ground
	float foot = 1.0 + 1.6 * exp(-s / 12.0);
	return col * along * vis * P.beam.w * mix(0.55, 1.0, day) * foot;
}

void main() {
	ivec2 px = ivec2(gl_GlobalInvocationID.xy);
	ivec2 size = ivec2(P.screen.xy);
	if (px.x >= size.x || px.y >= size.y) return;
	vec2 uv = (vec2(px) + 0.5) / vec2(size);

	float depth = texelFetch(depth_tex, px, 0).r;
	vec3 view_pos;
	vec3 rd = view_ray(uv, depth, view_pos);
	vec3 ro = P.cam_pos.xyz;
	bool sky = depth <= 0.0;
	float scene_t = sky ? 1e9 : length(view_pos);

	vec4 scene = imageLoad(color_image, px);
	if (P.extra.z > 1.5) {
		imageStore(color_image, px, vec4(fract(scene_t / 100.0), scene_t / 1000.0, depth * 50.0, 1.0));
		return;
	}
	if (P.extra.z > 0.5) {
		imageStore(color_image, px, vec4(textureLod(shape_tex, vec3(uv * vec2(1.0, 1.0), 0.37), 0.0).rgb, 1.0));
		return;
	}
	float jitter = ign(vec2(px), P.screen.z);

	// Ambient occlusion and contact shadows on the lit scene, before the air. The sky light is emission,
	// which Godot's SSAO can't reach, so it is darkened here by how much of this pixel's light it is (the
	// sun's share estimated as if the pixel were lit). Contact shadows take away only the sun's share.
	if (!sky && (P.sun_light.w > 0.0 || P.quality.w > 0.0)) {
		vec3 n_view = normalize(texelFetch(normal_tex, px, 0).xyz * 2.0 - 1.0);
		vec3 n = normalize(mat3(P.cam_xform) * n_view);
		vec3 wp = ro + rd * scene_t;
		float amb = dot(sky_ambient(wp, n), vec3(0.3, 0.5, 0.2));
		float ndl = max(dot(n, P.sun.xyz), 0.0) * smoothstep(-0.05, 0.05, dot(normalize(wp), P.sun.xyz));
		float direct = dot(P.sun_light.rgb, vec3(0.3, 0.5, 0.2)) * ndl / PI;
		float amb_share = amb / max(amb + direct, 1e-4);
		float k = 1.0;
		if (P.sun_light.w > 0.0) {
			float ao = textureLod(ssao_tex, uv, 0.0).r;
			k *= 1.0 - (1.0 - ao) * mix(0.5, 1.0, amb_share) * P.sun_light.w;
		}
		if (P.quality.w > 0.0 && direct > 0.0 && scene_t < 160.0) {
			float c = contact_shadow(view_pos, n_view, scene_t, jitter);
			k *= 1.0 - c * (1.0 - amb_share) * 0.85 * (1.0 - smoothstep(110.0, 160.0, scene_t));
		}
		scene.rgb *= k;
	}

	vec3 cl;
	float tc;
	float tmean;
	sample_clouds(px, scene_t, cl, tc, tmean);

	// Atmosphere along [0, scene_t], recording the part in front of the clouds. The moon lights the air
	// too: a faint blue glow on the night sky, brightest around the moon.
	float R = P.radii.x;
	vec2 ah = sphere_hit(ro, rd, P.radii.y);
	vec3 S = vec3(0.0);
	vec3 T = vec3(1.0);
	vec3 S_front = vec3(0.0);
	vec3 T_front = vec3(1.0);
	if (ah.y > 0.0 && ah.x < 1e8) {
		float t0 = max(ah.x, 0.0);
		float t1 = ah.y;
		vec2 pl = sphere_hit(ro, rd, R);
		if (sky && pl.x > 0.0 && pl.x < 1e8) t1 = min(t1, pl.x);
		t1 = min(t1, scene_t);
		int steps = int(P.extra.w);
		float dt = (t1 - t0) / float(steps);
		float mu = dot(rd, P.sun.xyz);
		float pr = phase_rayleigh(mu);
		// (The ground gets a broader, weaker forward lobe than the sky: toward a low sun it would drown in a milky glare.)
		float pm = phase_hg(mu, sky ? P.mie.z : 0.6);
		float mu_m = dot(rd, P.moon.xyz);
		float pr_m = phase_rayleigh(mu_m);
		float pm_m = phase_hg(mu_m, 0.6);
		vec2 od = vec2(0.0);
		vec3 sum_r = vec3(0.0);
		vec3 sum_m = vec3(0.0);
		vec3 sum_moon_r = vec3(0.0);
		vec3 sum_moon_m = vec3(0.0);
		bool front_done = false;
		for (int i = 0; i < steps; i++) {
			float t = t0 + dt * (float(i) + jitter);
			if (!front_done && t > tmean) {
				front_done = true;
				S_front = P.sun.w * (sum_r * P.rayleigh.rgb * pr + sum_m * P.mie.x * pm)
					+ P.moon.w * MOON_COLOR * (sum_moon_r * P.rayleigh.rgb * pr_m + sum_moon_m * P.mie.x * pm_m);
				T_front = transmittance_of(od);
			}
			vec3 pos = ro + rd * t;
			vec3 up = normalize(pos);
			float h = max(length(pos) - R, 0.0);
			vec2 d = exp(-h / vec2(P.rayleigh.w, P.mie.y)) * dt;
			od += d;
			vec3 tv = transmittance_of(od);
			vec3 a = tv * sun_transmittance(pos) * golden_hour(pos);
			sum_r += d.x * a;
			sum_m += d.y * a;
			float mvis = smoothstep(-0.08, 0.12, dot(up, P.moon.xyz)) * (1.0 - smoothstep(-0.2, 0.05, dot(up, P.sun.xyz)));
			sum_moon_r += d.x * tv * mvis;
			sum_moon_m += d.y * tv * mvis;
		}
		S = P.sun.w * (sum_r * P.rayleigh.rgb * pr + sum_m * P.mie.x * pm)
			+ P.moon.w * MOON_COLOR * (sum_moon_r * P.rayleigh.rgb * pr_m + sum_moon_m * P.mie.x * pm_m);
		T = transmittance_of(od);
		if (!front_done) {
			S_front = S;
			T_front = T;
		}
	}

	// Air dense enough to give a 400 m planet a blue sky would fog everything 100 m away, so nearby
	// ground only gets part of the haze; from orbit it gets all of it.
	if (!sky) {
		// ...and from orbit the land should still show crisply under a thin blue veil.
		float k = mix(0.3, 0.55, smoothstep(250.0, 1100.0, scene_t));
		// M8 world: at a low sun the haze is what turned the land milky and the sea into a flat pink sheet. The light on
		// the ground carries the warmth there; the air over it stays clear and the land keeps its contrast.
		k *= mix(0.42, 1.0, smoothstep(-0.02, 0.42, dot(normalize(ro + rd * min(scene_t, 2000.0)), P.sun.xyz)));
		S *= k;
		T = mix(vec3(1.0), T, k);
		S_front *= k;
		T_front = mix(vec3(1.0), T_front, k);
	}
	vec3 bg = scene.rgb;
	if (sky) {
		// Bright sky hides the stars (the sun is bright enough to stay).
		float veil = dot(S, vec3(0.3, 0.5, 0.2));
		bg /= 1.0 + veil * P.extra.y;
	}
	vec3 col = (bg * T + S) * tc + cl * T_front + S_front * (1.0 - tc);
	// M8 world: a storm's sky. The clouds part around the player's view (see march_clouds), so without this the sky
	// over a downpour stayed blue. The sky and the clouds in it sink to a slate veil (lit by what's left of the day);
	// nearby land gets a little of it too, as rain haze.
	if (P.weather.x > 0.001) {
		float dayk = smoothstep(-0.15, 0.25, dot(normalize(ro), P.sun.xyz));
		float lum = dot(col, vec3(0.2126, 0.7152, 0.0722));
		vec3 slate = mix(vec3(0.04, 0.05, 0.07), vec3(0.25, 0.27, 0.31), dayk) * (0.62 + 0.42 * min(lum, 1.0));
		// (A low ceiling of rolling banks, darker in their bellies and overhead, paler toward the horizon; not one flat tone.)
		if (sky) {
			vec3 cu = normalize(ro);
			float elev = max(dot(rd, cu), 0.0);
			vec2 bank = vec2(dot(rd, normalize(cross(cu, vec3(0.31, 0.87, 0.38)))), dot(rd, normalize(cross(cu, cross(cu, vec3(0.31, 0.87, 0.38)))))) / (elev + 0.32);
			vec3 sq = vec3(bank * 0.21, 0.37) + P.cloud_wind.xyz * 0.6;
			float n1 = textureLod(shape_tex, sq, 0.0).r;
			float n2 = textureLod(shape_tex, sq * 2.9 + 0.31, 0.0).g;
			float n3 = textureLod(shape_tex, sq * 7.3 + 0.67, 0.0).b;
			float belly = smoothstep(0.46, 0.84, n1 * 0.72 + n2 * 0.26 + n3 * 0.1);
			// (The projection stretches the noise down toward the horizon: it reads as veils of rain hanging from the banks.)
			slate *= mix(1.32, 0.62, belly) * mix(1.12, 0.82, smoothstep(0.1, 0.8, elev));
		}
		// (In the sky the veil is nearly whole under a storm's heart: white cumulus left showing through it gave the sky away.)
		float veil = sky ? 0.97 * smoothstep(0.0, 0.7, P.weather.x) : 0.24 * (1.0 - exp(-scene_t * 0.006)) * P.weather.x;
		col = mix(col, slate, veil);
	}
	col += rainbow(ro, rd, scene_t) * tc;
	col += aurora(ro, rd, sky ? 1e9 : scene_t) * tc * T;
	col += site_column(ro, rd, scene_t, tmean, tc);  // M8 sacred
	// M8 sacred: the echo has no depth, so to this pass it lies behind every cloud. Give back what the clouds took from it,
	// unless they really are nearer than it.
	if (sky && P.echo_sphere.w > 0.0) {
		vec3 oc = P.echo_sphere.xyz - ro;
		float tca = dot(oc, rd);
		float off = length(oc - rd * tca) / P.echo_sphere.w;
		col += bg * T * (1.0 - tc) * (1.0 - smoothstep(0.75, 1.0, off)) * smoothstep(tca - 20.0, tca + 20.0, tmean);
	}
	// M8 world: the grade, before the tone mapper: shadows lean to the sky's colour, lights to the sun's (TimeOfDay
	// sets both per hour), so every time of day holds one palette. Cheap: a tint by luminance.
	float glum = dot(col, vec3(0.2126, 0.7152, 0.0722));
	col *= mix(P.grade_shadow.rgb, P.grade_light.rgb, smoothstep(P.grade_shadow.w, P.grade_light.w, glum));
	imageStore(color_image, px, vec4(col, scene.a));
	// (M8 world: -1 = ground, see light_shafts.glsl.)
	float shaft = sky ? 0.0 : -1.0;
	if (sky) {
		float mu = dot(rd, P.sun.xyz);
		// A wide glow around the sun, dimmed by the clouds and air in front of it.
		shaft = (exp(-pow(acos(clamp(mu, -1.0, 1.0)) / 0.22, 2.0)) * 0.8 + exp(-pow(acos(clamp(mu, -1.0, 1.0)) / 0.06, 2.0)))
			* tc * dot(T, vec3(0.33));
	}
	imageStore(shaft_img, px, vec4(shaft));
}
#endif
