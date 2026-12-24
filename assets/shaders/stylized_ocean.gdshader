shader_type spatial;
render_mode blend_mix, depth_draw_always, cull_back;

// Stylized Low-Poly Ocean Shader with Bathymetric Shoals, Cel Shoreline Foam, and Facet Wave Optical Flow.

uniform sampler2D depth_texture : hint_depth_texture, repeat_disable, filter_nearest;

uniform float sea_level_m = 0.0;
uniform float wave_height_m = 0.42;
uniform float cel_bands = 3.0;
uniform float facet_contrast = 0.04;

uniform vec3 deep_water_color : source_color = vec3(0.05, 0.21, 0.36);
uniform vec3 mid_water_color : source_color = vec3(0.08, 0.38, 0.54);
uniform vec3 shallow_shoal_color : source_color = vec3(0.16, 0.68, 0.69);
uniform vec3 foam_color : source_color = vec3(0.94, 0.98, 1.00);

varying vec3 v_world_pos;
varying flat float v_wave_hash;

float hash21(vec2 p) {
	vec3 p3 = fract(vec3(p.xyx) * 0.1031);
	p3 += dot(p3, p3.yzx + 33.33);
	return fract((p3.x + p3.y) * p3.z);
}

float sample_swell(vec2 xz, float t) {
	float w1 = sin(xz.x * 0.075 + xz.y * 0.048 + t * 1.35);
	float w2 = sin(-xz.x * 0.052 + xz.y * 0.088 + t * 1.05 + 1.7);
	float w3 = cos(xz.x * 0.14 - xz.y * 0.11 - t * 1.85);
	return (w1 * 0.48 + w2 * 0.34 + w3 * 0.18);
}

void vertex() {
	vec3 wp = (MODEL_MATRIX * vec4(VERTEX, 1.0)).xyz;
	float cam_dist = length(wp.xz - CAMERA_POSITION_WORLD.xz);
	float swell_fade = 1.0 - smoothstep(450.0, 2200.0, cam_dist);
	float swell = sample_swell(wp.xz, TIME) * wave_height_m * swell_fade;

	VERTEX.y += swell;
	wp.y += swell;
	v_world_pos = wp;
	v_wave_hash = hash21(floor(wp.xz * 0.09));
}

void fragment() {
	vec3 wp = v_world_pos;
	float cam_dist = length(wp - CAMERA_POSITION_WORLD);

	// Low-poly wave facet normal
	vec3 dpdx = dFdx(wp);
	vec3 dpdy = dFdy(wp);
	vec3 face_nrm = cross(dpdx, dpdy);
	float n_len = length(face_nrm);
	if (n_len > 1e-6) {
		face_nrm /= n_len;
		if (face_nrm.y < 0.0) {
			face_nrm = -face_nrm;
		}
	} else {
		face_nrm = vec3(0.0, 1.0, 0.0);
	}

	// Reconstruct world-space vertical water depth above submerged island shelves & sea-stack bases
	float vertical_depth_m = 40.0;
	float raw_depth = textureLod(depth_texture, SCREEN_UV, 0.0).r;
	#if CURRENT_RENDERER == RENDERER_COMPATIBILITY
	vec3 ndc = vec3(SCREEN_UV * 2.0 - 1.0, raw_depth * 2.0 - 1.0);
	bool has_seabed = raw_depth < 0.9999;
	#else
	vec3 ndc = vec3(SCREEN_UV * 2.0 - 1.0, raw_depth);
	bool has_seabed = raw_depth > 0.00001;
	#endif

	if (has_seabed) {
		vec4 view_below = INV_PROJECTION_MATRIX * vec4(ndc, 1.0);
		view_below.xyz /= max(abs(view_below.w), 1e-6);
		vec3 world_below = (INV_VIEW_MATRIX * vec4(view_below.xyz, 1.0)).xyz;
		vertical_depth_m = clamp(wp.y - world_below.y, 0.0, 45.0);
	}

	// Bathymetric color bands: deep navy -> mid fjord blue -> turquoise reef shoals
	float shoal_t = 1.0 - smoothstep(1.2, 14.5, vertical_depth_m);
	float mid_t = 1.0 - smoothstep(8.0, 26.0, vertical_depth_m);
	vec3 water_col = mix(deep_water_color, mid_water_color, mid_t);
	water_col = mix(water_col, shallow_shoal_color, shoal_t);

	// Faceted low-poly triangle value contrast for low-deck speed perception
	float near_deck_fade = 1.0 - smoothstep(180.0, 1600.0, cam_dist);
	water_col *= 1.0 + (v_wave_hash - 0.5) * 2.0 * facet_contrast * near_deck_fade;

	// Subtle geometric sea-grid ripple lines close to aircraft for altitude reading over open water
	float ripple_cell = abs(fract(wp.x * 0.05) - 0.5) + abs(fract(wp.z * 0.05) - 0.5);
	float crest_glint = smoothstep(0.92, 0.99, ripple_cell) * (1.0 - smoothstep(60.0, 320.0, cam_dist));
	water_col = mix(water_col, shallow_shoal_color * 1.15, crest_glint * 0.22);

	// Stylized cel-shaded double surf / shoreline foam rings hugging cliffs and sea stacks
	float surf_wave = sin(vertical_depth_m * 2.8 - TIME * 2.4 + sample_swell(wp.xz * 1.6, TIME * 0.7) * 1.8);
	float outer_foam = (1.0 - smoothstep(1.8, 3.6, vertical_depth_m)) * step(0.32, surf_wave);
	float contact_foam = 1.0 - smoothstep(0.0, 1.05, vertical_depth_m);
	float foam_mask = clamp(max(contact_foam, outer_foam * 0.85), 0.0, 1.0);

	vec3 final_col = mix(water_col, foam_color, foam_mask);

	// Gentle grazing-angle sky Fresnel brightening
	vec3 view_dir = normalize(CAMERA_POSITION_WORLD - wp);
	float fresnel = pow(1.0 - clamp(dot(face_nrm, view_dir), 0.0, 1.0), 3.5);
	final_col = mix(final_col, mix(mid_water_color, foam_color, 0.38), fresnel * 0.28 * (1.0 - foam_mask));

	ALBEDO = clamp(final_col, vec3(0.0), vec3(1.0));
	ROUGHNESS = mix(0.24, 0.85, foam_mask);
	METALLIC = 0.04 * (1.0 - foam_mask);
	SPECULAR = 0.45;
	ALPHA = mix(0.90, 1.0, clamp(1.0 - shoal_t * 0.55 + foam_mask, 0.0, 1.0));
	NORMAL = normalize((VIEW_MATRIX * vec4(face_nrm, 0.0)).xyz);
}

void light() {
	float ndotl = dot(NORMAL, LIGHT);
	float lit_raw = clamp(ndotl * 0.5 + 0.5, 0.0, 1.0) * ATTENUATION;
	float bands = max(cel_bands, 2.0);
	float stepped = floor(lit_raw * bands + 0.35) / bands;

	vec3 shadow_col = ALBEDO * vec3(0.45, 0.56, 0.72) * 0.52;
	vec3 sunlit_col = ALBEDO * LIGHT_COLOR / PI * 2.35;
	DIFFUSE_LIGHT += mix(shadow_col, sunlit_col, clamp(stepped, 0.0, 1.0));
}
