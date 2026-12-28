shader_type spatial;
render_mode cull_disabled;
#include "res://shaders/sight.gdshaderinc"
varying flat float seen;
void vertex() { seen = in_sight(MODEL_MATRIX[3].xz); }
void fragment() {
	ALBEDO = darken(COLOR.rgb, seen);
	ROUGHNESS = 0.97;
	SPECULAR = 0.25 * seen;
}
