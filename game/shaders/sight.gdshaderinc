// Darkens what the player cannot see. The pictures and spots are set by view/sight_map.gd.
global uniform sampler2D sight_picture_now : filter_linear, repeat_enable;
global uniform sampler2D sight_picture_before : filter_linear, repeat_enable;
global uniform vec4 sight_now;      // x, z, range, rows; range 0 = nothing is hidden
global uniform vec4 sight_before;
global uniform float sight_blend;
// the same for all teammates together: a map from above, set by view/team_sight.gd
global uniform sampler2D team_picture_now : filter_linear, repeat_disable;
global uniform sampler2D team_picture_before : filter_linear, repeat_disable;
global uniform float team_width;    // metres from side to side; 0 = no teammates
global uniform float team_blend;

float seen_in(sampler2D picture, vec4 spot, vec2 p) {
	vec2 to = p - spot.xy;
	float d = length(to);
	float row = clamp((d / 4.0 + 0.5) / spot.w, 0.5 / spot.w, 1.0 - 0.5 / spot.w);
	float s = textureLod(picture, vec2(atan(to.y, to.x) / 6.2831853, row), 0.0).r;
	s = max(smoothstep(0.25, 0.75, s), 1.0 - smoothstep(5.0, 9.0, d));
	return s * (1.0 - smoothstep(spot.z - 3.0, spot.z + 1.0, d));
}

// 1 = in sight, 0 = out of sight
float in_sight(vec2 p) {
	if (sight_now.z <= 0.0) { return 1.0; }
	float own = mix(seen_in(sight_picture_before, sight_before, p), seen_in(sight_picture_now, sight_now, p), sight_blend);
	if (team_width <= 0.0) { return own; }
	vec2 uv = p / team_width;
	float team = mix(textureLod(team_picture_before, uv, 0.0).r, textureLod(team_picture_now, uv, 0.0).r, team_blend);
	return max(own, smoothstep(0.25, 0.75, team));
}

vec3 darken(vec3 col, float seen) {
	vec3 hidden = mix(col, vec3(dot(col, vec3(0.3, 0.6, 0.1))), 0.55) * vec3(0.27, 0.29, 0.34);
	return mix(hidden, col, seen);
}
