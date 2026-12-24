shader_type spatial;
render_mode blend_mix, depth_draw_opaque, cull_back;

// Stylized Low-Poly Faceted / Cel Terrain Shader for Archipelago & Sea Stacks:
// - Screen-space derivative face normals for crisp low-poly facets without duplicate vertices
// - Provoking-vertex flat triangle jitter + anti-aliased elevation contours for FPV optical flow
// - Slope / altitude / cavity Nordic palette + stepped cel lighting

uniform float sea_level_m = 0.0;
uniform float snowline_m = 250.0;
uniform float cel_bands = 3.0;
uniform float facet_contrast = 0.045;
uniform float contour_line_strength = 0.15;

uniform vec3 seabed_color : source_color = vec3(0.06, 0.19, 0.26);
uniform vec3 beach_sand_color : source_color = vec3(0.76, 0.71, 0.58);
uniform vec3 tidal_rock_color : source_color = vec3(0.14, 0.16, 0.20);
uniform vec3 cliff_basalt_dark : source_color = vec3(0.20, 0.23, 0.28);
uniform vec3 cliff_basalt_light : source_color = vec3(0.33, 0.36, 0.42);
uniform vec3 coastal_turf_color : source_color = vec3(0.20, 0.47, 0.24);
uniform vec3 highland_heather_color : source_color = vec3(0.46, 0.43, 0.23);
uniform vec3 snow_color : source_color = vec3(0.95, 0.97, 1.00);
uniform vec3 shadow_sky_tint : source_color = vec3(0.38, 0.48, 0.64);

varying vec3 v_world_pos;
varying vec3 v_world_nrm;
varying vec4 v_vert_col;
varying flat float v_facet_hash;

float hash21(vec2 p) {
	vec3 p3 = fract(vec3(p.xyx) * 0.1031);
	p3 += dot(p3, p3.yzx + 33.33);
	return fract((p3.x + p3.y) * p3.z);
}

void vertex() {
	vec3 wp = (MODEL_MATRIX * vec4(VERTEX, 1.0)).xyz;
	v_world_pos = wp;
	v_world_nrm = normalize((MODEL_MATRIX * vec4(NORMAL, 0.0)).xyz);
	v_vert_col = COLOR;
	v_facet_hash = hash21(floor(wp.xz * 0.37 + vec2(wp.y * 0.19)));
}

void fragment() {
	vec3 wp = v_world_pos;
	float alt = wp.y - sea_level_m;
	float cam_dist = length(wp - CAMERA_POSITION_WORLD);

	// Compute true geometric triangle normal in world space
	vec3 dpdx = dFdx(wp);
	vec3 dpdy = dFdy(wp);
	vec3 face_nrm = cross(dpdx, dpdy);
	float n_len = length(face_nrm);
	if (n_len > 1e-6) {
		face_nrm /= n_len;
		if (dot(face_nrm, v_world_nrm) < 0.0) {
			face_nrm = -face_nrm;
		}
	} else {
		face_nrm = normalize(v_world_nrm);
	}

	float up_dot = clamp(face_nrm.y, 0.0, 1.0);
	float stack_mask = v_vert_col.g;
	float cavity = v_vert_col.b; // < 0.5 concave gully, > 0.5 convex ridge crest

	// Base meadow -> highland tundra gradient
	float highland_t = smoothstep(85.0, snowline_m * 0.88, alt);
	vec3 turf = mix(coastal_turf_color, highland_heather_color, highland_t);

	// Sheltered sandy/shingle coves on low, flat coastal margins
	float beach_t = (1.0 - smoothstep(1.5, 8.0, alt)) * smoothstep(0.82, 0.94, up_dot) * (1.0 - stack_mask);
	vec3 gentle_ground = mix(turf, beach_sand_color, beach_t);

	// Crisp basalt cliff facets & sea stacks
	float crest_boost = smoothstep(0.42, 0.68, cavity);
	vec3 cliff_col = mix(cliff_basalt_dark, cliff_basalt_light, crest_boost);
	float cliff_slope_threshold = mix(0.70, 0.82, stack_mask);
	float is_cliff = 1.0 - smoothstep(cliff_slope_threshold - 0.07, cliff_slope_threshold + 0.05, up_dot);
	vec3 land_col = mix(gentle_ground, cliff_col, is_cliff);

	// Dark wet intertidal basalt band right above water
	float tidal_t = (1.0 - smoothstep(0.4, 4.8, alt)) * (1.0 - beach_t * 0.85);
	land_col = mix(land_col, tidal_rock_color, tidal_t * 0.82);

	// Crisp alpine snowcaps on high island peaks (excluding sheer vertical overhangs)
	float snow_alt_t = smoothstep(snowline_m - 22.0, snowline_m + 28.0, alt);
	float snow_slope_t = smoothstep(0.50, 0.66, up_dot);
	land_col = mix(land_col, snow_color, snow_alt_t * snow_slope_t);

	// Underwater submarine shelf tint
	float sub_t = 1.0 - smoothstep(-3.0, 0.3, alt);
	vec3 col = mix(land_col, seabed_color, sub_t);

	// Gully cavity darkening & ridge crest pop
	float ao_factor = mix(0.84, 1.08, clamp(cavity, 0.0, 1.0));
	col *= ao_factor;

	// Deterministic per-triangle flat brightness pop (optical flow on uniform surfaces)
	float facet_pop = 1.0 + (v_facet_hash - 0.5) * 2.0 * facet_contrast;
	col *= facet_pop;

	// Subtle distance-faded topographic elevation contours for low-altitude speed & climb cues
	if (contour_line_strength > 0.001 && alt > 0.6) {
		float contour_fade = (1.0 - smoothstep(260.0, 1350.0, cam_dist)) * (1.0 - sub_t);
		float fw = max(fwidth(alt), 0.025);
		float minor_d = abs(fract(alt / 15.0 + 0.5) - 0.5) * 15.0;
		float major_d = abs(fract(alt / 75.0 + 0.5) - 0.5) * 75.0;
		float minor_line = 1.0 - smoothstep(0.0, fw * 1.4, minor_d);
		float major_line = 1.0 - smoothstep(0.0, fw * 1.9, major_d);
		float line_mask = clamp(minor_line * 0.45 + major_line * 0.9, 0.0, 1.0);
		col = mix(col, col * 0.72, line_mask * contour_line_strength * contour_fade);
	}

	ALBEDO = clamp(col, vec3(0.0), vec3(1.0));
	ROUGHNESS = 0.92;
	METALLIC = 0.0;
	SPECULAR = 0.12;
	NORMAL = normalize((VIEW_MATRIX * vec4(face_nrm, 0.0)).xyz);
}

void light() {
	float ndotl = dot(NORMAL, LIGHT);
	float lit_raw = clamp(ndotl * 0.5 + 0.5, 0.0, 1.0) * ATTENUATION;

	// Anti-aliased cel quantization bands
	float bands = max(cel_bands, 2.0);
	float scaled = lit_raw * bands;
	float band_idx = floor(scaled);
	float band_frac = fract(scaled);
	float fw = max(fwidth(scaled), 0.04);
	float stepped = (band_idx + smoothstep(0.5 - fw, 0.5 + fw, band_frac)) / bands;

	vec3 shadow_col = ALBEDO * shadow_sky_tint * 0.45;
	vec3 sunlit_col = ALBEDO * LIGHT_COLOR / PI * 2.55;
	DIFFUSE_LIGHT += mix(shadow_col, sunlit_col, clamp(stepped, 0.0, 1.0));
}
