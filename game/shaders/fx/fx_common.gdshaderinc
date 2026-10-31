// Shared helpers for the spell effect particles (src/fx/spell_fx.gd).
//
// Particle data from ParticleProcessMaterial: INSTANCE_CUSTOM.x = rotation (radians), .y = age as a
// fraction of the lifetime, .z = animation offset (0..1, picks a flipbook cell), COLOR = colour ramp.
// Everything is lit with the planet lighting (space is black, so sky light is sky_ambient()).
#ifndef FX_COMMON_INC
#define FX_COMMON_INC

#include "res://shaders/include/planet_light.gdshaderinc"

uniform sampler2D depth_texture : hint_depth_texture, repeat_disable, filter_nearest;

// Flipbook cell for a random 0..1 offset, on a (columns, rows) grid. Returns the cell's origin in UV.
vec2 fx_cell(float offset, vec2 frames) {
	float n = frames.x * frames.y;
	float f = clamp(floor(offset * n), 0.0, n - 1.0);
	return vec2(mod(f, frames.x), floor(f / frames.x)) / frames;
}

// A second random number per particle from the same offset (uniform within its cell).
float fx_rand(float offset, vec2 frames) {
	return fract(offset * frames.x * frames.y);
}

// World size of one pixel at view distance `dist` (vertex stage: pass PROJECTION_MATRIX[1][1] and
// VIEWPORT_SIZE.y).
float fx_pixel_size(float dist, float proj11, float viewport_h) {
	return dist * 2.0 / (proj11 * viewport_h);
}

// Quad orientation for a particle centred at `c` with uniform scale `s`:
//   0 camera-facing, rotated by `angle`
//   1 axial: stretched along `axis` (the particle's Y axis, which align_y points along its velocity),
//     turned to face the camera
//   2 flat on the planet surface, rotated by `angle`
//   3 upright around the planet's up and turned to face the camera (splashes, rain veils)
// Writes the quad's world-space right/up/facing axes (unscaled).
void fx_orient(int mode, vec3 c, vec3 axis, mat4 inv_view, vec3 cam, float angle,
		out vec3 right, out vec3 up, out vec3 fwd) {
	if (mode == 1 || mode == 3) {
		vec3 ax = mode == 1 ? normalize(axis) : normalize(c);
		vec3 to_cam = normalize(cam - c);
		right = cross(ax, to_cam);
		float l = length(right);
		right = l > 1e-4 ? right / l : inv_view[0].xyz;
		up = ax;
		fwd = cross(right, up);
	} else if (mode == 2) {
		vec3 n = normalize(c);
		vec3 t = normalize(cross(n, abs(n.y) < 0.95 ? vec3(0.0, 1.0, 0.0) : vec3(1.0, 0.0, 0.0)));
		vec3 b = cross(n, t);
		right = t * cos(angle) + b * sin(angle);
		up = -t * sin(angle) + b * cos(angle);
		fwd = n;
	} else {
		vec3 r = inv_view[0].xyz;
		vec3 u = inv_view[1].xyz;
		right = r * cos(angle) + u * sin(angle);
		up = -r * sin(angle) + u * cos(angle);
		fwd = inv_view[2].xyz;
	}
}

// Soft particles: 0 where the particle touches opaque geometry, 1 at `dist` metres in front of it.
// `depth` is the depth texture at SCREEN_UV, `frag_z` the fragment's view depth (-VERTEX.z).
float fx_soft(float depth, vec2 screen_uv, float frag_z, mat4 inv_proj, float dist) {
	vec4 v = inv_proj * vec4(screen_uv * 2.0 - 1.0, depth, 1.0);
	float scene_z = -v.z / v.w;
	return clamp((scene_z - frag_z) / max(dist, 0.001), 0.0, 1.0);
}

// Sunlight (colour times strength) reaching a point: zero at night, softened under clouds. It samples
// the cloud textures, so call it per particle (vertex stage), not per pixel.
vec3 fx_sun(vec3 world_pos) {
	return sun_color.rgb * daylight(world_pos) * cloud_shadow(world_pos);
}

#endif
