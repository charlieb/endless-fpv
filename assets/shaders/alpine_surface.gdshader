shader_type spatial;
render_mode blend_mix, depth_draw_opaque, cull_back, diffuse_burley, specular_schlick_ggx;

// World-space procedural Alpine surface shader (watertight manifold — zero discard holes, zero horizontal stripes):
// - 4-octave 3D fractured granite blocks, dihedral cracks, crevice AO, and true 3D gradient bump normals
// - Scattered talus scree, heather/meadow patchiness, and fine turf grain
// - Fracture-modulated high-altitude snowpack + animated Fresnel-reflective turquoise glacial lake

uniform float lake_level_m = 120.0;
uniform float snowline_m = 820.0;
uniform float treeline_m = 560.0;

uniform vec3 granite_light : source_color = vec3(0.45, 0.46, 0.49);
uniform vec3 granite_mid : source_color = vec3(0.28, 0.29, 0.32);
uniform vec3 granite_crevice : source_color = vec3(0.11, 0.12, 0.15);
uniform vec3 scree_color : source_color = vec3(0.36, 0.35, 0.33);
uniform vec3 meadow_Lush : source_color = vec3(0.21, 0.39, 0.14);
uniform vec3 meadow_heather : source_color = vec3(0.14, 0.24, 0.11);
uniform vec3 dry_tundra_color : source_color = vec3(0.34, 0.33, 0.22);
uniform vec3 snow_color : source_color = vec3(0.94, 0.97, 1.00);
uniform vec3 snow_shadow_tint : source_color = vec3(0.75, 0.84, 0.95);
uniform vec3 lake_shallow_color : source_color = vec3(0.16, 0.62, 0.68);
uniform vec3 lake_deep_color : source_color = vec3(0.04, 0.24, 0.36);

varying vec3 v_world_pos;
varying vec3 v_world_nrm;
varying vec4 v_vert_col;

float hash31(vec3 p) {
	p = fract(p * 0.1031);
	p += dot(p, p.zyx + 31.32);
	return fract((p.x + p.y) * p.z);
}

float value_noise3(vec3 p) {
	vec3 i = floor(p);
	vec3 f = fract(p);
	f = f * f * (3.0 - 2.0 * f);

	float n000 = hash31(i + vec3(0.0, 0.0, 0.0));
	float n100 = hash31(i + vec3(1.0, 0.0, 0.0));
	float n010 = hash31(i + vec3(0.0, 1.0, 0.0));
	float n110 = hash31(i + vec3(1.0, 1.0, 0.0));
	float n001 = hash31(i + vec3(0.0, 0.0, 1.0));
	float n101 = hash31(i + vec3(1.0, 0.0, 1.0));
	float n011 = hash31(i + vec3(0.0, 1.0, 1.0));
	float n111 = hash31(i + vec3(1.0, 1.0, 1.0));

	float nx00 = mix(n000, n100, f.x);
	float nx10 = mix(n010, n110, f.x);
	float nx01 = mix(n001, n101, f.x);
	float nx11 = mix(n011, n111, f.x);

	return mix(mix(nx00, nx10, f.y), mix(nx01, nx11, f.y), f.z);
}

float fbm3(vec3 p) {
	float sum = 0.0;
	float amp = 0.5;
	// Slight 3D axis rotation between octaves prevents axis-aligned grid artifacts
	for (int i = 0; i < 4; i++) {
		sum += amp * value_noise3(p);
		p = vec3(p.x * 1.62 + p.z * 1.24, p.y * 1.98 - p.x * 0.42, -p.x * 1.24 + p.z * 1.62) + vec3(13.1, 7.7, 19.3);
		amp *= 0.5;
	}
	return sum;
}

// Sharp crystalline/blocky ridged noise for fractured Alpine granite (0 = sharp dark crack, 1 = raised rock face)
float rock_fracture(vec3 p) {
	vec3 w = p + vec3(value_noise3(p * 0.45) - 0.5) * 1.35;
	float r1 = 1.0 - abs(value_noise3(w) * 2.0 - 1.0);
	vec3 w2 = vec3(w.x * 1.55 - w.y * 1.15, w.x * 1.15 + w.y * 1.55, w.z * 2.05) + vec3(7.3, 15.1, 4.9);
	float r2 = 1.0 - abs(value_noise3(w2) * 2.0 - 1.0);
	return clamp(pow(r1, 0.75) * 0.65 + pow(r2, 0.85) * 0.35, 0.0, 1.0);
}

// Combined multi-scale rock relief heightfield used for both crevice shading and 3D bump normal derivatives
float sample_rock_relief(vec3 wp, float micro_w, float meso_w) {
	float macro_blocks = rock_fracture(wp * 0.038);          // ~26m buttress joints
	float meso_blocks = rock_fracture(wp * 0.19) * meso_w;   // ~5.2m angular boulder facets
	float close_cracks = rock_fracture(wp * 0.88) * micro_w; // ~1.1m fractures & ledges
	float fine_grit = (value_noise3(wp * 3.4) - 0.5) * 0.25 * micro_w; // ~0.3m mineral grit
	return macro_blocks * 0.48 + meso_blocks * 0.34 + close_cracks * 0.18 + fine_grit;
}

void vertex() {
	v_world_pos = (MODEL_MATRIX * vec4(VERTEX, 1.0)).xyz;
	v_world_nrm = normalize((MODEL_MATRIX * vec4(NORMAL, 0.0)).xyz);
	v_vert_col = COLOR;
}

void fragment() {
	vec3 wp = v_world_pos;
	vec3 wn = normalize(v_world_nrm);
	float cam_dist = length(wp - CAMERA_POSITION_WORLD);

	float micro_fade = 1.0 - smoothstep(90.0, 380.0, cam_dist);
	float meso_fade = 1.0 - smoothstep(650.0, 3800.0, cam_dist);

	// vertex COLOR.b carries lake_depth_factor [0..1]; COLOR.g carries alpine stream / waterfall foam [0..1]
	bool is_lake = (wp.y <= lake_level_m + 0.22) && (wn.y > 0.985) && (v_vert_col.b > 0.05);
	float stream_factor = clamp(v_vert_col.g, 0.0, 1.0);

	if (is_lake) {
		float depth_t = clamp(v_vert_col.b, 0.0, 1.0);
		vec3 water_col = mix(lake_shallow_color, lake_deep_color, smoothstep(0.05, 0.78, depth_t));

		vec2 uv1 = wp.xz * 0.85 + vec2(TIME * 0.22, -TIME * 0.16);
		vec2 uv2 = wp.xz * 0.28 + vec2(-TIME * 0.11, TIME * 0.19);
		float w1 = value_noise3(vec3(uv1.x, 0.0, uv1.y));
		float w2 = value_noise3(vec3(uv2.x, 3.7, uv2.y));
		float wave_dx = (w1 - 0.5) * 0.055 * micro_fade + (w2 - 0.5) * 0.030 * meso_fade;
		float wave_dz = (value_noise3(vec3(uv1.y, 8.1, uv1.x)) - 0.5) * 0.055 * micro_fade;

		vec3 water_world_nrm = normalize(vec3(wave_dx, 1.0, wave_dz));
		ALBEDO = water_col;
		ROUGHNESS = mix(0.06, 0.18, 1.0 - micro_fade);
		METALLIC = 0.14;
		SPECULAR = 0.78;
		NORMAL = normalize((VIEW_MATRIX * vec4(water_world_nrm, 0.0)).xyz);
	} else {
		float steepness = 1.0 - clamp(wn.y, 0.0, 1.0);

		// 1. 4-Scale Fractured Alpine Granite (zero horizontal sine bands!)
		float r_center = sample_rock_relief(wp, micro_fade, meso_fade);
		float macro_tone = fbm3(wp * 0.014);
		float crevice_ao = smoothstep(0.18, 0.58, r_center);

		vec3 rock_col = mix(granite_crevice, granite_mid, crevice_ao);
		rock_col = mix(rock_col, granite_light, smoothstep(0.55, 0.88, r_center + (macro_tone - 0.5) * 0.28));

		// 2. Meadow, Heather, Alpine Tundra & Scattered Talus Scree Stones
		float patch_macro = fbm3(wp * 0.045);
		float patch_meso = fbm3(wp * 0.32);
		float turf_fine = value_noise3(wp * 1.9);

		vec3 veg_col = mix(meadow_heather, meadow_Lush, smoothstep(0.32, 0.70, patch_macro * 0.65 + patch_meso * 0.35));
		float tundra_alt_t = smoothstep(treeline_m - 90.0, treeline_m + 130.0, wp.y);
		veg_col = mix(veg_col, dry_tundra_color, tundra_alt_t * 0.68);
		veg_col *= mix(1.0, 0.82 + 0.36 * turf_fine, micro_fade);

		// Scatter rocky scree & erratics on moderately sloped meadow edges and high tundra
		float scree_pebbles = value_noise3(wp * 0.85) * 0.6 + value_noise3(wp * 2.7) * 0.4;
		float scree_zone = smoothstep(0.08, 0.24, steepness) * 0.55 + tundra_alt_t * 0.45;
		float scree_mask = smoothstep(0.68 - scree_zone * 0.25, 0.82 - scree_zone * 0.20, scree_pebbles);
		vec3 ground_col = mix(veg_col, mix(scree_color, rock_col, 0.5), scree_mask);

		// Steep cliffs expose bare fractured granite
		float cliff_mask = smoothstep(0.15, 0.35, steepness);
		vec3 base_col = mix(ground_col, rock_col, cliff_mask);

		// Wet shoreline shingle band right above lake water
		float shore_h = wp.y - lake_level_m;
		if (shore_h >= 0.0 && shore_h < 3.6) {
			float shingle_t = 1.0 - smoothstep(0.5, 3.3, shore_h);
			float wet_t = 1.0 - smoothstep(0.0, 1.2, shore_h);
			base_col = mix(base_col, scree_color * (0.80 + 0.38 * turf_fine), shingle_t * (1.0 - cliff_mask * 0.5));
			base_col *= mix(1.0, 0.60, wet_t);
		}

		// 3. Fracture-Modulated High-Altitude Snowpack (clings to bowls/gullies; sheds off craggy granite ribs)
		float couloir_snow_bonus = (v_vert_col.r - 0.5) * 185.0;
		float snow_alt_noise = (macro_tone - 0.5) * 110.0 + (r_center - 0.5) * 38.0;
		float eff_snow_h = wp.y + couloir_snow_bonus + snow_alt_noise;
		float snow_alt_mask = smoothstep(snowline_m - 50.0, snowline_m + 70.0, eff_snow_h);
		float snow_slope_hold = 1.0 - smoothstep(0.32, 0.54, steepness);
		// Pocket snow caught in rock crevices high on peaks
		float pocket_snow = (1.0 - crevice_ao) * smoothstep(snowline_m + 60.0, snowline_m + 260.0, wp.y) * (1.0 - smoothstep(0.50, 0.76, steepness)) * 0.65;
		float snow_mask = clamp(snow_alt_mask * snow_slope_hold + pocket_snow, 0.0, 1.0);

		float snow_drift = fbm3(vec3(wp.x * 0.22, wp.y * 0.15, wp.z * 0.35));
		vec3 final_snow = mix(snow_shadow_tint, snow_color, smoothstep(0.28, 0.72, snow_drift));
		vec3 col = mix(base_col, final_snow, snow_mask);

		// Meadow meltwater creek & sheer cliff-brink whitewater waterfall streak
		if (stream_factor > 0.04) {
			float flow_anim = value_noise3(vec3(wp.x * 1.4, wp.y * 0.55 + TIME * 3.8, wp.z * 1.4 + TIME * 1.6));
			float is_waterfall = smoothstep(0.18, 0.48, steepness);
			vec3 creek_col = mix(lake_shallow_color * 0.85, vec3(0.88, 0.95, 0.99), clamp(is_waterfall * 0.75 + flow_anim * 0.45, 0.0, 1.0));
			col = mix(col, creek_col, smoothstep(0.05, 0.55, stream_factor));
		}

		// 4. True 3D Central-Difference Bump Normal (crisp sunlight relief on rock blocks, turf, & snow drifts)
		float eps = mix(0.95, 0.28, micro_fade);
		float rx = sample_rock_relief(wp + vec3(eps, 0.0, 0.0), micro_fade, meso_fade);
		float ry = sample_rock_relief(wp + vec3(0.0, eps, 0.0), micro_fade, meso_fade);
		float rz = sample_rock_relief(wp + vec3(0.0, 0.0, eps), micro_fade, meso_fade);
		vec3 rock_grad = vec3(r_center - rx, r_center - ry, r_center - rz) / eps;

		float rock_bump_weight = mix(0.18, 0.68, cliff_mask) * (0.35 + 0.65 * max(meso_fade, micro_fade));
		float bump_weight = mix(rock_bump_weight, 0.08 * meso_fade, snow_mask);
		vec3 tangent_grad = rock_grad - wn * dot(rock_grad, wn);
		vec3 perturbed_wn = normalize(wn + tangent_grad * bump_weight);

		ALBEDO = col;
		float surf_rough = mix(mix(0.86, 0.94, cliff_mask), 0.50, snow_mask);
		ROUGHNESS = mix(surf_rough, 0.14, smoothstep(0.1, 0.7, stream_factor));
		METALLIC = 0.01;
		SPECULAR = mix(0.32, 0.64, snow_mask);
		NORMAL = normalize((VIEW_MATRIX * vec4(perturbed_wn, 0.0)).xyz);
	}
}
