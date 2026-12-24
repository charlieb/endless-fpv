shader_type spatial;
render_mode blend_mix, depth_draw_opaque, cull_back;

// Stylized Low-Poly Cel-Shaded Prop Shader (Pines, Boulders, Heather Tufts, Maritime Channel Beacons):
// - Matches terrain cel_bands & Nordic sky shadow palette so props integrate cohesively
// - Uses Mesh COLOR.a to separate untinted materials (bark, beacon stripes = 0.0), emissive lantern (0.5),
//   and per-instance INSTANCE_CUSTOM.rgb tinted foliage/rock (1.0)
// - Screen-space derivative flat normals for crisp low-poly facets

uniform float cel_bands = 3.0;
uniform float wind_sway_strength = 0.04;
uniform vec3 shadow_sky_tint : source_color = vec3(0.38, 0.48, 0.64);
uniform vec3 lantern_emission_color : source_color = vec3(1.0, 0.74, 0.24);

varying vec3 v_world_pos;
varying vec3 v_world_nrm;
varying vec4 v_mesh_col;
varying vec4 v_inst_custom;

void vertex() {
	v_mesh_col = COLOR;
	v_inst_custom = INSTANCE_CUSTOM;

	// Subtle sea-breeze sway on upper tree canopies & heather shrubs (v_mesh_col.a > 0.85)
	vec3 local_v = VERTEX;
	if (v_mesh_col.a > 0.85 && local_v.y > 0.22) {
		float phase = TIME * 1.75 + v_inst_custom.a * 6.2831853;
		float sway = sin(phase) * wind_sway_strength * (local_v.y - 0.22);
		local_v.x += sway;
		local_v.z += sway * 0.6;
	}

	v_world_pos = (MODEL_MATRIX * vec4(local_v, 1.0)).xyz;
	v_world_nrm = normalize((MODEL_MATRIX * vec4(NORMAL, 0.0)).xyz);
	VERTEX = local_v;
}

void fragment() {
	vec3 wp = v_world_pos;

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

	float is_lantern = 1.0 - step(0.18, abs(v_mesh_col.a - 0.5));
	float tint_weight = smoothstep(0.75, 0.98, v_mesh_col.a);

	// Default INSTANCE_CUSTOM is (0,0,0,0) if not using MultiMesh; fall back to neutral white tint
	vec3 inst_tint = (dot(v_inst_custom.rgb, v_inst_custom.rgb) > 0.001) ? v_inst_custom.rgb : vec3(1.0);
	vec3 albedo = mix(v_mesh_col.rgb, v_mesh_col.rgb * inst_tint, tint_weight);

	ALBEDO = clamp(albedo, vec3(0.0), vec3(1.0));
	ROUGHNESS = mix(0.88, 0.25, is_lantern);
	METALLIC = 0.0;
	SPECULAR = 0.14;
	float pulse = 0.85 + 0.30 * sin(TIME * 2.6 + wp.x * 0.03 + wp.z * 0.03);
	EMISSION = lantern_emission_color * (is_lantern * 4.2 * pulse);
	NORMAL = normalize((VIEW_MATRIX * vec4(face_nrm, 0.0)).xyz);
}

void light() {
	float ndotl = dot(NORMAL, LIGHT);
	float lit_raw = clamp(ndotl * 0.5 + 0.5, 0.0, 1.0) * ATTENUATION;

	float bands = max(cel_bands, 2.0);
	float scaled = lit_raw * bands;
	float band_idx = floor(scaled);
	float band_frac = fract(scaled);
	float fw = max(fwidth(scaled), 0.045);
	float stepped = (band_idx + smoothstep(0.5 - fw, 0.5 + fw, band_frac)) / bands;

	vec3 shadow_col = ALBEDO * shadow_sky_tint * 0.46;
	vec3 sunlit_col = ALBEDO * LIGHT_COLOR / PI * 2.55;
	DIFFUSE_LIGHT += mix(shadow_col, sunlit_col, clamp(stepped, 0.0, 1.0));
}
