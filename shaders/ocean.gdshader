// Stylized water: depth-tinted, banded foam near shores, toon sun glint.
shader_type spatial;
render_mode diffuse_lambert, specular_disabled, cull_back, depth_draw_always;
#include "res://shaders/noise.gdshaderinc"

uniform sampler2D depth_tex : hint_depth_texture, filter_nearest;
uniform vec3 planet_center;
uniform vec3 sun_dir = vec3(0.4, 0.6, 0.7);
uniform vec3 col_shallow : source_color = vec3(0.30, 0.86, 0.86);
uniform vec3 col_deep : source_color = vec3(0.07, 0.30, 0.62);
uniform vec3 col_foam : source_color = vec3(0.95, 1.0, 1.0);
uniform float time_s = 0.0;
uniform float radius = 40000.0; // planet radius + sea level

void vertex() {
	// snap the sphere mesh exactly onto the water radius (planet-centred, floating-origin safe)
	vec3 wp = (MODEL_MATRIX * vec4(VERTEX, 1.0)).xyz - planet_center;
	vec3 n = normalize(wp);
	VERTEX = (inverse(MODEL_MATRIX) * vec4(planet_center + n * radius, 1.0)).xyz;
	NORMAL = normalize((inverse(MODEL_MATRIX) * vec4(n, 0.0)).xyz);
}

void fragment() {
	vec3 wpos = (INV_VIEW_MATRIX * vec4(VERTEX, 1.0)).xyz;
	vec3 p = wpos - planet_center;
	float d = texture(depth_tex, SCREEN_UV).r;
	vec4 vp = INV_PROJECTION_MATRIX * vec4(SCREEN_UV * 2.0 - 1.0, d, 1.0);
	vp.xyz /= vp.w;
	float water_depth = max(length(vp.xyz) - length(VERTEX), 0.0);
	if (d <= 0.0000001) water_depth = 1e5;
	float dist = length(VERTEX);
	float t = smoothstep(0.0, 120.0, water_depth);
	vec3 c = mix(col_shallow, col_deep, t);
	// foam bands at the shoreline, animated
	float n = vnoise(p * 0.05 + vec3(time_s * 0.3));
	float band = step(0.5, fract(water_depth * 0.08 - time_s * 0.25 + n * 0.5));
	float foam = (1.0 - smoothstep(2.0, 14.0, water_depth)) * mix(0.55, 1.0, band);
	foam *= 1.0 - smoothstep(800.0, 4000.0, dist);
	c = mix(c, col_foam, clamp(foam, 0.0, 1.0));
	ALBEDO = c;
	ROUGHNESS = 1.0;
	// toon glint
	vec3 n_w = normalize(p);
	vec3 v_w = normalize(CAMERA_POSITION_WORLD - wpos);
	vec3 h = normalize(normalize(sun_dir) + v_w);
	float ripple = vnoise(p * 0.02 + vec3(time_s * 0.15)) * 0.3;
	float spec = step(0.985 - ripple * 0.02, dot(n_w, h));
	EMISSION = vec3(spec) * 0.8 * (1.0 - smoothstep(3000.0, 20000.0, dist));
	ALPHA = mix(0.75, 0.95, t);
}

void light() {
	float ndl = dot(NORMAL, LIGHT);
	float lit = smoothstep(-0.05, 0.1, ndl);
	DIFFUSE_LIGHT += mix(vec3(0.35, 0.4, 0.6), vec3(1.0), lit) * LIGHT_COLOR / PI;
}
