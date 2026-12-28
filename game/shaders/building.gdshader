shader_type spatial;
render_mode cull_disabled;
#include "res://shaders/sight.gdshaderinc"
uniform sampler2D wall : source_color, filter_linear_mipmap_anisotropic, repeat_enable;
uniform sampler2D roof : source_color, filter_linear_mipmap_anisotropic, repeat_enable;
varying vec3 tone;
varying flat float is_roof;
varying vec2 spot;
void vertex() { tone = COLOR.rgb; is_roof = COLOR.a;
	// a wall is as visible as the ground in front of it
	spot = (MODEL_MATRIX * vec4(VERTEX, 1.0)).xz + (is_roof < 0.5 ? vec2(0.0) : NORMAL.xz * 3.0); }
void fragment() {
	if (is_roof < 0.5) {
		ALBEDO = texture(roof, UV / 3.0).rgb * tone;
		ROUGHNESS = 0.9;
	} else {
		vec3 c = texture(wall, UV / 4.0).rgb * tone;
		vec2 cell = vec2(fract(UV.x / 3.2), fract(UV.y / 3.1));
		float w = step(0.34, cell.x) * step(cell.x, 0.66) * step(0.36, cell.y) * step(cell.y, 0.80);
		float frame = step(0.31, cell.x) * step(cell.x, 0.69) * step(0.33, cell.y) * step(cell.y, 0.83);
		c = mix(c, vec3(0.42, 0.38, 0.32), frame);
		ALBEDO = mix(c, vec3(0.025, 0.03, 0.035), w);
		ROUGHNESS = mix(0.92, 0.25, w);
	}
	ALBEDO = darken(ALBEDO, in_sight(spot));
}
