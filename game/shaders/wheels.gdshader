shader_type spatial;
#include "tank_paint.gdshaderinc"
// All wheels of a tank are one mesh. CUSTOM1 = height and place of the axle, 1 / radius, side.
instance uniform vec2 roll = vec2(0.0);
void vertex() {
	local = CUSTOM0.xyz;
	float a = -(CUSTOM1.w < 0.5 ? roll.x : roll.y) * CUSTOM1.z;
	mat2 turn = mat2(vec2(cos(a), sin(a)), vec2(-sin(a), cos(a)));
	VERTEX.yz = CUSTOM1.xy + turn * (VERTEX.yz - CUSTOM1.xy);
	NORMAL.yz = turn * NORMAL.yz;
}
