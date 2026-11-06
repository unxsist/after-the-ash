// The lawn where it fully covers the ground, opaque (see VillageGround.add_grid).
shader_type spatial;
render_mode cull_back;

#define VILLAGE_GROUND_SOLID
#include "res://shaders/village/village_ground.gdshaderinc"
