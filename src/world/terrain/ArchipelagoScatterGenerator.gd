class_name ArchipelagoScatterGenerator
extends RefCounted
## Deterministic Ecological & Geomorphological Prop Scatterer (Rule C):
## - Sharp-edged closed-canopy Nordic pine groves (tight 7.8m spacing inside groves, zero meadow singletons)
## - Geomorphological boulder outcrop clusters (mother bedrock + tumbled daughter talus at cliff toes, tors, & reefs)
## - Contrasting forest-fringe juniper & upland heather/gorse scrub patches (LOD 0 optical flow)
## - Prominent Norwegian red-and-white coastal sector lights / beacons on water-surrounded skerry points

const PINE_CELL_LOD0_M: float = 7.8
const PINE_CELL_LOD1_M: float = 16.5
const OUTCROP_CELL_LOD0_M: float = 54.0
const OUTCROP_CELL_LOD1_M: float = 84.0
const SHRUB_CLUSTER_CELL_M: float = 24.0
const BEACON_CELL_M: float = 740.0
const JITTER_MIN: float = 0.14
const JITTER_MAX: float = 0.86
const SLOPE_EPS_M: float = 2.5
const UPHILL_CLIFF_CHECK_M: float = 24.0

var _cfg: ArchipelagoConfig
var _seed: int = 7071
var _grove_macro_noise: FastNoiseLite
var _grove_edge_noise: FastNoiseLite
var _outcrop_noise: FastNoiseLite

var _pine_mesh: ArrayMesh
var _boulder_mesh: ArrayMesh
var _shrub_mesh: ArrayMesh
var _beacon_mesh: ArrayMesh


func configure(cfg: ArchipelagoConfig, active_seed: int) -> void:
	_cfg = cfg
	_seed = active_seed

	_grove_macro_noise = FastNoiseLite.new()
	_grove_macro_noise.seed = _seed ^ 0x4A8F21D3
	_grove_macro_noise.noise_type = FastNoiseLite.TYPE_SIMPLEX_SMOOTH
	_grove_macro_noise.frequency = 0.0028
	_grove_macro_noise.fractal_type = FastNoiseLite.FRACTAL_FBM
	_grove_macro_noise.fractal_octaves = 2

	_grove_edge_noise = FastNoiseLite.new()
	_grove_edge_noise.seed = _seed ^ 0x7D31B9C5
	_grove_edge_noise.noise_type = FastNoiseLite.TYPE_SIMPLEX_SMOOTH
	_grove_edge_noise.frequency = 0.0135
	_grove_edge_noise.fractal_type = FastNoiseLite.FRACTAL_NONE

	_outcrop_noise = FastNoiseLite.new()
	_outcrop_noise.seed = _seed ^ 0x1F6C82E9
	_outcrop_noise.noise_type = FastNoiseLite.TYPE_SIMPLEX_SMOOTH
	_outcrop_noise.frequency = 0.0075
	_outcrop_noise.fractal_type = FastNoiseLite.FRACTAL_NONE

	if _pine_mesh == null:
		_pine_mesh = _build_nordic_pine_mesh()
	if _boulder_mesh == null:
		_boulder_mesh = _build_angular_boulder_mesh()
	if _shrub_mesh == null:
		_shrub_mesh = _build_heather_shrub_mesh()
	if _beacon_mesh == null:
		_beacon_mesh = _build_maritime_beacon_mesh()


func get_pine_mesh() -> ArrayMesh:
	return _pine_mesh


func get_boulder_mesh() -> ArrayMesh:
	return _boulder_mesh


func get_shrub_mesh() -> ArrayMesh:
	return _shrub_mesh


func get_beacon_mesh() -> ArrayMesh:
	return _beacon_mesh


func sample_grove_mask_xz(wx: float, wz: float, density_setting: float) -> float:
	if density_setting <= 0.001:
		return 0.0
	# Combine sweeping valley-scale forest patches with ragged natural treeline edge breakup
	var macro_g: float = _grove_macro_noise.get_noise_2d(wx, wz) * 0.5 + 0.5
	var edge_g: float = _grove_edge_noise.get_noise_2d(wx, wz) * 0.17
	var combined: float = macro_g + edge_g
	# Density slider shifts grove coverage threshold while keeping grove edges crisp (zero singleton drizzle!)
	var threshold: float = lerpf(0.68, 0.34, clampf(density_setting / 1.5, 0.0, 1.0))
	return _smooth_range(threshold, threshold + 0.075, combined)


func generate_chunk_scatter(
	center_x: float,
	center_z: float,
	chunk_size_m: float,
	lod_level: int,
	build_collision: bool,
	spawn_origin: Vector3,
	sampler: ITopographySampler,
	scatter_pad: PackedFloat32Array = PackedFloat32Array(),
	pad_n: int = 0,
	pad_step: float = 1.0
) -> Dictionary:
	var pines_xf: Array[Transform3D] = []
	var pines_custom: PackedColorArray = PackedColorArray()
	var boulders_xf: Array[Transform3D] = []
	var boulders_custom: PackedColorArray = PackedColorArray()
	var shrubs_xf: Array[Transform3D] = []
	var shrubs_custom: PackedColorArray = PackedColorArray()
	var beacons_xf: Array[Transform3D] = []
	var beacons_custom: PackedColorArray = PackedColorArray()
	var collision_faces := PackedVector3Array()

	if _cfg == null or sampler == null or lod_level > 1:
		return {
			"pines_count": 0,
			"pines_buf": PackedFloat32Array(),
			"boulders_count": 0,
			"boulders_buf": PackedFloat32Array(),
			"shrubs_count": 0,
			"shrubs_buf": PackedFloat32Array(),
			"beacons_count": 0,
			"beacons_buf": PackedFloat32Array(),
			"collision_faces": collision_faces,
		}

	var half_cs: float = chunk_size_m * 0.5
	var min_x: float = center_x - half_cs
	var max_x: float = center_x + half_cs
	var min_z: float = center_z - half_cs
	var max_z: float = center_z + half_cs
	var sea: float = _cfg.sea_level_m
	var want_prop_col: bool = build_collision and _cfg.prop_collision_enabled
	var spawn_xz := Vector2(spawn_origin.x, spawn_origin.z)
	var use_pad: bool = pad_n >= 4 and scatter_pad.size() == pad_n * pad_n
	var arch_topo := sampler as ArchipelagoTopographySampler
	var has_struct_excl: bool = (
		arch_topo != null
		and arch_topo.get_feature_generator().has_structure_overlapping_chunk(center_x, center_z, chunk_size_m, arch_topo)
	)

	# 1. Closed-Canopy Nordic Pine Groves (tight 7.8m grid inside sharp grove boundaries; zero meadow singletons!)
	if _cfg.pine_density > 0.001:
		var p_cell: float = PINE_CELL_LOD0_M if lod_level == 0 else PINE_CELL_LOD1_M
		var gx0: int = int(floorf(min_x / p_cell))
		var gx1: int = int(floorf((max_x - 0.001) / p_cell))
		var gz0: int = int(floorf(min_z / p_cell))
		var gz1: int = int(floorf((max_z - 0.001) / p_cell))
		var treeline_top: float = sea + _cfg.treeline_m

		for gz in range(gz0, gz1 + 1):
			for gx in range(gx0, gx1 + 1):
				var wx: float = (float(gx) + lerpf(JITTER_MIN, JITTER_MAX, _hash2(gx, gz, 11))) * p_cell
				var wz: float = (float(gz) + lerpf(JITTER_MIN, JITTER_MAX, _hash2(gx, gz, 23))) * p_cell
				if wx < min_x or wx >= max_x or wz < min_z or wz >= max_z:
					continue
				if has_struct_excl and arch_topo.get_feature_generator().is_prop_suppressed_xz(wx, wz, arch_topo):
					continue

				var wy: float = (
					_fast_pad_height(wx, wz, scatter_pad, pad_n, min_x, min_z, pad_step)
					if use_pad
					else sampler.sample_scatter_surface_xz(wx, wz)
				)
				var alt: float = wy - sea
				if alt < 7.5 or alt > treeline_top:
					continue

				var grove_mask: float = sample_grove_mask_xz(wx, wz, _cfg.pine_density)
				if grove_mask < 0.28:
					continue

				var nrm_and_cav: Vector4 = (
					_fast_pad_normal_and_cavity(wx, wz, scatter_pad, pad_n, min_x, min_z, pad_step)
					if use_pad
					else _sample_normal_and_cavity(wx, wz, wy, sampler)
				)
				var up_y: float = nrm_and_cav.y
				if up_y < 0.77:
					continue

				# Sharp altitudinal & slope bounds so grove edges stay decisive rather than dribbling out singletons
				var alt_fit: float = _smooth_range(7.5, 13.5, alt) * (1.0 - _smooth_range(treeline_top - 22.0, treeline_top, alt))
				var slope_fit: float = _smooth_range(0.77, 0.84, up_y)
				var habitat_fit: float = grove_mask * alt_fit * slope_fit
				if habitat_fit < 0.30:
					continue

				# High interior occupancy (86%..97%) creates dense interlocking dark-green forest canopies
				var interior_prob: float = lerpf(0.84, 0.97, habitat_fit)
				if _hash2(gx, gz, 37) > interior_prob:
					continue

				# Trees grow tallest in grove hearts and taper smaller at grove rims & upper treeline
				var edge_taper: float = lerpf(0.56, 1.08, grove_mask)
				var alt_stunt: float = lerpf(1.0, 0.62, _smooth_range(treeline_top - 55.0, treeline_top, alt))
				var lod_comp: float = 1.0 if lod_level == 0 else 1.42
				var h_scale: float = lerpf(11.0, 23.0, _hash2(gx, gz, 53)) * edge_taper * alt_stunt * lod_comp
				var r_scale: float = h_scale * lerpf(0.32, 0.44, _hash2(gx, gz, 67))

				var yaw: float = _hash2(gx, gz, 79) * TAU
				var lean_x: float = (_hash2(gx, gz, 97) - 0.5) * 0.10 - nrm_and_cav.x * 0.11
				var lean_z: float = (_hash2(gx, gz, 109) - 0.5) * 0.10 - nrm_and_cav.z * 0.11
				var basis := Basis.from_euler(Vector3(lean_z, yaw, -lean_x)).scaled(Vector3(r_scale, h_scale, r_scale))
				var local_pos := Vector3(wx - center_x, wy, wz - center_z)
				pines_xf.append(Transform3D(basis, local_pos))

				var hue_roll: float = _hash2(gx, gz, 127)
				var tint: Color
				if hue_roll > 0.92 and alt > treeline_top * 0.48:
					tint = Color(0.78, 0.63, 0.18, _hash2(gx, gz, 139))
				elif hue_roll > 0.45:
					tint = Color(0.15, 0.41, 0.23, _hash2(gx, gz, 139))
				else:
					tint = Color(0.13, 0.35, 0.27, _hash2(gx, gz, 139))
				var val_jitter: float = lerpf(0.84, 1.14, _hash2(gx, gz, 151))
				pines_custom.append(Color(tint.r * val_jitter, tint.g * val_jitter, tint.b * val_jitter, tint.a))

				# Add Jolt collision on core grove trees (strided 1-in-2 on dense 7.8m grid to keep BVH super lean)
				if want_prop_col and ((gx + gz) & 1) == 0 and h_scale >= 12.5 and Vector2(wx, wz).distance_squared_to(spawn_xz) > 3600.0:
					_append_cone_collider(collision_faces, local_pos, r_scale * 0.62, h_scale * 0.88)

	# 2. Geomorphological Boulder Outcrop Clusters (cliff-toe talus piles, wave-cut headland reefs, & ridge tors)
	if _cfg.boulder_density > 0.001:
		var o_cell: float = OUTCROP_CELL_LOD0_M if lod_level == 0 else OUTCROP_CELL_LOD1_M
		var bx0: int = int(floorf(min_x / o_cell))
		var bx1: int = int(floorf((max_x - 0.001) / o_cell))
		var bz0: int = int(floorf(min_z / o_cell))
		var bz1: int = int(floorf((max_z - 0.001) / o_cell))

		for gz in range(bz0, bz1 + 1):
			for gx in range(bx0, bx1 + 1):
				var ax: float = (float(gx) + lerpf(0.20, 0.80, _hash2(gx, gz, 211))) * o_cell
				var az: float = (float(gz) + lerpf(0.20, 0.80, _hash2(gx, gz, 223))) * o_cell
				if ax < min_x or ax >= max_x or az < min_z or az >= max_z:
					continue
				if has_struct_excl and arch_topo.get_feature_generator().is_prop_suppressed_xz(ax, az, arch_topo):
					continue

				var ay: float = (
					_fast_pad_height(ax, az, scatter_pad, pad_n, min_x, min_z, pad_step)
					if use_pad
					else sampler.sample_scatter_surface_xz(ax, az)
				)
				var alt: float = ay - sea
				if alt < -2.0:
					continue

				var patch_val: float = _outcrop_noise.get_noise_2d(ax, az) * 0.5 + 0.5
				if patch_val < 0.42:
					continue

				var nrm_cav: Vector4 = (
					_fast_pad_normal_and_cavity(ax, az, scatter_pad, pad_n, min_x, min_z, pad_step)
					if use_pad
					else _sample_normal_and_cavity(ax, az, ay, sampler)
				)
				var up_y: float = nrm_cav.y
				if up_y < 0.52:
					continue

				# Evaluate 3 real geological rock-forming contexts:
				# (A) Cliff-base talus fan: moderate slope here, sheer cliff immediately uphill!
				var slope_horiz := Vector2(nrm_cav.x, nrm_cav.z)
				var talus_score: float = 0.0
				if slope_horiz.length_squared() > 0.004 and alt > 4.0:
					var uphill_dir: Vector2 = -slope_horiz.normalized()
					var up_x: float = ax + uphill_dir.x * UPHILL_CLIFF_CHECK_M
					var up_z: float = az + uphill_dir.y * UPHILL_CLIFF_CHECK_M
					var up_h: float = (
						_fast_pad_height(up_x, up_z, scatter_pad, pad_n, min_x, min_z, pad_step)
						if use_pad and up_x >= min_x and up_x <= max_x and up_z >= min_z and up_z <= max_z
						else sampler.sample_scatter_surface_xz(up_x, up_z)
					)
					if up_h - ay > 15.0: # >= ~32 deg cliff face rising right above this apron!
						talus_score = clampf((up_h - ay - 13.0) / 18.0, 0.0, 1.0)

				# (B) Wave-washed rocky coastal reef / headland point (-1.8m .. +6.5m, outside forest)
				var reef_score: float = (1.0 - _smooth_range(2.2, 7.5, absf(alt - 1.2))) * _smooth_range(0.45, 0.78, patch_val)

				# (C) Exposed alpine bedrock tor on convex upland ridge knolls (laplacian > 0.8)
				var tor_score: float = _smooth_range(0.6, 2.4, nrm_cav.w) * _smooth_range(85.0, 170.0, alt)

				var geo_affinity: float = maxf(talus_score, maxf(reef_score * 0.9, tor_score * 0.85))
				if geo_affinity < 0.22:
					continue

				var spawn_prob: float = clampf(_cfg.boulder_density * geo_affinity * 0.95, 0.0, 0.95)
				if _hash2(gx, gz, 239) > spawn_prob:
					continue

				# Spawn a tight Mother-Outcrop + Tumbled-Daughter-Boulders cluster (5..10 rocks)
				var cluster_count: int = (
					int(roundf(lerpf(5.0, 10.0, _hash2(gx, gz, 241))))
					if lod_level == 0
					else int(roundf(lerpf(2.0, 4.0, _hash2(gx, gz, 241))))
				)
				var downhill_bias: Vector2 = slope_horiz * 8.0

				for c_i in range(cluster_count):
					var is_mother: bool = (c_i < 2)
					var radial_d: float = (
						lerpf(0.0, 3.2, _hash2(gx, gz, 251 + c_i * 13))
						if is_mother
						else lerpf(3.0, 13.5, pow(_hash2(gx, gz, 251 + c_i * 13), 0.75))
					)
					var ang_c: float = _hash2(gx, gz, 257 + c_i * 17) * TAU
					var rx: float = ax + cos(ang_c) * radial_d + (0.0 if is_mother else downhill_bias.x * (float(c_i) / float(cluster_count)))
					var rz: float = az + sin(ang_c) * radial_d + (0.0 if is_mother else downhill_bias.y * (float(c_i) / float(cluster_count)))
					if rx < min_x or rx >= max_x or rz < min_z or rz >= max_z:
						continue

					var ry: float = (
						_fast_pad_height(rx, rz, scatter_pad, pad_n, min_x, min_z, pad_step)
						if use_pad
						else sampler.sample_scatter_surface_xz(rx, rz)
					)
					var r_alt: float = ry - sea
					if r_alt < -2.2:
						continue

					var base_r: float
					if is_mother:
						base_r = lerpf(4.2, 8.2, _hash2(gx, gz, 263 + c_i * 19)) * (1.0 if lod_level == 0 else 1.25)
					else:
						base_r = lerpf(1.1, 3.4, pow(_hash2(gx, gz, 263 + c_i * 19), 1.4)) * (1.0 if lod_level == 0 else 1.25)

					var sy: float = base_r * lerpf(0.55, 0.98, _hash2(gx, gz, 271 + c_i * 7))
					var sx: float = base_r * lerpf(0.85, 1.32, _hash2(gx, gz, 277 + c_i * 11))
					var sz: float = base_r * lerpf(0.85, 1.32, _hash2(gx, gz, 283 + c_i * 23))
					var rot := Basis.from_euler(Vector3(
						(_hash2(gx, gz, 293 + c_i * 5) - 0.5) * 0.42,
						_hash2(gx, gz, 307 + c_i * 9) * TAU,
						(_hash2(gx, gz, 311 + c_i * 3) - 0.5) * 0.42
					)).scaled(Vector3(sx, sy, sz))

					var local_pos := Vector3(rx - center_x, ry - sy * 0.22, rz - center_z)
					boulders_xf.append(Transform3D(rot, local_pos))

					var wet_dark: float = lerpf(0.55, 1.08, _smooth_range(-0.5, 5.5, r_alt))
					var shade: float = lerpf(0.84, 1.16, _hash2(gx, gz, 317 + c_i * 15)) * wet_dark
					boulders_custom.append(Color(0.84 * shade, 0.88 * shade, 0.95 * shade, 0.0))

					if want_prop_col and base_r >= 3.6 and Vector2(rx, rz).distance_squared_to(spawn_xz) > 3600.0:
						_append_cone_collider(collision_faces, local_pos, base_r * 0.82, sy * 1.02)

	# 3. Clustered Dwarf Scrub, Forest-Edge Juniper & Contrasting Moorland Heather/Gorse Colonies (LOD 0)
	if lod_level == 0 and _cfg.shrub_density > 0.001:
		var sx0: int = int(floorf(min_x / SHRUB_CLUSTER_CELL_M))
		var sx1: int = int(floorf((max_x - 0.001) / SHRUB_CLUSTER_CELL_M))
		var sz0: int = int(floorf(min_z / SHRUB_CLUSTER_CELL_M))
		var sz1: int = int(floorf((max_z - 0.001) / SHRUB_CLUSTER_CELL_M))
		var shrub_top: float = sea + _cfg.snowline_m - 15.0

		for gz in range(sz0, sz1 + 1):
			for gx in range(sx0, sx1 + 1):
				var ax: float = (float(gx) + lerpf(0.20, 0.80, _hash2(gx, gz, 401))) * SHRUB_CLUSTER_CELL_M
				var az: float = (float(gz) + lerpf(0.20, 0.80, _hash2(gx, gz, 409))) * SHRUB_CLUSTER_CELL_M
				if ax < min_x or ax >= max_x or az < min_z or az >= max_z:
					continue
				if has_struct_excl and arch_topo.get_feature_generator().is_prop_suppressed_xz(ax, az, arch_topo):
					continue

				var ay: float = (
					_fast_pad_height(ax, az, scatter_pad, pad_n, min_x, min_z, pad_step)
					if use_pad
					else sampler.sample_scatter_surface_xz(ax, az)
				)
				var alt: float = ay - sea
				if alt < 5.5 or alt > shrub_top:
					continue

				var nrm_cav: Vector4 = (
					_fast_pad_normal_and_cavity(ax, az, scatter_pad, pad_n, min_x, min_z, pad_step)
					if use_pad
					else _sample_normal_and_cavity(ax, az, ay, sampler)
				)
				if nrm_cav.y < 0.75:
					continue

				# Prefer forest-edge fringes (0.05 < grove < 0.55) and upland heather patches
				var g_mask: float = sample_grove_mask_xz(ax, az, maxf(_cfg.pine_density, 0.45))
				var is_forest_fringe: bool = g_mask > 0.03 and g_mask < 0.62
				var patch_n: float = _outcrop_noise.get_noise_2d(ax * 1.4 + 310.0, az * 1.4 - 190.0) * 0.5 + 0.5
				var colony_aff: float = 0.92 if is_forest_fringe else _smooth_range(0.46, 0.76, patch_n)
				if _hash2(gx, gz, 419) > _cfg.shrub_density * colony_aff * 0.82:
					continue

				# Choose a high-contrast Nordic botanical palette for this colony so it pops against the turf!
				var palette_roll: float = _hash2(gx, gz, 421)
				var colony_col: Color
				if is_forest_fringe:
					colony_col = Color(0.11, 0.28, 0.17) # Deep dark juniper / dwarf-pine fringe
				elif alt > 95.0 and palette_roll > 0.42:
					colony_col = Color(0.58, 0.24, 0.30) # Russet-violet Nordic alpine heather / bilberry
				elif alt < 55.0 and palette_roll > 0.52:
					colony_col = Color(0.78, 0.58, 0.14) # Golden coastal gorse / sea-buckthorn bloom
				else:
					colony_col = Color(0.15, 0.32, 0.18) # Dark coastal crowberry / scrub cushion

				var bush_count: int = int(roundf(lerpf(3.0, 6.0, _hash2(gx, gz, 431))))
				for b_i in range(bush_count):
					var b_ang: float = _hash2(gx, gz, 433 + b_i * 7) * TAU
					var b_dist: float = lerpf(0.0, 6.8, _hash2(gx, gz, 439 + b_i * 11))
					var bx: float = ax + cos(b_ang) * b_dist
					var bz: float = az + sin(b_ang) * b_dist
					if bx < min_x or bx >= max_x or bz < min_z or bz >= max_z:
						continue
					var by: float = (
						_fast_pad_height(bx, bz, scatter_pad, pad_n, min_x, min_z, pad_step)
						if use_pad
						else sampler.sample_scatter_surface_xz(bx, bz)
					)
					if by - sea < 4.5:
						continue

					var rad: float = lerpf(1.9, 3.8, _hash2(gx, gz, 443 + b_i * 13))
					var h_s: float = rad * lerpf(0.58, 0.92, _hash2(gx, gz, 449 + b_i * 17))
					var basis := Basis.from_euler(Vector3(0.0, _hash2(gx, gz, 457 + b_i * 5) * TAU, 0.0)).scaled(Vector3(rad, h_s, rad))
					shrubs_xf.append(Transform3D(basis, Vector3(bx - center_x, by - 0.12, bz - center_z)))

					var shade_j: float = lerpf(0.86, 1.16, _hash2(gx, gz, 461 + b_i * 19))
					shrubs_custom.append(Color(
						colony_col.r * shade_j,
						colony_col.g * shade_j,
						colony_col.b * shade_j,
						_hash2(gx, gz, 463 + b_i * 3)
					))

	# 4. Very Sparse Small Lateral Channel Markers / Reef Spar Buoys (6.5..9m slim posts; NEVER on straight cliff walls!)
	if _cfg.channel_beacon_density > 0.001:
		var mx0: int = int(floorf(min_x / BEACON_CELL_M))
		var mx1: int = int(floorf((max_x - 0.001) / BEACON_CELL_M))
		var mz0: int = int(floorf(min_z / BEACON_CELL_M))
		var mz1: int = int(floorf((max_z - 0.001) / BEACON_CELL_M))

		for gz in range(mz0, mz1 + 1):
			for gx in range(mx0, mx1 + 1):
				if _hash2(gx, gz, 503) > _cfg.channel_beacon_density * 0.75:
					continue

				# Restrict search to inner [0.24, 0.76] of the 960m cell -> guarantees >= 460m minimum spacing across borders!
				var found_site: bool = false
				var best_wx: float = 0.0
				var best_wz: float = 0.0
				var best_wy: float = 0.0
				var best_score: float = -1.0

				for sz_i in range(5):
					for sx_i in range(5):
						var sub_salt: int = sz_i * 5 + sx_i
						var u_x: float = 0.24 + ((float(sx_i) + lerpf(0.15, 0.85, _hash2(gx, gz, 509 + sub_salt * 7))) / 5.0) * 0.52
						var u_z: float = 0.24 + ((float(sz_i) + lerpf(0.15, 0.85, _hash2(gx, gz, 521 + sub_salt * 11))) / 5.0) * 0.52
						var cand_x: float = (float(gx) + u_x) * BEACON_CELL_M
						var cand_z: float = (float(gz) + u_z) * BEACON_CELL_M
						if cand_x < min_x or cand_x >= max_x or cand_z < min_z or cand_z >= max_z:
							continue
						if has_struct_excl and arch_topo.get_feature_generator().is_prop_suppressed_xz(cand_x, cand_z, arch_topo):
							continue

						var cand_y: float = (
							_fast_pad_height(cand_x, cand_z, scatter_pad, pad_n, min_x, min_z, pad_step)
							if use_pad
							else sampler.sample_raw_elevation_xz(cand_x, cand_z)
						)
						var cand_alt: float = cand_y - sea
						# Floating channel buoys anchor on outer turquoise shoals (-16m .. -3.5m seabed, 60..115m off headlands/inlets!)
						if cand_alt < -16.0 or cand_alt > -3.5:
							continue

						# Hard reject anywhere near shore cliffs (< 44m from land), while requiring a headland/inlet jaw within 120m!
						var too_close_to_cliff: bool = false
						var deep_channel_dirs: int = 0
						var headland_nearby: bool = false
						for probe_ang_i in range(8):
							var pa: float = TAU * float(probe_ang_i) / 8.0
							var c_pa: float = cos(pa)
							var s_pa: float = sin(pa)
							var near_x: float = cand_x + c_pa * 44.0
							var near_z: float = cand_z + s_pa * 44.0
							var near_y: float = (
								_fast_pad_height(near_x, near_z, scatter_pad, pad_n, min_x, min_z, pad_step)
								if use_pad and near_x >= min_x and near_x <= max_x and near_z >= min_z and near_z <= max_z
								else sampler.sample_raw_elevation_xz(near_x, near_z)
							)
							if near_y > sea + 1.5:
								too_close_to_cliff = true
								break
							var far_x: float = cand_x + c_pa * 115.0
							var far_z: float = cand_z + s_pa * 115.0
							var far_y: float = sampler.sample_raw_elevation_xz(far_x, far_z)
							if far_y > sea + 12.0:
								headland_nearby = true
							elif far_y < sea - 12.0:
								deep_channel_dirs += 1

						if too_close_to_cliff or not headland_nearby or deep_channel_dirs < 4:
							continue

						var score: float = float(deep_channel_dirs) * 10.0 - absf(cand_alt + 9.5)
						if score > best_score:
							best_score = score
							best_wx = cand_x
							best_wz = cand_z
							best_wy = sea - 0.12
							found_site = true

				if not found_site:
					continue

				var b_height: float = lerpf(9.5, 13.5, _hash2(gx, gz, 541))
				var b_rad: float = b_height * 0.15
				var basis := Basis.from_euler(Vector3(0.0, _hash2(gx, gz, 547) * TAU, 0.0)).scaled(Vector3(b_rad, b_height, b_rad))
				var local_pos := Vector3(best_wx - center_x, best_wy, best_wz - center_z)
				beacons_xf.append(Transform3D(basis, local_pos))
				# Alternate port-red and starboard-green lateral channel daymark top canisters!
				var is_starboard_green: bool = _hash2(gx, gz, 557) > 0.5
				var nav_tint: Color = Color(0.18, 0.78, 0.36, 0.0) if is_starboard_green else Color(0.92, 0.22, 0.16, 0.0)
				beacons_custom.append(nav_tint)

				if want_prop_col and Vector2(best_wx, best_wz).distance_squared_to(spawn_xz) > 3600.0:
					_append_cone_collider(collision_faces, local_pos, b_rad * 1.05, b_height)

	return {
		"pines_count": pines_xf.size(),
		"pines_buf": _pack_multimesh_buffer(pines_xf, pines_custom),
		"boulders_count": boulders_xf.size(),
		"boulders_buf": _pack_multimesh_buffer(boulders_xf, boulders_custom),
		"shrubs_count": shrubs_xf.size(),
		"shrubs_buf": _pack_multimesh_buffer(shrubs_xf, shrubs_custom),
		"beacons_count": beacons_xf.size(),
		"beacons_buf": _pack_multimesh_buffer(beacons_xf, beacons_custom),
		"collision_faces": collision_faces,
	}


func _fast_pad_height(
	wx: float,
	wz: float,
	pad: PackedFloat32Array,
	pad_n: int,
	min_x: float,
	min_z: float,
	step: float
) -> float:
	var fx: float = (wx - min_x) / step + 1.0
	var fz: float = (wz - min_z) / step + 1.0
	var ix: int = clampi(int(floorf(fx)), 0, pad_n - 2)
	var iz: int = clampi(int(floorf(fz)), 0, pad_n - 2)
	var tx: float = clampf(fx - float(ix), 0.0, 1.0)
	var tz: float = clampf(fz - float(iz), 0.0, 1.0)
	var r0: int = iz * pad_n + ix
	var r1: int = r0 + pad_n
	return lerpf(lerpf(pad[r0], pad[r0 + 1], tx), lerpf(pad[r1], pad[r1 + 1], tx), tz)


func _fast_pad_normal_and_cavity(
	wx: float,
	wz: float,
	pad: PackedFloat32Array,
	pad_n: int,
	min_x: float,
	min_z: float,
	step: float
) -> Vector4:
	var cx_i: int = clampi(int(roundf((wx - min_x) / step + 1.0)), 1, pad_n - 2)
	var cz_i: int = clampi(int(roundf((wz - min_z) / step + 1.0)), 1, pad_n - 2)
	var c_idx: int = cz_i * pad_n + cx_i
	var h_c: float = pad[c_idx]
	var h_l: float = pad[c_idx - 1]
	var h_r: float = pad[c_idx + 1]
	var h_d: float = pad[c_idx - pad_n]
	var h_u: float = pad[c_idx + pad_n]
	var inv_2s: float = 1.0 / (2.0 * step)
	var nrm: Vector3 = Vector3(-(h_r - h_l) * inv_2s, 1.0, -(h_u - h_d) * inv_2s).normalized()
	var lap: float = h_c - 0.25 * (h_l + h_r + h_d + h_u)
	return Vector4(nrm.x, nrm.y, nrm.z, lap)


func _pack_multimesh_buffer(
	transforms: Array[Transform3D],
	custom_data: PackedColorArray
) -> PackedFloat32Array:
	var count: int = transforms.size()
	var buf := PackedFloat32Array()
	if count == 0:
		return buf
	buf.resize(count * 16)
	var o: int = 0
	for i in range(count):
		var xf: Transform3D = transforms[i]
		var b: Basis = xf.basis
		var p: Vector3 = xf.origin
		var c: Color = custom_data[i]
		buf[o] = b.x.x
		buf[o + 1] = b.y.x
		buf[o + 2] = b.z.x
		buf[o + 3] = p.x
		buf[o + 4] = b.x.y
		buf[o + 5] = b.y.y
		buf[o + 6] = b.z.y
		buf[o + 7] = p.y
		buf[o + 8] = b.x.z
		buf[o + 9] = b.y.z
		buf[o + 10] = b.z.z
		buf[o + 11] = p.z
		buf[o + 12] = c.r
		buf[o + 13] = c.g
		buf[o + 14] = c.b
		buf[o + 15] = c.a
		o += 16
	return buf


func _sample_normal_and_cavity(
	wx: float,
	wz: float,
	h_c: float,
	sampler: ITopographySampler
) -> Vector4:
	var hx_p: float = sampler.sample_scatter_surface_xz(wx + SLOPE_EPS_M, wz)
	var hx_n: float = sampler.sample_scatter_surface_xz(wx - SLOPE_EPS_M, wz)
	var hz_p: float = sampler.sample_scatter_surface_xz(wx, wz + SLOPE_EPS_M)
	var hz_n: float = sampler.sample_scatter_surface_xz(wx, wz - SLOPE_EPS_M)
	var inv_2e: float = 1.0 / (2.0 * SLOPE_EPS_M)
	var nrm: Vector3 = Vector3(-(hx_p - hx_n) * inv_2e, 1.0, -(hz_p - hz_n) * inv_2e).normalized()
	var lap: float = h_c - 0.25 * (hx_p + hx_n + hz_p + hz_n)
	return Vector4(nrm.x, nrm.y, nrm.z, lap)


func _append_cone_collider(
	faces: PackedVector3Array,
	base_pos: Vector3,
	radius: float,
	height: float
) -> void:
	var sides: int = 5
	var apex: Vector3 = base_pos + Vector3(0.0, height, 0.0)
	var base_y: float = base_pos.y - 0.5
	for i in range(sides):
		var a0: float = TAU * float(i) / float(sides)
		var a1: float = TAU * float((i + 1) % sides) / float(sides)
		var p0 := Vector3(base_pos.x + cos(a0) * radius, base_y, base_pos.z + sin(a0) * radius)
		var p1 := Vector3(base_pos.x + cos(a1) * radius, base_y, base_pos.z + sin(a1) * radius)
		var mid_out := Vector3(cos((a0 + a1) * 0.5), 0.25, sin((a0 + a1) * 0.5))
		var godot_nrm: Vector3 = (apex - p0).cross(p1 - p0)
		if godot_nrm.dot(mid_out) >= 0.0:
			faces.append(p0)
			faces.append(p1)
			faces.append(apex)
		else:
			faces.append(p0)
			faces.append(apex)
			faces.append(p1)


func _build_nordic_pine_mesh() -> ArrayMesh:
	var vertices := PackedVector3Array()
	var colors := PackedColorArray()
	var indices := PackedInt32Array()

	var bark_col := Color(0.27, 0.18, 0.12, 0.0)
	_append_frustum_section(vertices, colors, indices, -0.14, 0.30, 0.16, 0.10, 6, bark_col, bark_col, 1.0)

	var tiers: Array[Vector4] = [
		Vector4(0.18, 0.56, 1.00, 0.18),
		Vector4(0.41, 0.79, 0.78, 0.12),
		Vector4(0.64, 1.00, 0.54, 0.00),
	]
	for t_idx in range(tiers.size()):
		var t: Vector4 = tiers[t_idx]
		var shade_bot := Color(0.74, 0.80, 0.76, 1.0)
		var shade_top := Color(1.00, 1.00, 0.96, 1.0)
		_append_conifer_tier(
			vertices,
			colors,
			indices,
			t.x,
			t.y,
			t.z,
			t.w,
			8,
			float(t_idx) * 0.38,
			shade_bot,
			shade_top
		)

	return _compile_prop_mesh(vertices, colors, indices)


func _build_angular_boulder_mesh() -> ArrayMesh:
	var vertices := PackedVector3Array()
	var colors := PackedColorArray()
	var indices := PackedInt32Array()

	var rings: Array[Vector3] = [
		Vector3(-0.32, 0.95, 0.0),
		Vector3(0.12, 1.02, 0.35),
		Vector3(0.58, 0.74, 0.72),
	]
	var sides: int = 7
	for r_i in range(rings.size()):
		var ry: float = rings[r_i].x
		var rr: float = rings[r_i].y
		var rphase: float = rings[r_i].z
		for s_i in range(sides):
			var ang: float = TAU * float(s_i) / float(sides) + rphase
			var jitter_r: float = rr * (0.82 + 0.32 * _hash2(r_i * 13 + s_i, s_i * 7, 601))
			var jitter_y: float = ry + (0.08 * (_hash2(s_i, r_i, 613) - 0.5) if r_i > 0 else 0.0)
			vertices.append(Vector3(cos(ang) * jitter_r, jitter_y, sin(ang) * jitter_r))
			var c_val: float = lerpf(0.36, 0.46, float(r_i) / 2.0)
			colors.append(Color(c_val, c_val * 1.02, c_val * 1.06, 1.0))

	for r_i in range(rings.size() - 1):
		var ba: int = r_i * sides
		var bb: int = (r_i + 1) * sides
		for s_i in range(sides):
			var n_i: int = (s_i + 1) % sides
			var i00: int = ba + s_i
			var i01: int = ba + n_i
			var i10: int = bb + s_i
			var i11: int = bb + n_i
			var out_dir: Vector3 = (vertices[i00] + vertices[i01] + vertices[i10] + vertices[i11]) * 0.25
			out_dir.y *= 0.4
			_emit_tri(vertices, indices, i00, i10, i11, out_dir)
			_emit_tri(vertices, indices, i00, i11, i01, out_dir)

	var apex_idx: int = vertices.size()
	vertices.append(Vector3(0.08, 0.92, -0.05))
	colors.append(Color(0.48, 0.49, 0.52, 1.0))
	var top_ring: int = (rings.size() - 1) * sides
	for s_i in range(sides):
		var n_i: int = (s_i + 1) % sides
		_emit_tri(vertices, indices, top_ring + s_i, apex_idx, top_ring + n_i, Vector3.UP)

	return _compile_prop_mesh(vertices, colors, indices)


func _build_heather_shrub_mesh() -> ArrayMesh:
	var vertices := PackedVector3Array()
	var colors := PackedColorArray()
	var indices := PackedInt32Array()

	var puffs: Array[Vector4] = [
		Vector4(0.0, 0.0, 0.68, 0.95),
		Vector4(0.42, 0.24, 0.52, 0.72),
		Vector4(-0.36, 0.28, 0.48, 0.68),
	]
	var sides: int = 5
	for p_i in range(puffs.size()):
		var pf: Vector4 = puffs[p_i]
		var base_idx: int = vertices.size()
		var center := Vector3(pf.x, 0.0, pf.y)
		for s_i in range(sides):
			var ang: float = TAU * float(s_i) / float(sides) + float(p_i) * 0.5
			vertices.append(center + Vector3(cos(ang) * pf.z, -0.10, sin(ang) * pf.z))
			colors.append(Color(0.76, 0.80, 0.74, 1.0))
		var top_idx: int = vertices.size()
		vertices.append(center + Vector3(0.0, pf.w, 0.0))
		colors.append(Color(1.0, 1.0, 0.96, 1.0))
		for s_i in range(sides):
			var n_i: int = (s_i + 1) % sides
			var out_v := Vector3(cos(TAU * (float(s_i) + 0.5) / float(sides)), 0.65, sin(TAU * (float(s_i) + 0.5) / float(sides)))
			_emit_tri(vertices, indices, base_idx + s_i, top_idx, base_idx + n_i, out_v)

	return _compile_prop_mesh(vertices, colors, indices)


func _build_maritime_beacon_mesh() -> ArrayMesh:
	var vertices := PackedVector3Array()
	var colors := PackedColorArray()
	var indices := PackedInt32Array()

	# Slim maritime lateral channel spar marker / reef buoy (distinct from cliff-top lighthouses!):
	# Dark iron reef float/footing + slim dark iron mast + tintable red/green top daymark drum (alpha=1.0) + small beacon light
	var iron_col := Color(0.16, 0.18, 0.22, 0.0)
	var daymark_tintable := Color(1.0, 1.0, 1.0, 1.0) # Tinted port-red or starboard-green via INSTANCE_CUSTOM!
	var lantern_col := Color(1.0, 0.82, 0.32, 0.5)

	_append_frustum_section(vertices, colors, indices, -0.25, 0.18, 1.15, 0.85, 6, iron_col, iron_col, 1.0)
	_append_frustum_section(vertices, colors, indices, 0.18, 0.72, 0.26, 0.22, 6, iron_col, iron_col, 1.0)
	_append_frustum_section(vertices, colors, indices, 0.72, 0.92, 0.58, 0.58, 6, daymark_tintable, daymark_tintable, 1.0)
	_append_frustum_section(vertices, colors, indices, 0.92, 1.00, 0.32, 0.32, 6, lantern_col, lantern_col, 1.0)

	return _compile_prop_mesh(vertices, colors, indices)


func _append_frustum_section(
	vertices: PackedVector3Array,
	colors: PackedColorArray,
	indices: PackedInt32Array,
	y_bot: float,
	y_top: float,
	r_bot: float,
	r_top: float,
	sides: int,
	col_bot: Color,
	col_top: Color,
	star_alt: float
) -> void:
	var base: int = vertices.size()
	for s_i in range(sides):
		var ang: float = TAU * float(s_i) / float(sides)
		var mult: float = star_alt if (s_i % 2 == 1) else 1.0
		vertices.append(Vector3(cos(ang) * r_bot * mult, y_bot, sin(ang) * r_bot * mult))
		colors.append(col_bot)
	for s_i in range(sides):
		var ang: float = TAU * float(s_i) / float(sides)
		vertices.append(Vector3(cos(ang) * r_top, y_top, sin(ang) * r_top))
		colors.append(col_top)

	for s_i in range(sides):
		var n_i: int = (s_i + 1) % sides
		var b0: int = base + s_i
		var b1: int = base + n_i
		var t0: int = base + sides + s_i
		var t1: int = base + sides + n_i
		var mid_ang: float = TAU * (float(s_i) + 0.5) / float(sides)
		var out_dir := Vector3(cos(mid_ang), 0.25, sin(mid_ang))
		_emit_tri(vertices, indices, b0, t0, t1, out_dir)
		_emit_tri(vertices, indices, b0, t1, b1, out_dir)


func _append_conifer_tier(
	vertices: PackedVector3Array,
	colors: PackedColorArray,
	indices: PackedInt32Array,
	y_bot: float,
	y_top: float,
	r_bot: float,
	r_top: float,
	points: int,
	phase_rad: float,
	col_bot: Color,
	col_top: Color
) -> void:
	var total_rim: int = points * 2
	var base: int = vertices.size()
	for i in range(total_rim):
		var ang: float = TAU * float(i) / float(total_rim) + phase_rad
		var is_tip: bool = (i % 2 == 0)
		var rad: float = r_bot * (1.08 if is_tip else 0.78)
		var yb: float = y_bot + (0.0 if is_tip else 0.04)
		vertices.append(Vector3(cos(ang) * rad, yb, sin(ang) * rad))
		colors.append(col_bot if is_tip else col_bot.darkened(0.14))

	if r_top <= 0.01:
		var apex_i: int = vertices.size()
		vertices.append(Vector3(0.0, y_top, 0.0))
		colors.append(col_top)
		for i in range(total_rim):
			var ni: int = (i + 1) % total_rim
			var mid_a: float = TAU * (float(i) + 0.5) / float(total_rim) + phase_rad
			_emit_tri(vertices, indices, base + i, apex_i, base + ni, Vector3(cos(mid_a), 0.38, sin(mid_a)))
	else:
		var top_base: int = vertices.size()
		for i in range(total_rim):
			var ang: float = TAU * float(i) / float(total_rim) + phase_rad
			vertices.append(Vector3(cos(ang) * r_top, y_top, sin(ang) * r_top))
			colors.append(col_top)
		for i in range(total_rim):
			var ni: int = (i + 1) % total_rim
			var mid_a: float = TAU * (float(i) + 0.5) / float(total_rim) + phase_rad
			var out_v := Vector3(cos(mid_a), 0.38, sin(mid_a))
			_emit_tri(vertices, indices, base + i, top_base + i, top_base + ni, out_v)
			_emit_tri(vertices, indices, base + i, top_base + ni, base + ni, out_v)

	var under_center: int = vertices.size()
	vertices.append(Vector3(0.0, y_bot + 0.06, 0.0))
	colors.append(col_bot.darkened(0.28))
	for i in range(total_rim):
		var ni: int = (i + 1) % total_rim
		_emit_tri(vertices, indices, under_center, base + i, base + ni, Vector3.DOWN)


func _compile_prop_mesh(
	vertices: PackedVector3Array,
	colors: PackedColorArray,
	indices: PackedInt32Array
) -> ArrayMesh:
	var normals := PackedVector3Array()
	normals.resize(vertices.size())
	for i in range(vertices.size()):
		normals[i] = Vector3.ZERO

	var tri_count: int = indices.size() / 3
	for ti in range(tri_count):
		var ia: int = indices[ti * 3]
		var ib: int = indices[ti * 3 + 1]
		var ic: int = indices[ti * 3 + 2]
		var fn: Vector3 = (vertices[ic] - vertices[ia]).cross(vertices[ib] - vertices[ia])
		normals[ia] += fn
		normals[ib] += fn
		normals[ic] += fn

	for i in range(normals.size()):
		var nl: float = normals[i].length()
		normals[i] = (normals[i] / nl) if nl > 1e-6 else Vector3.UP

	var arrays := []
	arrays.resize(Mesh.ARRAY_MAX)
	arrays[Mesh.ARRAY_VERTEX] = vertices
	arrays[Mesh.ARRAY_NORMAL] = normals
	arrays[Mesh.ARRAY_COLOR] = colors
	arrays[Mesh.ARRAY_INDEX] = indices

	var mesh := ArrayMesh.new()
	mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arrays)
	return mesh


func _emit_tri(
	vertices: PackedVector3Array,
	indices: PackedInt32Array,
	ia: int,
	ib: int,
	ic: int,
	desired_outward: Vector3
) -> void:
	var godot_nrm: Vector3 = (vertices[ic] - vertices[ia]).cross(vertices[ib] - vertices[ia])
	if godot_nrm.dot(desired_outward) >= 0.0:
		indices.append(ia)
		indices.append(ib)
		indices.append(ic)
	else:
		indices.append(ia)
		indices.append(ic)
		indices.append(ib)


func _hash2(gx: int, gz: int, salt: int) -> float:
	var n: int = (gx * 374761393) ^ (gz * 668265263) ^ ((_seed + salt) * 1442695041)
	n = (n ^ (n >> 13)) * 1274126177
	n = n ^ (n >> 16)
	return float(n & 0x7FFFFF) / float(0x7FFFFF)


func _smooth_range(edge0: float, edge1: float, x: float) -> float:
	var t: float = clampf((x - edge0) / maxf(edge1 - edge0, 0.0001), 0.0, 1.0)
	return t * t * (3.0 - 2.0 * t)
