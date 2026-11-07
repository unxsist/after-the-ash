// premium props: contact darkening on the ground round a prop's foot: a low ring of triangles in the kit piece, multiplied over what's
// already drawn. Vertex alpha is the darkness (export.contact_card): geometry, no texture, a handful of triangles and no shadow map.
shader_type spatial;
render_mode blend_mul, unshaded, cull_back, shadows_disabled, depth_draw_never, fog_disabled;

// What full darkness multiplies by: warm, the ground's own colour deepened, not grey.
uniform vec3 shade = vec3(0.3, 0.25, 0.21);

void fragment() {
	ALBEDO = mix(vec3(1.0), shade, COLOR.a);
}
