#[compute]
#version 450
// Atmosphere + volumetric clouds, applied to the rendered frame (AtmosphereEffect, post-transparent).
// For every pixel: march the cloud shell, then single-scatter Rayleigh/Mie light along the view ray up
// to the scene depth, and composite:
//   out = (scene * T + S) * Tc + clouds * T_front + S_front * (1 - Tc)
// Works the same from the ground and from orbit, and the planet's shadow makes the night side dark.

layout(local_size_x = 8, local_size_y = 8, local_size_z = 1) in;

layout(rgba16f, set = 0, binding = 0) uniform image2D color_image;
layout(set = 0, binding = 1) uniform sampler2D depth_tex;
layout(set = 0, binding = 2, std140) uniform Params {
	mat4 inv_proj;
	mat4 cam_xform;
	vec4 cam_pos;    // xyz, w = time
	vec4 sun;        // xyz = direction to the sun, w = intensity
	vec4 moon;       // xyz = direction to the moon, w = intensity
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
} P;
layout(set = 0, binding = 3) uniform sampler3D shape_tex;
layout(set = 0, binding = 4) uniform sampler3D detail_tex;
layout(set = 0, binding = 5) uniform samplerCube weather_tex;
// Where sunlight shines through (clear sky near the sun, seen past clouds and terrain), for the light
// shafts pass (light_shafts.glsl).
layout(r16f, set = 0, binding = 6) uniform restrict writeonly image2D shaft_img;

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
	const int N = 4;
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

// Physical scattering on a planet this small barely reddens the light, so warm it by hand as the
// local sun nears the horizon (and a touch of rose just before it sets).
vec3 golden_hour(vec3 pos) {
	float e = dot(normalize(pos), P.sun.xyz);
	vec3 gold = mix(vec3(0.95, 0.45, 0.42), vec3(1.0, 0.72, 0.48), smoothstep(-0.04, 0.1, e));
	gold *= smoothstep(-0.22, -0.02, e); // after sunset the glow fades out
	return mix(gold, vec3(1.0), smoothstep(0.1, 0.42, e));
}

// --- Clouds ------------------------------------------------------------------------------------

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

float cloud_density(vec3 p, bool detail) {
	float hf = cloud_height_frac(p);
	if (hf < 0.0 || hf > 1.0) return 0.0;
	vec4 wm = textureLod(weather_tex, weather_dir(p), 0.0);
	float storm = storm_at(p);
	// Rain clouds: a wide, low, flat-topped bank rather than a towering cumulus.
	wm.r = max(wm.r, storm * 0.95);
	wm.g = max(wm.g, storm * 0.45);
	// Coverage slider: 0.5 keeps the map as is, higher grows every cloud system.
	float cov = clamp(wm.r + (P.cloud.x - 0.5) * 0.8, 0.0, 1.0);
	if (cov <= 0.02) return 0.0;
	// Cumulus profile: flat bottoms, rounded tops, taller where the weather says so.
	float top = mix(0.35, 1.0, wm.g);
	float profile = smoothstep(0.0, 0.08, hf) * (1.0 - smoothstep(top * 0.4, top, hf));
	vec3 q = p * P.cloud.z + P.cloud_wind.xyz;
	vec4 s = textureLod(shape_tex, q, 0.0);
	float fbm_w = s.g * 0.625 + s.b * 0.25 + s.a * 0.125;
	float base = remap(s.r, fbm_w - 1.0, 1.0, 0.0, 1.0);
	base = clamp(remap(base * profile, 1.0 - cov, 1.0, 0.0, 1.0), 0.0, 1.0);
	if (base <= 0.0 || !detail) return base;
	vec3 dq = p * P.cloud.w + P.cloud_wind.xyz * 3.0;
	vec3 dn = textureLod(detail_tex, dq, 0.0).rgb;
	float dfbm = dn.r * 0.625 + dn.g * 0.25 + dn.b * 0.125;
	float dmod = mix(dfbm, 1.0 - dfbm, clamp(hf * 5.0, 0.0, 1.0));
	// Strong edge erosion: wispy, torn edges instead of cotton balls; dense cores stay.
	float eroded_d = clamp(remap(base, dmod * 0.75, 1.0, 0.0, 1.0), 0.0, 1.0);
	return eroded_d * eroded_d * 1.6;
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
	mean_t = scene_t;
	if (P.extra.x < 0.5) return;
	vec2 seg = cloud_segment(ro, rd, scene_t);
	if (seg.x < 0.0) return;
	float len = seg.y - seg.x;
	// About one step per 3.5 m, between a floor and the quality cap.
	int steps = int(clamp(len / 3.5, 16.0, P.screen.w));
	float dt = len / float(steps);
	float mu = dot(rd, P.sun.xyz);
	float ph = mix(phase_hg(mu, 0.75), phase_hg(mu, -0.25), 0.35);
	float sigma = P.cloud.y;
	float t = seg.x + dt * jitter;
	float wsum = 0.0;
	float tsum = 0.0;
	int empty = 0;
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
		dens *= smoothstep(18.0, 80.0, t);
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
			vec2 od = sun_optical_depth(pos, P.sun.xyz);
			vec3 sun_light = vec3(0.0);
			if (od.x >= 0.0) {
				float ld = 0.0;
				float ls = (P.radii.w - P.radii.z) * 0.12;
				vec3 lp = pos;
				for (int j = 0; j < 5; j++) {
					lp += P.sun.xyz * ls;
					ld += cloud_density(lp, j < 2) * ls;
					ls *= 1.6;
				}
				float tau = ld * sigma;
				float beer = max(exp(-tau), exp(-tau * 0.25) * 0.5);
				float powder = 1.0 - exp(-dens * sigma * 12.0);
				sun_light = P.sun.w * transmittance_of(od) * golden_hour(pos) * beer * mix(1.0, powder, 0.5) * ph * 1.7;
			}
			float hf = cloud_height_frac(pos);
			float day = smoothstep(-0.15, 0.3, dot(up, P.sun.xyz));
			vec3 ambient = mix(vec3(0.16, 0.20, 0.28), vec3(0.50, 0.60, 0.78), hf) * day * 0.38 + vec3(0.006, 0.009, 0.016);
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

// Auroras: rippling curtains in a ring around each pole, high in the atmosphere, on the night side.
vec3 aurora(vec3 ro, vec3 rd, float tmax) {
	float R = P.radii.x;
	vec2 outer = sphere_hit(ro, rd, R + 150.0);
	if (outer.y < 0.0 || outer.x > 1e8) return vec3(0.0);
	float t0 = max(outer.x, 0.0);
	float t1 = min(outer.y, tmax);
	vec2 inner = sphere_hit(ro, rd, R + 92.0);
	if (inner.x > 0.0 && inner.x < 1e8) t1 = min(t1, inner.x);
	if (t1 <= t0) return vec3(0.0);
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
		float n = textureLod(shape_tex, vec3(lon * 0.9 + time * 0.004, lat * 2.0, time * 0.003), 0.0).r;
		float n2 = textureLod(shape_tex, vec3(lon * 2.7 - time * 0.006, lat * 4.0 + 0.3, 0.5), 0.0).g;
		float curtain = pow(clamp(n * 1.25 - 0.2, 0.0, 1.0), 3.0) * (0.6 + 0.8 * n2);
		float hf = clamp((r - R - 92.0) / 58.0, 0.0, 1.0);
		vec3 c = mix(vec3(0.15, 1.0, 0.45), vec3(0.6, 0.25, 0.9), smoothstep(0.35, 0.95, hf));
		acc += c * curtain * oval * night * pow(1.0 - hf, 1.2) * smoothstep(0.0, 0.08, hf);
	}
	// Seen from below, through the air: fainter and thinner than from orbit.
	float inside = 1.0 - smoothstep(R + 60.0, R + 160.0, length(ro));
	// From the ground only on a dark night sky (never in a twilight or day sky).
	float cam_night = smoothstep(-0.1, -0.35, dot(normalize(ro), P.sun.xyz));
	return acc * dt * 0.02 * mix(1.0, 0.3 * cam_night, inside);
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
		if (P.storm[i].w <= 0.0) continue;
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
	return bow * mask * P.sun.w * 0.018 * smoothstep(-0.02, 0.15, sun_up);
}

void main() {
	ivec2 px = ivec2(gl_GlobalInvocationID.xy);
	ivec2 size = ivec2(P.screen.xy);
	if (px.x >= size.x || px.y >= size.y) return;
	vec2 uv = (vec2(px) + 0.5) / vec2(size);

	float depth = texture(depth_tex, uv).r;
	vec4 vp = P.inv_proj * vec4(uv * 2.0 - 1.0, depth, 1.0);
	vec3 view_pos = vp.xyz / vp.w;
	vec4 far = P.inv_proj * vec4(uv * 2.0 - 1.0, 0.5, 1.0);
	vec3 view_dir = normalize(far.xyz / far.w);
	vec3 rd = normalize((P.cam_xform * vec4(view_dir, 0.0)).xyz);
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

	vec3 cl;
	float tc;
	float tmean;
	march_clouds(ro, rd, scene_t, jitter, cl, tc, tmean);

	// Atmosphere along [0, scene_t], recording the part in front of the clouds.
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
		float pm = phase_hg(mu, P.mie.z);
		vec2 od = vec2(0.0);
		vec3 sum_r = vec3(0.0);
		vec3 sum_m = vec3(0.0);
		bool front_done = false;
		for (int i = 0; i < steps; i++) {
			float t = t0 + dt * (float(i) + jitter);
			if (!front_done && t > tmean) {
				front_done = true;
				S_front = P.sun.w * (sum_r * P.rayleigh.rgb * pr + sum_m * P.mie.x * pm);
				T_front = transmittance_of(od);
			}
			vec3 pos = ro + rd * t;
			float h = max(length(pos) - R, 0.0);
			vec2 d = exp(-h / vec2(P.rayleigh.w, P.mie.y)) * dt;
			od += d;
			vec2 sod = sun_optical_depth(pos, P.sun.xyz);
			if (sod.x >= 0.0) {
				vec3 a = transmittance_of(od + sod) * golden_hour(pos);
				sum_r += d.x * a;
				sum_m += d.y * a;
			}
		}
		S = P.sun.w * (sum_r * P.rayleigh.rgb * pr + sum_m * P.mie.x * pm);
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
	col += rainbow(ro, rd, scene_t) * tc;
	col += aurora(ro, rd, sky ? 1e9 : scene_t) * tc * T;
	imageStore(color_image, px, vec4(col, scene.a));
	float shaft = 0.0;
	if (sky) {
		float mu = dot(rd, P.sun.xyz);
		// A wide glow around the sun, dimmed by the clouds and air in front of it.
		shaft = (exp(-pow(acos(clamp(mu, -1.0, 1.0)) / 0.22, 2.0)) * 0.8 + exp(-pow(acos(clamp(mu, -1.0, 1.0)) / 0.06, 2.0)))
			* tc * dot(T, vec3(0.33));
	}
	imageStore(shaft_img, px, vec4(shaft));
}
