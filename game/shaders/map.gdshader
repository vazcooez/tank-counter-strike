shader_type canvas_item;
#include "res://shaders/sight.gdshaderinc"
uniform sampler2D map : source_color, filter_linear, repeat_disable;
uniform float map_size = 1000.0;
uniform vec2 middle;
uniform float turn;
uniform float reach = 400.0;
void fragment() {
	vec2 d = (UV - 0.5) * 2.0 * reach;
	vec2 p = middle + vec2(d.x * cos(turn) + d.y * sin(turn), -d.x * sin(turn) + d.y * cos(turn));
	vec2 uv = p / map_size;
	vec3 col = texture(map, uv).rgb;
	if (min(uv.x, uv.y) < 0.0 || max(uv.x, uv.y) > 1.0) {
		COLOR = vec4(0.05, 0.055, 0.045, 1.0);
	} else {
		COLOR = vec4(mix(col * vec3(0.42, 0.43, 0.47), col, in_sight(p)), 1.0);
	}
}
