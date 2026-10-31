// Additive light sprites: embers, sparks, lava glow, sparkles, the cast flash, rain and splashes.
// `emissive` = 1 glows on its own (lava, magic); 0 is lit by the planet's sun and sky (water), so it
// glints by day and nearly vanishes at night. Tiny sprites far away are widened to at least
// `min_pixels` and dimmed to match, so they shimmer instead of flickering.
shader_type spatial;
render_mode blend_add, depth_draw_never, cull_disabled, unshaded, shadows_disabled, fog_disabled;

#include "res://shaders/fx/fx_common.gdshaderinc"

uniform sampler2D tex : source_color, hint_default_black, filter_linear_mipmap, repeat_disable;
uniform vec2 frames = vec2(2.0, 2.0);
// Restrict the random cell to a range (first cell, cell count); count 0 = all cells.
uniform vec2 cell_range = vec2(0.0, 0.0);
uniform int orient = 0;
// Quad size multiplier (x across, y along), and an offset that lifts the quad (in quad heights)
// so it stands on its base.
uniform vec2 size_scale = vec2(1.0, 1.0);
uniform float lift = 0.0;
// > 0: a fixed size in metres growing from 55% to 100% over the particle's life, instead of the
// particle's scale (sub-emitted splashes inherit their raindrop's tiny scale).
uniform float base_size = 0.0;
// 0 = use the texture's brightness tinted by COLOR, 1 = the texture's own colour times COLOR.
uniform float tex_color = 0.0;
uniform float energy = 1.0;
uniform float emissive = 1.0;
uniform float lit_sun = 1.2;
uniform float lit_sky = 1.0;
uniform float min_pixels = 1.5;
uniform float soft_distance = 0.5;
uniform float intensity = 1.0;
// Distance fades (m): sprites vanish beyond far_fade, so far rain doesn't turn into noise, and
// closer than near_fade, so a drop doesn't streak across the lens.
uniform float far_fade = 400.0;
uniform float near_fade = 0.0;

varying vec3 v_world;
varying vec2 v_cell;
varying float v_dim;

void vertex() {
	vec3 c = MODEL_MATRIX[3].xyz;
	float s = length(MODEL_MATRIX[0].xyz);
	if (base_size > 0.0) {
		s = base_size * mix(0.55, 1.0, INSTANCE_CUSTOM.y) * (0.75 + 0.5 * fx_rand(INSTANCE_CUSTOM.z, frames));
	}
	vec3 r, u, f;
	fx_orient(orient, c, MODEL_MATRIX[1].xyz, INV_VIEW_MATRIX, CAMERA_POSITION_WORLD, INSTANCE_CUSTOM.x, r, u, f);
	float dist = length(CAMERA_POSITION_WORLD - c);
	float px = fx_pixel_size(dist, PROJECTION_MATRIX[1][1], VIEWPORT_SIZE.y) * min_pixels;
	vec2 sz = s * size_scale;
	vec2 grown = max(sz, vec2(px));
	v_dim = (sz.x * sz.y) / (grown.x * grown.y);
	v_dim *= (1.0 - smoothstep(far_fade * 0.7, far_fade, dist)) * smoothstep(near_fade * 0.4, near_fade, dist);
	vec3 base = c + u * grown.y * lift;
	MODELVIEW_MATRIX = VIEW_MATRIX * mat4(vec4(r * grown.x, 0.0), vec4(u * grown.y, 0.0), vec4(f, 0.0), vec4(base, 1.0));
	v_world = c;
	vec2 frames_used = frames;
	float pick = INSTANCE_CUSTOM.z;
	if (cell_range.y > 0.0) {
		float n = cell_range.y;
		float k = cell_range.x + clamp(floor(pick * n), 0.0, n - 1.0);
		v_cell = vec2(mod(k, frames.x), floor(k / frames.x)) / frames;
	} else {
		v_cell = fx_cell(pick, frames);
	}
}

void fragment() {
	vec4 t = texture(tex, v_cell + clamp(UV, vec2(0.002), vec2(0.998)) / frames);
	float lum = max(t.r, max(t.g, t.b));
	vec3 c = mix(vec3(lum), t.rgb, tex_color) * COLOR.rgb;
	vec3 light = mix(fx_sun(v_world) * lit_sun + sky_ambient(v_world, normalize(v_world)) * lit_sky, vec3(1.0), emissive);
	float soft = fx_soft(texture(depth_texture, SCREEN_UV).r, SCREEN_UV, -VERTEX.z, INV_PROJECTION_MATRIX, soft_distance);
	ALBEDO = c * light * energy;
	ALPHA = clamp(COLOR.a * v_dim * soft * intensity * t.a, 0.0, 1.0);
}
