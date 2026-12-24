class_name ArchipelagoTopographySampler
extends ITopographySampler
## Stateless Lofoten / Faroe Archipelago, Sea-Stack, Sea-Arch & Sea-Cave heightfield sampler:
## - Domain-warped island massifs split by narrow meandering fjord straits
## - Nyquist band-limited hyperbolic smooth-abs + gradient-damped ridges (eliminates sawtooth grid spikes)
## - Coastal cliff S-curve quantization + basalt strata terraces + sheltered coves
## - 2D modifier integration for 3D offshore Sea Arches & fly-through Coastal Sea-Cave Tunnels

const SUBMARINE_SHELF_DEPTH_M: float = 22.0
const GRADIENT_EPS_BASE_M: float = 9.0
const TERRACE_STEP_M: float = 28.0
const OCTAVE_ROT_COS: float = 0.7986355 # cos(37 deg)
const OCTAVE_ROT_SIN: float = 0.6018150 # sin(37 deg)
const OCTAVE_LACUNARITY: float = 2.04
const STACK_JITTER_MAX: float = 0.28
const LAUNCH_PITCH_DEG: float = -3.0
const SPAWN_SEARCH_RADII_M: Array[float] = [0.0, 260.0, 540.0, 860.0]
const SPAWN_HEADING_COUNT: int = 12

var _cfg: ArchipelagoConfig = ArchipelagoConfig.new()
var _seed: int = 7071
var _feature_gen: ArchipelagoFeatureGenerator = ArchipelagoFeatureGenerator.new()

var _warp_noise_x: FastNoiseLite
var _warp_noise_z: FastNoiseLite
var _continent_noise: FastNoiseLite
var _fjord_noise: FastNoiseLite
var _ridge_noise: FastNoiseLite
var _cove_noise: FastNoiseLite
var _detail_noise: FastNoiseLite


func get_sampler_id() -> StringName:
	return &"lofoten_archipelago"


func get_feature_generator() -> ArchipelagoFeatureGenerator:
	return _feature_gen


func configure(world_config: Resource, active_seed: int) -> void:
	if world_config is ArchipelagoConfig:
		_cfg = world_config as ArchipelagoConfig
	else:
		_cfg = ArchipelagoConfig.new()
	_seed = active_seed

	var inv_scale: float = 1.0 / maxf(_cfg.island_scale_m, 250.0)

	_warp_noise_x = FastNoiseLite.new()
	_warp_noise_x.seed = _seed ^ 0x13579BDF
	_warp_noise_x.noise_type = FastNoiseLite.TYPE_SIMPLEX_SMOOTH
	_warp_noise_x.frequency = inv_scale * 0.72
	_warp_noise_x.fractal_type = FastNoiseLite.FRACTAL_FBM
	_warp_noise_x.fractal_octaves = 2

	_warp_noise_z = FastNoiseLite.new()
	_warp_noise_z.seed = _seed ^ 0x2468ACE1
	_warp_noise_z.noise_type = FastNoiseLite.TYPE_SIMPLEX_SMOOTH
	_warp_noise_z.frequency = inv_scale * 0.72
	_warp_noise_z.fractal_type = FastNoiseLite.FRACTAL_FBM
	_warp_noise_z.fractal_octaves = 2

	_continent_noise = FastNoiseLite.new()
	_continent_noise.seed = _seed ^ 0x5A3C9E71
	_continent_noise.noise_type = FastNoiseLite.TYPE_SIMPLEX_SMOOTH
	_continent_noise.frequency = inv_scale
	_continent_noise.fractal_type = FastNoiseLite.FRACTAL_FBM
	_continent_noise.fractal_octaves = 3
	_continent_noise.fractal_gain = 0.48

	_fjord_noise = FastNoiseLite.new()
	_fjord_noise.seed = _seed ^ 0x6B8D4F23
	_fjord_noise.noise_type = FastNoiseLite.TYPE_SIMPLEX_SMOOTH
	_fjord_noise.frequency = inv_scale * 1.18
	_fjord_noise.fractal_type = FastNoiseLite.FRACTAL_NONE

	_ridge_noise = FastNoiseLite.new()
	_ridge_noise.seed = _seed ^ 0x3F19C2A7
	_ridge_noise.noise_type = FastNoiseLite.TYPE_SIMPLEX_SMOOTH
	_ridge_noise.frequency = inv_scale * 1.85
	_ridge_noise.fractal_type = FastNoiseLite.FRACTAL_NONE

	_cove_noise = FastNoiseLite.new()
	_cove_noise.seed = _seed ^ 0x71E2A49D
	_cove_noise.noise_type = FastNoiseLite.TYPE_SIMPLEX_SMOOTH
	_cove_noise.frequency = inv_scale * 2.6
	_cove_noise.fractal_type = FastNoiseLite.FRACTAL_NONE

	_detail_noise = FastNoiseLite.new()
	_detail_noise.seed = _seed ^ 0x4D9B17C5
	_detail_noise.noise_type = FastNoiseLite.TYPE_SIMPLEX_SMOOTH
	_detail_noise.frequency = 0.011
	_detail_noise.fractal_type = FastNoiseLite.FRACTAL_NONE

	_feature_gen.configure(_cfg, _seed)


func get_sea_level_m() -> float:
	return _cfg.sea_level_m


func sample_base_continental_xz(x: float, z: float) -> float:
	return _sample_continental(x, z)


func sample_base_land_elevation_no_features_xz(x: float, z: float) -> float:
	var cont: float = _sample_continental(x, z)
	return _compute_base_island_or_shelf(x, z, cont)


func sample_raw_elevation_xz(x: float, z: float) -> float:
	var cont: float = _sample_continental(x, z)
	var sea: float = _cfg.sea_level_m
	var base_elev: float = _compute_base_island_or_shelf(x, z, cont)

	# Apply 2D landmark modifiers (arch reef shoals / stack suppression & sea-cave fly-through water trenches)
	var mod: Dictionary = _feature_gen.apply_2d_modifiers(x, z, base_elev, sea, self)
	base_elev = float(mod["elevation"])
	var stack_suppress: float = float(mod["suppress_stacks"])

	# Offshore & strait sea stacks (suppressed cleanly inside sea-arch windows & cave channels)
	if stack_suppress < 0.99 and _cfg.sea_stack_density > 0.001 and cont > -0.38 and cont < 0.18:
		var stack_h: float = _sample_sea_stack_height(x, z, cont) * (1.0 - stack_suppress)
		if stack_h > 0.0:
			base_elev = maxf(base_elev, sea - 4.0 + stack_h)

	return base_elev


func sample_stack_mask_xz(x: float, z: float) -> float:
	var cont: float = _sample_continental(x, z)
	if _cfg.sea_stack_density <= 0.001 or cont <= -0.38 or cont >= 0.18:
		return 0.0
	var sh: float = _sample_sea_stack_height(x, z, cont)
	return clampf(sh / maxf(_cfg.sea_stack_max_height_m, 1.0), 0.0, 1.0)


func sample_scatter_surface_xz(x: float, z: float) -> float:
	var raw_elev: float = sample_raw_elevation_xz(x, z)
	return _feature_gen.sample_roof_or_ground_for_scatter(x, z, raw_elev, _cfg.sea_level_m, self)


func get_features_for_chunk(cx: int, cz: int, chunk_size_m: float) -> Array[Dictionary]:
	return _feature_gen.get_features_owned_by_chunk(cx, cz, chunk_size_m, self)


func build_feature_geometry(feat: Dictionary, build_collision: bool) -> Dictionary:
	return _feature_gen.build_feature_geometry(feat, build_collision, self)


func find_scenic_spawn(_fallback: Transform3D, launch_speed_mps: float) -> Dictionary:
	var sea: float = _cfg.sea_level_m
	var launch_y: float = sea + _cfg.launch_altitude_m
	var best_origin := Vector3(0.0, launch_y, 0.0)
	var best_yaw_rad: float = 0.0
	var best_score: float = -1.0e9

	# Collect nearby 3D Sea Arches & Sea Caves so launch headings naturally frame exciting fly-throughs
	var nearby_landmarks: Array[Dictionary] = []
	var scan_cs: float = maxf(_cfg.chunk_size_m, 400.0)
	for lcz in range(-4, 5):
		for lcx in range(-4, 5):
			var c_feats: Array[Dictionary] = get_features_for_chunk(lcx, lcz, scan_cs)
			for cf in c_feats:
				nearby_landmarks.append(cf)

	for radius in SPAWN_SEARCH_RADII_M:
		var ring_samples: int = 1 if radius <= 0.1 else SPAWN_HEADING_COUNT
		for r_idx in range(ring_samples):
			var pos_ang: float = TAU * float(r_idx) / float(ring_samples)
			var cx: float = cos(pos_ang) * radius
			var cz: float = sin(pos_ang) * radius
			var ground_here: float = sample_surface_height_xz(cx, cz)
			var clearance_here: float = launch_y - ground_here
			if clearance_here < 38.0:
				continue

			var water_bonus: float = 25.0 if ground_here <= sea + 1.5 else 0.0

			for h_idx in range(SPAWN_HEADING_COUNT):
				var yaw_rad: float = TAU * float(h_idx) / float(SPAWN_HEADING_COUNT)
				var fwd_x: float = -sin(yaw_rad)
				var fwd_z: float = -cos(yaw_rad)

				var corridor_safe: bool = true
				for d_near in [90.0, 200.0, 340.0, 480.0]:
					var nh: float = sample_surface_height_xz(cx + fwd_x * d_near, cz + fwd_z * d_near)
					if nh > launch_y - 24.0:
						corridor_safe = false
						break
				if not corridor_safe:
					continue

				var vista_relief: float = 0.0
				var lateral_relief: float = 0.0
				var right_x: float = cos(yaw_rad)
				var right_z: float = -sin(yaw_rad)
				for d_far in [700.0, 1150.0, 1650.0, 2200.0]:
					var fx: float = cx + fwd_x * d_far
					var fz: float = cz + fwd_z * d_far
					var fh_center: float = sample_surface_height_xz(fx, fz) - sea
					var fh_left: float = sample_surface_height_xz(fx - right_x * 240.0, fz - right_z * 240.0) - sea
					var fh_right: float = sample_surface_height_xz(fx + right_x * 240.0, fz + right_z * 240.0) - sea
					vista_relief += maxf(fh_center, maxf(fh_left, fh_right))
					lateral_relief += (fh_left + fh_right) * 0.5

				var landmark_bonus: float = 0.0
				var fwd_2d := Vector2(fwd_x, fwd_z)
				for lm in nearby_landmarks:
					var lm_pos: Vector2 = lm["pos_xz"]
					var to_lm: Vector2 = lm_pos - Vector2(cx, cz)
					var dist_lm: float = to_lm.length()
					if dist_lm < 420.0 or dist_lm > 2100.0:
						continue
					var cone_dot: float = (to_lm / dist_lm).dot(fwd_2d)
					if cone_dot > 0.84:
						landmark_bonus += 240.0 * cone_dot

				var score: float = water_bonus + vista_relief * 0.8 + lateral_relief * 0.4 + landmark_bonus - radius * 0.06
				if score > best_score:
					best_score = score
					best_origin = Vector3(cx, launch_y, cz)
					best_yaw_rad = yaw_rad

	var basis := Basis.from_euler(Vector3(deg_to_rad(LAUNCH_PITCH_DEG), best_yaw_rad, 0.0))
	var spawn_xf := Transform3D(basis, best_origin)
	var vel: Vector3 = -spawn_xf.basis.z.normalized() * maxf(launch_speed_mps, 12.0)
	return {
		"transform": spawn_xf,
		"velocity": vel,
	}


func _compute_base_island_or_shelf(x: float, z: float, cont: float) -> float:
	var sea: float = _cfg.sea_level_m
	if cont <= 0.0:
		var shelf_t: float = clampf(-cont / 0.34, 0.0, 1.0)
		return sea - SUBMARINE_SHELF_DEPTH_M * _smooth01(shelf_t)

	var t_inland: float = clampf(cont / 0.56, 0.0, 1.0)
	var cove_raw: float = _cove_noise.get_noise_2d(x, z) * 0.5 + 0.5
	var local_cliff: float = clampf(
		_cfg.coastal_cliff_steepness * lerpf(0.35, 1.22, _smooth01(cove_raw)),
		0.0,
		1.0
	)

	var cliff_profile: float = _smooth_range(0.0, 0.16, t_inland) * 0.36 + _smooth_range(0.14, 0.88, t_inland) * 0.64
	var gentle_profile: float = pow(t_inland, 1.15)
	var island_envelope: float = lerpf(gentle_profile, cliff_profile, local_cliff)

	var spine_h: float = _sample_damped_alpine_ridge(x, z)
	var raw_land_h: float = island_envelope * (28.0 + _cfg.peak_relief_m * spine_h)

	if _cfg.terrace_strength > 0.001:
		var step_phase: float = raw_land_h / TERRACE_STEP_M
		var step_base: float = floorf(step_phase)
		var step_frac: float = step_phase - step_base
		var terraced_h: float = (step_base + _smooth_range(0.28, 0.86, step_frac)) * TERRACE_STEP_M
		var shoulder_mask: float = (1.0 - _smooth_range(0.55, 0.95, spine_h)) * local_cliff
		raw_land_h = lerpf(raw_land_h, terraced_h, _cfg.terrace_strength * shoulder_mask)

	return sea + raw_land_h


func _sample_continental(x: float, z: float) -> float:
	var warp_amp: float = _cfg.island_scale_m * 0.28
	var wx: float = x + _warp_noise_x.get_noise_2d(x, z) * warp_amp
	var wz: float = z + _warp_noise_z.get_noise_2d(x, z) * warp_amp

	var macro: float = _continent_noise.get_noise_2d(wx, wz)
	var coverage_bias: float = (_cfg.land_coverage - 0.5) * 1.25

	var fjord_dist: float = absf(_fjord_noise.get_noise_2d(wx + 410.0, wz - 270.0))
	var fjord_cut: float = (1.0 - _smooth_range(0.0, maxf(_cfg.fjord_channel_width, 0.04), fjord_dist)) * 0.48

	return macro + coverage_bias - fjord_cut


func _sample_damped_alpine_ridge(x: float, z: float) -> float:
	# 1. Domain-warp ridge coordinates so mountain spines bend & branch organically instead of running in lines
	var spine_warp_m: float = _cfg.island_scale_m * 0.16
	var px: float = x + _warp_noise_x.get_noise_2d(x * 1.45 + 730.0, z * 1.45 - 510.0) * spine_warp_m
	var pz: float = z + _warp_noise_z.get_noise_2d(x * 1.45 - 390.0, z * 1.45 + 820.0) * spine_warp_m

	# 2. Spatially vary crest roundness (some crisp alpine horns, some weathered rounded massifs)
	var char_01: float = _cove_noise.get_noise_2d(x * 0.55 + 910.0, z * 0.55 - 470.0) * 0.5 + 0.5
	var base_round_eps: float = maxf(_cfg.ridge_roundness, 0.002)
	var local_round_eps: float = lerpf(base_round_eps * 0.45, base_round_eps * 2.5, _smooth01(char_01))

	# 3. Along-spine undulation breaks uniform ridge walls into distinct hero summits and fly-through cols/saddles
	var saddle_wave: float = _fjord_noise.get_noise_2d(px * 0.82 - 640.0, pz * 0.82 + 520.0) * 0.5 + 0.5
	var crest_undulation: float = lerpf(0.54, 1.16, _smooth01(saddle_wave))

	var amp: float = 0.54
	var sum_h: float = 0.0
	var norm_w: float = 0.0
	var grad_x: float = 0.0
	var grad_z: float = 0.0
	var eps: float = GRADIENT_EPS_BASE_M
	var damp_k: float = _cfg.gradient_damping
	var oct_round_eps: float = local_round_eps

	for oct in range(4):
		var r0: float = _ridged_val(px, pz, oct_round_eps)
		if oct < 3 and damp_k > 0.001:
			var rx: float = _ridged_val(px + eps, pz, oct_round_eps)
			var rz: float = _ridged_val(px, pz + eps, oct_round_eps)
			grad_x += (rx - r0) / eps * amp * 120.0
			grad_z += (rz - r0) / eps * amp * 120.0

		var damp: float = 1.0 / (1.0 + damp_k * (grad_x * grad_x + grad_z * grad_z))
		sum_h += amp * r0 * damp
		norm_w += amp

		var rx_p: float = (px * OCTAVE_ROT_COS - pz * OCTAVE_ROT_SIN) * OCTAVE_LACUNARITY + 137.3
		var rz_p: float = (px * OCTAVE_ROT_SIN + pz * OCTAVE_ROT_COS) * OCTAVE_LACUNARITY - 91.7
		px = rx_p
		pz = rz_p
		amp *= 0.50
		eps *= 0.58
		# Band-limit higher octaves relative to mesh spacing so fine octaves never alias into sawtooth spikes
		oct_round_eps = minf(oct_round_eps * 2.35, 0.45)

	return clampf((sum_h / maxf(norm_w, 0.001)) * crest_undulation, 0.0, 1.0)


func _ridged_val(px: float, pz: float, round_eps: float) -> float:
	# Hyperbolic smooth-abs: C^infinity rounded crest eliminates grid-sampling Moire spikes
	var raw: float = _ridge_noise.get_noise_2d(px, pz)
	var max_v: float = sqrt(1.0 + round_eps)
	var min_v: float = sqrt(round_eps)
	var smooth_abs: float = sqrt(raw * raw + round_eps)
	var r: float = clampf((max_v - smooth_abs) / maxf(max_v - min_v, 0.001), 0.0, 1.0)
	return r * (0.36 + 0.64 * r)


func _sample_sea_stack_height(x: float, z: float, continental: float) -> float:
	var cell_m: float = maxf(_cfg.sea_stack_cell_size_m, 80.0)
	var gx: float = x / cell_m
	var gz: float = z / cell_m

	var bx: int = int(floorf(gx - 0.5))
	var bz: int = int(floorf(gz - 0.5))

	var coastal_band: float = _smooth_range(-0.38, -0.18, continental) * (1.0 - _smooth_range(0.04, 0.18, continental))
	if coastal_band <= 0.001:
		return 0.0

	var rock_warp: float = _detail_noise.get_noise_2d(x * 1.4, z * 1.4) * 0.22
	var best_h: float = 0.0

	for dz in range(2):
		var cz: int = bz + dz
		for dx in range(2):
			var cx: int = bx + dx
			var h_spawn: float = _cell_hash(cx, cz, 11)
			if h_spawn > _cfg.sea_stack_density * coastal_band:
				continue

			var jx: float = (_cell_hash(cx, cz, 23) * 2.0 - 1.0) * STACK_JITTER_MAX
			var jz: float = (_cell_hash(cx, cz, 37) * 2.0 - 1.0) * STACK_JITTER_MAX
			var fx: float = (float(cx) + 0.5 + jx) * cell_m
			var fz: float = (float(cz) + 0.5 + jz) * cell_m

			var ddx: float = x - fx
			var ddz: float = z - fz
			var dist_m: float = sqrt(ddx * ddx + ddz * ddz) * (1.0 + rock_warp)

			var radius_t: float = _cell_hash(cx, cz, 53)
			var stack_radius_m: float = lerpf(16.0, minf(52.0, cell_m * 0.24), radius_t)
			if dist_m >= stack_radius_m:
				continue

			var height_t: float = _cell_hash(cx, cz, 71)
			var is_spire: bool = _cell_hash(cx, cz, 89) > 0.45
			var peak_m: float = _cfg.sea_stack_max_height_m * lerpf(0.32, 1.0, height_t * height_t)

			var radial_u: float = dist_m / stack_radius_m
			var profile: float = 0.0
			if is_spire:
				profile = (1.0 - _smooth_range(0.16, 1.0, radial_u)) * (1.0 - radial_u * 0.32)
			else:
				profile = 1.0 - _smooth_range(0.46, 1.0, radial_u)

			var candidate_h: float = peak_m * pow(clampf(profile, 0.0, 1.0), 0.72)
			if candidate_h > best_h:
				best_h = candidate_h

	return best_h


func _cell_hash(cx: int, cz: int, salt: int) -> float:
	var n: int = (cx * 374761393) ^ (cz * 668265263) ^ ((_seed + salt) * 1442695041)
	n = (n ^ (n >> 13)) * 1274126177
	n = n ^ (n >> 16)
	return float(n & 0x7FFFFF) / float(0x7FFFFF)


func _smooth01(t: float) -> float:
	var c: float = clampf(t, 0.0, 1.0)
	return c * c * (3.0 - 2.0 * c)


func _smooth_range(edge0: float, edge1: float, x: float) -> float:
	var t: float = clampf((x - edge0) / maxf(edge1 - edge0, 0.0001), 0.0, 1.0)
	return t * t * (3.0 - 2.0 * t)
