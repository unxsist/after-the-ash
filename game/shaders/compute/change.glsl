#[compute]
#version 450
// Flags the gameplay tiles (4x4 per cube face) whose ground changed noticeably since they were last
// flagged, so the CPU only rebuilds what changed (vegetation, placement). Each texel compares itself
// with its own snapshot and updates the snapshot when it reports.

layout(local_size_x = 8, local_size_y = 8, local_size_z = 1) in;

layout(set = 0, binding = 0, rgba8) uniform restrict readonly imageCube surface_img;
layout(set = 0, binding = 1, rgba8) uniform restrict readonly imageCube surface2_img;
layout(set = 0, binding = 2, r32f) uniform restrict readonly imageCube height_img;
layout(set = 0, binding = 3, rgba32f) uniform restrict imageCube snapshot_img; // life, ash, basalt+lava, height
layout(set = 0, binding = 4, std430) restrict buffer Flags {
	uint flags[];  // 6 * regions * regions, then "lava or its heat anywhere"
};
layout(set = 0, binding = 5, rgba8) uniform restrict readonly imageCube cover_img; // marsh, roots, fertile, damp

layout(push_constant, std430) uniform Params {
	float size;
	float regions;
	float pad0;
	float pad1;
} p;

#include "sim_window.glslinc"

void main() {
	ivec3 id = sim_id();
	int n = int(p.size);
	if (id.x >= n || id.y >= n) return;
	vec4 s = imageLoad(surface_img, id);
	vec4 s2 = imageLoad(surface2_img, id);
	vec4 cv = imageLoad(cover_img, id);
	// Basalt, lava and marsh (reeds) share a channel: any of them changing is worth a refresh.
	vec4 cur = vec4(s.g, s.r, max(max(s2.r, s2.a), cv.r), imageLoad(height_img, id).r);
	int r0 = int(p.regions);
	if (s2.a > 0.0 || s2.b > 0.02) atomicOr(flags[6 * r0 * r0], 1u);
	vec4 old = imageLoad(snapshot_img, id);
	vec4 d = abs(cur - old);
	if (d.x > 0.08 || d.y > 0.1 || d.z > 0.3 || d.w > 0.3) {
		int r = int(p.regions);
		int rx = min(id.x * r / n, r - 1);
		int ry = min(id.y * r / n, r - 1);
		atomicOr(flags[(id.z * r + ry) * r + rx], 1u);
		imageStore(snapshot_img, id, cur);
	}
}
