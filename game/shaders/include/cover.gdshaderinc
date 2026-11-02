// Milestone 7 contract (the plan of milestone 7), owned by the dynamics part: the cover state on the
// terrain (marsh, roots, fertile, spare), sampled from WorldSim.cover_texture. terrain.gdshader includes this
// and calls apply_cover() once before writing ALBEDO (marked "M7 cover"). A no-op until dynamics fills it.
uniform samplerCube cover_map : filter_linear, repeat_disable;
uniform bool has_cover = false;

void apply_cover(vec3 dir, inout vec3 albedo, inout float rough, inout vec3 normal) {
	if (!has_cover) return;
}
