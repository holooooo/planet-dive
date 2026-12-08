// Space backdrop: crisp stars + faint painterly nebula + sun disc. The atmosphere shell paints over it near the ground.
shader_type sky;
#include "res://shaders/noise.gdshaderinc"

uniform vec3 nebula_a : source_color = vec3(0.20, 0.10, 0.35);
uniform vec3 nebula_b : source_color = vec3(0.05, 0.18, 0.32);
uniform float star_density = 0.0025;

float stars(vec3 d, float scale) {
	vec3 p = d * scale;
	vec3 i = floor(p);
	float h = hash13(i);
	vec3 c = i + vec3(hash13(i + 1.3), hash13(i + 2.7), hash13(i + 5.1));
	float dd = length(p - c);
	float on = step(1.0 - star_density * 60.0, h);
	return on * smoothstep(0.08, 0.0, dd) * (0.4 + 0.6 * hash13(i + 9.9));
}

void sky() {
	vec3 d = EYEDIR;
	float s = stars(d, 180.0) + stars(d, 420.0) * 0.7;
	float neb = fbm3(d * 2.2, 5);
	vec3 col = mix(nebula_b, nebula_a, smoothstep(0.35, 0.75, fbm3(d * 1.3 + 4.0, 4))) * smoothstep(0.45, 0.8, neb) * 0.6;
	col += vec3(s);
	// sun disc
	float sd = dot(d, LIGHT0_DIRECTION);
	col += LIGHT0_COLOR * (smoothstep(0.9993, 0.9997, sd) * 6.0 + pow(max(sd, 0.0), 300.0) * 0.6);
	COLOR = col;
}
