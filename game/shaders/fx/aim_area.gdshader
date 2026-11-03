// The spell aim (src/ui/target_marker.gd, Milestone 7): a projected overlay that paints exactly a spell's
// area on the ground. A box around the area draws its back faces; every pixel rebuilds the world point from
// the depth buffer and paints it if it lies on the ground (the height cubemap says where the ground is; a
// tree, a villager or Liora stand above it and stay clean) and within the area, measured along the surface
// like the simulation's brushes. Over the sea the view ray is cut at sea level, so the area lies on the water.
//
// mode 0: the area, a disc of `radius_m` around `center_dir`: the painted ring (GPT-image art, its centre
//         line on the exact edge), a faint wash and fill inside, a slow ripple running out to the edge.
// mode 1: a faint dotted path along the surface from `path_from` to `path_to` (where Liora will walk first),
//         a glimmer running along it toward the target.
// mode 2: a band `path_width` wide from `path_from` to `path_to` (a root bridge growing across water).
shader_type spatial;
render_mode unshaded, blend_premul_alpha, depth_draw_never, depth_test_disabled, cull_front, shadows_disabled, fog_disabled;

uniform sampler2D depth_tex : hint_depth_texture, filter_nearest, repeat_disable;
uniform samplerCube height_map : filter_linear, repeat_disable;
uniform samplerCube lava_map : filter_linear, repeat_disable;
// Without the planet's cubemaps (test scenes) only the slope test keeps the paint on the ground.
uniform bool use_height = false;
uniform bool use_lava = false;
uniform bool use_sea = false;
uniform float planet_radius = 400.0;

uniform int mode = 0;
uniform vec3 center_dir = vec3(0.0, 1.0, 0.0);
// The area's x axis on the ground (the art turns with it).
uniform vec3 tangent_dir = vec3(1.0, 0.0, 0.0);
uniform float radius_m = 20.0;
uniform vec4 tint : source_color = vec4(1.0);
uniform float energy = 1.0;
uniform float opacity = 1.0;
// Seconds, advanced by the marker (it slows when the target is invalid).
uniform float clock = 0.0;
// 1 = breathing and rippling, 0 = still (an invalid target).
uniform float life = 1.0;
uniform sampler2D ring_tex : filter_linear_mipmap, repeat_disable;
uniform sampler2D wash_tex : filter_linear_mipmap, repeat_disable;
uniform sampler2D dot_tex : filter_linear_mipmap, repeat_disable;
// The ring art's centre line, as a fraction of the texture's half-width (art/tools/spell_ui_assets.py).
uniform float ring_at = 0.86;

uniform vec3 path_from = vec3(0.0, 1.0, 0.0);
uniform vec3 path_to = vec3(0.0, 1.0, 0.0);
uniform float path_width = 1.0;

const float SPACING = 2.8;
const float DOT = 1.15;

float lum(vec4 c) {
	return max(c.r, max(c.g, c.b));
}

void fragment() {
	float depth = texture(depth_tex, SCREEN_UV).r;
	if (depth <= 1e-7) {
		discard;  // the sky
	}
	vec4 vp = INV_PROJECTION_MATRIX * vec4(SCREEN_UV * 2.0 - 1.0, depth, 1.0);
	vp.xyz /= vp.w;
	vec3 p = (INV_VIEW_MATRIX * vec4(vp.xyz, 1.0)).xyz;
	// The surface's facing, from the rebuilt points of neighbouring pixels (before any branch).
	vec3 n = cross(dFdx(p), dFdy(p));
	vec3 cam = CAMERA_POSITION_WORLD;
	float view_dist = length(p - cam);
	float ground = 1.0;
	bool water = false;
	if (use_sea) {
		// The sea is transparent (not in the depth buffer): cut the view ray at sea level.
		vec3 rd = (p - cam) / max(view_dist, 1e-4);
		float b = dot(cam, rd);
		float c = dot(cam, cam) - planet_radius * planet_radius;
		float disc = b * b - c;
		if (disc > 0.0) {
			float t0 = -b - sqrt(disc);
			if (t0 > 0.0 && t0 < view_dist - 0.05) {
				p = cam + rd * t0;
				view_dist = t0;
				water = true;
			}
		}
	}
	vec3 up = normalize(p);
	if (!water) {
		if (use_height) {
			// Only the ground: whatever stands on it (trees, people, Liora, houses) is left alone.
			float h = textureLod(height_map, up, 0.0).r;
			if (use_lava) {
				h += textureLod(lava_map, up, 0.0).r;
			}
			float above = abs(length(p) - (planet_radius + h));
			float tol = 1.4 + 0.012 * view_dist;
			ground = 1.0 - smoothstep(tol * 0.5, tol, above);
		}
		// Upright surfaces (legs, trunks, walls) are not ground either; gentle slopes are.
		float nl = length(n);
		if (nl > 1e-8) {
			ground *= smoothstep(0.2, 0.45, abs(dot(n / nl, up)));
		}
	}
	if (ground <= 0.001) {
		discard;
	}

	vec3 col = vec3(0.0);
	float cover = 0.0;
	if (mode == 0) {
		float dist = acos(clamp(dot(up, center_dir), -1.0, 1.0)) * planet_radius;
		float half_w = radius_m / ring_at;
		if (dist > half_w) {
			discard;
		}
		vec3 q = up - center_dir * dot(up, center_dir);
		float ql = length(q);
		vec3 bt = cross(center_dir, tangent_dir);
		vec2 xy = ql > 1e-7 ? vec2(dot(q, tangent_dir), dot(q, bt)) / ql * dist : vec2(0.0);
		float ring = lum(texture(ring_tex, xy / (2.0 * half_w) + 0.5));
		float wash = lum(texture(wash_tex, xy / (2.0 * half_w * 0.93) + 0.5));
		// The flat fill ends exactly on the edge (anti-aliased over a pixel or so).
		float aa = max(fwidth(dist) * 1.2, 0.02);
		float fill = 1.0 - smoothstep(radius_m - aa, radius_m + aa, dist);
		// A slow ripple running out from the centre to the edge, and a gentle breath.
		float ph = fract(clock / 2.8);
		float k = dist / radius_m;
		float rip = exp(-pow((k - ph) / 0.075, 2.0)) * (1.0 - ph) * smoothstep(0.0, 0.12, ph) * fill;
		float breath = 1.0 + 0.14 * sin(clock * 2.1) * life;
		// A coat of the element's colour over the ground (so it reads on pale ash too), and light on top:
		// the ring, the wash and the ripple.
		float paint = clamp(ring * 0.5 + wash * 0.16 + fill * 0.26, 0.0, 1.0);
		vec3 glow = tint.rgb * energy * (ring * 0.95 * breath + wash * 0.12 + rip * 0.45 * life);
		col = tint.rgb * 0.55 * paint + glow;
		cover = paint;
	} else {
		vec3 a = normalize(path_from);
		vec3 bdir = normalize(path_to);
		vec3 axis = cross(a, bdir);
		float al = length(axis);
		if (al < 1e-6) {
			discard;
		}
		axis /= al;
		float lat = asin(clamp(dot(up, axis), -1.0, 1.0)) * planet_radius;
		vec3 proj = normalize(up - axis * dot(up, axis));
		float s = atan(dot(cross(a, proj), axis), dot(a, proj)) * planet_radius;
		float len = acos(clamp(dot(a, bdir), -1.0, 1.0)) * planet_radius;
		if (s < 0.0 || s > len) {
			discard;
		}
		if (mode == 1) {
			// Soft dots along the way, still (temporal AA would smear moving ones), with a glimmer running
			// along them toward the target; they fade in near Liora and out at the end.
			float f = fract(s / SPACING) - 0.5;
			vec2 uv = vec2(f * SPACING, lat) / DOT + 0.5;
			if (abs(lat) > DOT) {
				discard;
			}
			// A round dot: the soft glow art, cut to a circle so neighbours never run together.
			float d = lum(texture(dot_tex, clamp(uv, 0.0, 1.0))) * (1.0 - smoothstep(0.34, 0.5, length(uv - 0.5)));
			float ends = smoothstep(0.8, 3.0, s) * (1.0 - smoothstep(len - 2.0, len, s));
			float run = fract((s - clock * 9.0) / max(len + 12.0, 1.0));
			float glimmer = 0.65 + 0.7 * exp(-pow((run - 0.5) / 0.06, 2.0)) * life;
			col = tint.rgb * energy * d * ends * glimmer;
			cover = d * ends * 0.45;
		} else {
			// The bridge: a soft band with a bright line down its middle and light flowing outward.
			float w = path_width * 0.5;
			float aa = max(fwidth(lat) * 1.2, 0.02);
			float band = 1.0 - smoothstep(w - aa, w + aa, abs(lat));
			if (band <= 0.0) {
				discard;
			}
			float core = exp(-pow(lat / (w * 0.35), 2.0));
			float flow = 0.5 + 0.5 * sin((s - clock * 3.0) * 0.9);
			float edge = exp(-pow((abs(lat) - w) / max(w * 0.12, 0.08), 2.0));
			float ends = smoothstep(0.0, 1.5, s) * (1.0 - smoothstep(len - 1.0, len, s));
			col = tint.rgb * energy * ends * (band * 0.18 + core * 0.35 * (0.7 + 0.3 * flow * life) + edge * 0.6);
			cover = ends * (band * 0.16 + edge * 0.3);
		}
	}
	float k = ground * opacity;
	ALBEDO = col * k;
	ALPHA = cover * k;
}
