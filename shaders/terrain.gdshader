// Stylized toon terrain: height/slope bands with painterly breakup, soft cel lighting, rim.
shader_type spatial;
render_mode diffuse_lambert, specular_disabled;
#include "res://shaders/noise.gdshaderinc"

uniform vec3 planet_center;           // world-space, updated every frame (floating origin)
uniform float planet_radius = 40000.0;
uniform float sea_level = 0.0;        // metres above radius; <= 1 => no water
uniform float max_height = 3500.0;
uniform vec3 col_grass_a : source_color = vec3(0.42, 0.66, 0.22);
uniform vec3 col_grass_b : source_color = vec3(0.62, 0.74, 0.28);
uniform vec3 col_meadow : source_color = vec3(0.80, 0.78, 0.36);
uniform vec3 col_sand : source_color = vec3(0.90, 0.82, 0.58);
uniform vec3 col_rock : source_color = vec3(0.56, 0.50, 0.46);
uniform vec3 col_rock_dark : source_color = vec3(0.38, 0.35, 0.36);
uniform vec3 col_snow : source_color = vec3(0.95, 0.97, 1.0);
uniform vec3 col_shadow : source_color = vec3(0.28, 0.32, 0.55); // cool shadow tint
uniform float snow_line = 0.62;       // fraction of max_height
uniform bool debug_lod = false;
uniform float rim_strength = 0.35;
instance uniform int lod_level = 0;

varying vec3 v_ppos;     // planet-space position
varying float v_slope;   // 0 flat .. 1 vertical
varying float v_h;       // metres above radius

void vertex() {
	vec3 wpos = (MODEL_MATRIX * vec4(VERTEX, 1.0)).xyz;
	v_ppos = wpos - planet_center;
	vec3 up = normalize(v_ppos);
	vec3 wn = normalize((MODEL_MATRIX * vec4(NORMAL, 0.0)).xyz);
	v_slope = 1.0 - clamp(dot(wn, up), 0.0, 1.0);
	v_h = length(v_ppos) - planet_radius;
}

vec3 terrain_albedo(float dist) {
	vec3 p = v_ppos;
	// painterly breakup at two scales, faded by distance so orbit view stays clean
	float n_big = fbm3(p * 0.0007, 4);
	float n_mid = vnoise(p * 0.012);
	float n_fine = vnoise(p * 0.15);
	float near = 1.0 - smoothstep(600.0, 6000.0, dist);
	float h = v_h / max_height + (n_big - 0.5) * 0.18;

	vec3 grass = mix(col_grass_a, col_grass_b, smoothstep(0.35, 0.65, n_big + (n_mid - 0.5) * 0.3 * near));
	grass = mix(grass, col_meadow, smoothstep(0.62, 0.8, n_big) * 0.7);
	grass *= 1.0 + (n_fine - 0.5) * 0.12 * near;

	vec3 c = grass;
	// beaches near the water line
	if (sea_level > 1.0) {
		float beach = 1.0 - smoothstep(0.0, 60.0 + n_mid * 60.0, v_h - sea_level);
		c = mix(c, col_sand, beach);
	}
	// rock on slopes, banded for a hand-painted feel
	float rock_t = smoothstep(0.28, 0.40, v_slope + (n_mid - 0.5) * 0.12);
	vec3 rock = mix(col_rock, col_rock_dark, step(0.5, fract(v_h * 0.004 + n_mid * 0.6)) * 0.55);
	c = mix(c, rock, rock_t);
	// snow caps, only on gentler slopes
	float snow = smoothstep(snow_line, snow_line + 0.05, h) * (1.0 - smoothstep(0.45, 0.6, v_slope));
	c = mix(c, col_snow, snow);
	return c;
}

void fragment() {
	float dist = length(VERTEX);
	vec3 alb = terrain_albedo(dist);
	if (debug_lod) {
		vec3 dc = hue_rgb(fract(float(lod_level) * 0.13 + 0.05));
		alb = mix(alb * 0.35, dc, 0.75);
	}
	ALBEDO = alb;
	ROUGHNESS = 1.0;
	// rim light in view space (toon outline-ish glow)
	float rim = pow(1.0 - clamp(dot(NORMAL, VIEW), 0.0, 1.0), 4.0);
	EMISSION = alb * rim * rim_strength * (1.0 - smoothstep(2000.0, 30000.0, dist));
}

void light() {
	float ndl = dot(NORMAL, LIGHT);
	// two soft cel bands + shadow
	float lit = smoothstep(-0.02, 0.08, ndl) * 0.75 + smoothstep(0.45, 0.55, ndl) * 0.25;
	lit *= mix(0.0, 1.0, smoothstep(0.2, 0.6, ATTENUATION));
	vec3 shade = mix(col_shadow * 0.55, vec3(1.0), lit);
	DIFFUSE_LIGHT += shade * LIGHT_COLOR / PI;
}
