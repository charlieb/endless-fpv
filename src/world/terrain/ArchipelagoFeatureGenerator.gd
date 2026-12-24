class_name ArchipelagoFeatureGenerator
extends RefCounted
## Stateless/cached macro landmark planner & 3D procedural low-poly mesh builder for:
## 1. Freestanding Offshore Sea-Stack Arches (catenary bridges & gothic sea gates)
## 2. Fly-Through Coastal Sea-Cave Vaults (2D water-channel trench + additive 3D watertight cavern cap)

const FEATURE_NONE: int = 0
const FEATURE_SEA_ARCH: int = 1
const FEATURE_SEA_CAVE: int = 2
const FEATURE_RORBU_COVE: int = 3
const FEATURE_CLIFF_COMPOUND: int = 4
const FEATURE_HILLTOP_CHAPEL: int = 5

const MACRO_CELL_M: float = 520.0
const CELL_MARGIN_FRAC: float = 0.24
const ARCH_RINGS: int = 22
const ARCH_SIDES: int = 10
const CAVE_LEN_STEPS: int = 20
const CAVE_PROFILE_COLS: int = 15
const CAVE_CAP_OVERLAP_M: float = 30.0
const SPAWN_EXCLUSION_RADIUS_M: float = 210.0

var _cfg: ArchipelagoConfig
var _seed: int = 7071
var _rock_noise: FastNoiseLite
var _structure_builder: ArchipelagoStructureBuilder = ArchipelagoStructureBuilder.new()
var _cell_cache: Dictionary = {} # Vector2i -> Dictionary (empty dict if no feature in cell)
var _cache_mutex: Mutex = Mutex.new()


func configure(cfg: ArchipelagoConfig, active_seed: int) -> void:
	_cfg = cfg
	_seed = active_seed
	_cache_mutex.lock()
	_cell_cache.clear()
	_cache_mutex.unlock()

	_rock_noise = FastNoiseLite.new()
	_rock_noise.seed = _seed ^ 0x2C7E91A5
	_rock_noise.noise_type = FastNoiseLite.TYPE_SIMPLEX_SMOOTH
	_rock_noise.frequency = 0.042
	_rock_noise.fractal_type = FastNoiseLite.FRACTAL_FBM
	_rock_noise.fractal_octaves = 2


func apply_2d_modifiers(
	x: float,
	z: float,
	natural_elev: float,
	sea_level: float,
	sampler: ArchipelagoTopographySampler
) -> Dictionary:
	# Returns {"elevation": float, "suppress_stacks": float}
	var mcx: int = int(floorf(x / MACRO_CELL_M))
	var mcz: int = int(floorf(z / MACRO_CELL_M))
	var elev: float = natural_elev
	var suppress_stacks: float = 0.0

	for dz in range(-1, 2):
		for dx in range(-1, 2):
			var feat: Dictionary = _get_macro_cell_feature(Vector2i(mcx + dx, mcz + dz), sampler)
			if feat.is_empty():
				continue

			var ftype: int = int(feat["type"])
			if ftype == FEATURE_SEA_ARCH:
				var center: Vector2 = feat["pos_xz"]
				var d_vec: Vector2 = Vector2(x - center.x, z - center.y)
				var outer_r: float = float(feat["clear_radius_m"])
				var dist_sq: float = d_vec.length_squared()
				if dist_sq > outer_r * outer_r:
					continue

				var dist: float = sqrt(dist_sq)
				var sup: float = 1.0 - _smooth_range(outer_r * 0.65, outer_r, dist)
				suppress_stacks = maxf(suppress_stacks, sup)

				# Subtle submerged reefs (-2.5m) beneath both arch legs for turquoise shoals & surf foam,
				# while keeping the central arch fly-through channel deep (-9.5m).
				var axis_u: Vector2 = feat["axis_u"]
				var axis_v: Vector2 = Vector2(-axis_u.y, axis_u.x)
				var s_along: float = d_vec.dot(axis_u)
				var w_perp: float = d_vec.dot(axis_v)
				var half_span: float = float(feat["half_span_m"])
				var leg_r: float = float(feat["leg_radius_m"])

				var d_leg_a: float = Vector2(s_along + half_span, w_perp).length()
				var d_leg_b: float = Vector2(s_along - half_span, w_perp).length()
				var d_leg: float = minf(d_leg_a, d_leg_b)
				var shoal_w: float = 1.0 - _smooth_range(leg_r * 0.55, leg_r * 1.95, d_leg)
				var channel_w: float = (1.0 - _smooth_range(half_span * 0.45, half_span * 0.85, absf(s_along))) * (
					1.0 - _smooth_range(leg_r * 0.9, leg_r * 2.0, absf(w_perp))
				)

				var target_sea_bed: float = lerpf(elev, sea_level - 2.4, shoal_w)
				target_sea_bed = lerpf(target_sea_bed, minf(elev, sea_level - 9.5), channel_w)
				elev = lerpf(elev, target_sea_bed, sup)

			elif ftype == FEATURE_SEA_CAVE:
				var center_c: Vector2 = feat["pos_xz"]
				var dv: Vector2 = Vector2(x - center_c.x, z - center_c.y)
				var max_reach: float = float(feat["trench_total_half_len_m"]) + 10.0
				if absf(dv.x) > max_reach and absf(dv.y) > max_reach:
					continue

				var dir_u: Vector2 = feat["axis_u"]
				var dir_v: Vector2 = Vector2(-dir_u.y, dir_u.x)
				var s: float = dv.dot(dir_u)
				var w: float = dv.dot(dir_v)

				var half_len: float = float(feat["half_len_m"])
				var trench_half_len: float = float(feat["trench_total_half_len_m"])
				var clear_hw: float = float(feat["clear_half_width_m"])
				var wall_blend_m: float = float(feat["wall_blend_m"])

				if absf(s) > trench_half_len or absf(w) > clear_hw + wall_blend_m:
					continue

				# Longitudinal weight stays 1.0 out into open sea (+96m); stack suppression clears the full portal approach
				var along_w: float = 1.0 - _smooth_range(half_len + 96.0, trench_half_len, absf(s))
				var lat_w: float = 1.0 - _smooth_range(clear_hw, clear_hw + wall_blend_m, absf(w))
				var stack_lat_w: float = 1.0 - _smooth_range(clear_hw + 14.0, clear_hw + wall_blend_m + 22.0, absf(w))
				var carve_w: float = along_w * lat_w
				suppress_stacks = maxf(suppress_stacks, along_w * stack_lat_w)
				if carve_w > 0.001:
					var channel_floor: float = sea_level - 5.8
					elev = lerpf(elev, minf(elev, channel_floor), carve_w)

			elif ftype == FEATURE_RORBU_COVE:
				var center_r: Vector2 = feat["pos_xz"]
				var dv_r := Vector2(x - center_r.x, z - center_r.y)
				var outer_r_cove: float = float(feat["clear_radius_m"])
				if dv_r.length_squared() > outer_r_cove * outer_r_cove:
					continue

				var seaward_u: Vector2 = feat["axis_u"]
				var right_v := Vector2(-seaward_u.y, seaward_u.x)
				var s_r: float = dv_r.dot(seaward_u)
				var w_r: float = dv_r.dot(right_v)
				var pad_y: float = float(feat["pad_elevation_m"])

				var lat_pad_w: float = 1.0 - _smooth_range(26.5, 42.0, absf(w_r))
				var bench_s_w: float = 0.0
				if s_r < -22.5:
					bench_s_w = 1.0 - _smooth_range(22.5, 38.0, -s_r)
				elif s_r <= 0.5:
					bench_s_w = 1.0
				else:
					bench_s_w = 1.0 - _smooth_range(0.5, 5.5, s_r)

				var bay_s_w: float = _smooth_range(0.5, 5.5, s_r) * (1.0 - _smooth_range(23.0, 36.0, s_r))
				var bench_blend: float = lat_pad_w * bench_s_w
				var bay_blend: float = lat_pad_w * bay_s_w

				if bench_blend > 0.001:
					elev = lerpf(elev, pad_y, bench_blend)
				if bay_blend > 0.001:
					elev = lerpf(elev, minf(elev, sea_level - 2.6), bay_blend)
				suppress_stacks = maxf(suppress_stacks, 1.0 - _smooth_range(outer_r_cove * 0.65, outer_r_cove, dv_r.length()))

			elif ftype == FEATURE_CLIFF_COMPOUND:
				var center_l: Vector2 = feat["pos_xz"]
				var dist_l: float = Vector2(x - center_l.x, z - center_l.y).length()
				var pad_r: float = float(feat["pad_radius_m"])
				var blend_r: float = pad_r + 22.0
				if dist_l > blend_r:
					continue
				var flat_w: float = 1.0 - _smooth_range(pad_r * 0.78, blend_r, dist_l)
				elev = lerpf(elev, float(feat["pad_elevation_m"]), flat_w)
				suppress_stacks = maxf(suppress_stacks, flat_w)

			elif ftype == FEATURE_HILLTOP_CHAPEL:
				var center_h: Vector2 = feat["pos_xz"]
				var dist_h: float = Vector2(x - center_h.x, z - center_h.y).length()
				var h_pad_r: float = float(feat["pad_radius_m"])
				var h_blend_r: float = h_pad_r + 18.0
				if dist_h > h_blend_r:
					continue
				# Gentle meadow crown grading so the hill keeps a soft natural grassy contour right up to the chapel walls
				var h_flat_w: float = 1.0 - _smooth_range(h_pad_r * 0.65, h_blend_r, dist_h)
				elev = lerpf(elev, float(feat["pad_elevation_m"]), h_flat_w * 0.88)
				suppress_stacks = maxf(suppress_stacks, h_flat_w)

	return {
		"elevation": elev,
		"suppress_stacks": suppress_stacks,
	}


func sample_roof_or_ground_for_scatter(
	x: float,
	z: float,
	raw_elev: float,
	sea_level: float,
	sampler: ArchipelagoTopographySampler
) -> float:
	# Over the interior roof of a 3D Sea Cave, return the outer mountain cap height so trees & heather
	# grow seamlessly across the headland above the tunnel without leaving a deforested clear-cut strip!
	var mcx: int = int(floorf(x / MACRO_CELL_M))
	var mcz: int = int(floorf(z / MACRO_CELL_M))
	for dz in range(-1, 2):
		for dx in range(-1, 2):
			var feat: Dictionary = _get_macro_cell_feature(Vector2i(mcx + dx, mcz + dz), sampler)
			if feat.is_empty() or int(feat["type"]) != FEATURE_SEA_CAVE:
				continue
			var center_c: Vector2 = feat["pos_xz"]
			var dv := Vector2(x - center_c.x, z - center_c.y)
			var half_len: float = float(feat["half_len_m"])
			var trench_outer_hw: float = float(feat["clear_half_width_m"]) + float(feat["wall_blend_m"])
			var cap_hw: float = trench_outer_hw + CAVE_CAP_OVERLAP_M
			var dir_u: Vector2 = feat["axis_u"]
			var dir_v := Vector2(-dir_u.y, dir_u.x)
			var s: float = dv.dot(dir_u)
			var w: float = dv.dot(dir_v)
			if absf(s) <= half_len - 8.0 and absf(w) <= cap_hw:
				var nat_y: float = sampler.sample_base_land_elevation_no_features_xz(x, z)
				var inner_hw: float = float(feat["clear_half_width_m"]) + 3.2
				var ceiling_h: float = float(feat["ceiling_height_m"])
				var arch_ratio: float = clampf(absf(w) / maxf(inner_hw, 1.0), 0.0, 1.0)
				var under_arch_y: float = sea_level + ceiling_h * sqrt(maxf(0.0, 1.0 - arch_ratio * arch_ratio))
				var lintel_mask: float = 1.0 - _smooth_range(inner_hw * 0.68, trench_outer_hw, absf(w))
				return maxf(nat_y, lerpf(nat_y, under_arch_y + 6.5, lintel_mask))
	return raw_elev


func get_features_owned_by_chunk(
	cx: int,
	cz: int,
	chunk_size_m: float,
	sampler: ArchipelagoTopographySampler
) -> Array[Dictionary]:
	var results: Array[Dictionary] = []
	var half_cs: float = chunk_size_m * 0.5
	var min_x: float = float(cx) * chunk_size_m - half_cs
	var max_x: float = float(cx) * chunk_size_m + half_cs
	var min_z: float = float(cz) * chunk_size_m - half_cs
	var max_z: float = float(cz) * chunk_size_m + half_cs

	var m_min_x: int = int(floorf(min_x / MACRO_CELL_M)) - 1
	var m_max_x: int = int(floorf(max_x / MACRO_CELL_M)) + 1
	var m_min_z: int = int(floorf(min_z / MACRO_CELL_M)) - 1
	var m_max_z: int = int(floorf(max_z / MACRO_CELL_M)) + 1

	for mcz in range(m_min_z, m_max_z + 1):
		for mcx in range(m_min_x, m_max_x + 1):
			var feat: Dictionary = _get_macro_cell_feature(Vector2i(mcx, mcz), sampler)
			if feat.is_empty():
				continue
			var pos_xz: Vector2 = feat["pos_xz"]
			var owner_cx: int = int(roundf(pos_xz.x / chunk_size_m))
			var owner_cz: int = int(roundf(pos_xz.y / chunk_size_m))
			if owner_cx == cx and owner_cz == cz:
				results.append(feat)

	return results


func build_feature_geometry(
	feat: Dictionary,
	build_collision: bool,
	sampler: ArchipelagoTopographySampler = null
) -> Dictionary:
	var ftype: int = int(feat.get("type", FEATURE_NONE))
	if ftype == FEATURE_SEA_ARCH:
		return _build_sea_arch_geometry(feat, build_collision)
	if ftype == FEATURE_SEA_CAVE:
		return _build_sea_cave_geometry(feat, build_collision, sampler)
	if ftype == FEATURE_RORBU_COVE:
		return _structure_builder.build_rorbu_cove_geometry(feat, build_collision)
	if ftype == FEATURE_CLIFF_COMPOUND:
		return _structure_builder.build_cliff_compound_geometry(feat, build_collision)
	if ftype == FEATURE_HILLTOP_CHAPEL:
		return _structure_builder.build_hilltop_chapel_geometry(feat, build_collision)
	return {}


func has_cave_overlapping_chunk(
	center_x: float,
	center_z: float,
	chunk_size_m: float,
	sampler: ArchipelagoTopographySampler
) -> bool:
	var half_cs: float = chunk_size_m * 0.5
	var m_min_x: int = int(floorf((center_x - half_cs) / MACRO_CELL_M)) - 1
	var m_max_x: int = int(floorf((center_x + half_cs) / MACRO_CELL_M)) + 1
	var m_min_z: int = int(floorf((center_z - half_cs) / MACRO_CELL_M)) - 1
	var m_max_z: int = int(floorf((center_z + half_cs) / MACRO_CELL_M)) + 1
	for mcz in range(m_min_z, m_max_z + 1):
		for mcx in range(m_min_x, m_max_x + 1):
			var feat: Dictionary = _get_macro_cell_feature(Vector2i(mcx, mcz), sampler)
			if not feat.is_empty() and int(feat.get("type", FEATURE_NONE)) == FEATURE_SEA_CAVE:
				return true
	return false


func has_structure_overlapping_chunk(
	center_x: float,
	center_z: float,
	chunk_size_m: float,
	sampler: ArchipelagoTopographySampler
) -> bool:
	var half_cs: float = chunk_size_m * 0.5
	var m_min_x: int = int(floorf((center_x - half_cs) / MACRO_CELL_M)) - 1
	var m_max_x: int = int(floorf((center_x + half_cs) / MACRO_CELL_M)) + 1
	var m_min_z: int = int(floorf((center_z - half_cs) / MACRO_CELL_M)) - 1
	var m_max_z: int = int(floorf((center_z + half_cs) / MACRO_CELL_M)) + 1
	for mcz in range(m_min_z, m_max_z + 1):
		for mcx in range(m_min_x, m_max_x + 1):
			var feat: Dictionary = _get_macro_cell_feature(Vector2i(mcx, mcz), sampler)
			if feat.is_empty():
				continue
			var ft: int = int(feat.get("type", FEATURE_NONE))
			if ft == FEATURE_RORBU_COVE or ft == FEATURE_CLIFF_COMPOUND or ft == FEATURE_HILLTOP_CHAPEL:
				return true
	return false


func is_prop_suppressed_xz(
	x: float,
	z: float,
	sampler: ArchipelagoTopographySampler
) -> bool:
	var mcx: int = int(floorf(x / MACRO_CELL_M))
	var mcz: int = int(floorf(z / MACRO_CELL_M))
	for dz in range(-1, 2):
		for dx in range(-1, 2):
			var feat: Dictionary = _get_macro_cell_feature(Vector2i(mcx + dx, mcz + dz), sampler)
			if feat.is_empty():
				continue
			var ft: int = int(feat.get("type", FEATURE_NONE))
			var center: Vector2 = feat["pos_xz"]
			var dv := Vector2(x - center.x, z - center.y)
			if ft == FEATURE_RORBU_COVE:
				if dv.length_squared() <= 36.0 * 36.0:
					return true
			elif ft == FEATURE_CLIFF_COMPOUND:
				var r_excl: float = float(feat["pad_radius_m"]) + 1.5
				if dv.length_squared() <= r_excl * r_excl:
					return true
			elif ft == FEATURE_HILLTOP_CHAPEL:
				# Tight 12.5m exclusion lets wild heather & pines grow right up around the grassy churchyard!
				if dv.length_squared() <= 12.5 * 12.5:
					return true
	return false


func _get_macro_cell_feature(cell: Vector2i, sampler: ArchipelagoTopographySampler) -> Dictionary:
	_cache_mutex.lock()
	if _cell_cache.has(cell):
		var cached: Dictionary = _cell_cache[cell]
		_cache_mutex.unlock()
		return cached
	_cache_mutex.unlock()

	var empty := {}
	if _cfg == null or sampler == null:
		_cache_mutex.lock()
		_cell_cache[cell] = empty
		_cache_mutex.unlock()
		return empty

	var u_jx: float = lerpf(CELL_MARGIN_FRAC, 1.0 - CELL_MARGIN_FRAC, _hash_cell(cell.x, cell.y, 13))
	var u_jz: float = lerpf(CELL_MARGIN_FRAC, 1.0 - CELL_MARGIN_FRAC, _hash_cell(cell.x, cell.y, 29))
	var fx: float = (float(cell.x) + u_jx) * MACRO_CELL_M
	var fz: float = (float(cell.y) + u_jz) * MACRO_CELL_M

	# Keep immediate origin launch area clear
	if fx * fx + fz * fz < SPAWN_EXCLUSION_RADIUS_M * SPAWN_EXCLUSION_RADIUS_M:
		_cache_mutex.lock()
		_cell_cache[cell] = empty
		_cache_mutex.unlock()
		return empty

	var cont: float = sampler.sample_base_continental_xz(fx, fz)
	var sea: float = _cfg.sea_level_m
	var result: Dictionary = empty

	# Skip deep open ocean far from any island or stack
	if cont < -0.42:
		_cache_mutex.lock()
		_cell_cache[cell] = empty
		_cache_mutex.unlock()
		return empty

	# 1. Rare regional Cliff-Top Lighthouse Compounds (1 eligible cell per 3x3 macro block -> >= 1.25km apart!)
	var lighthouse_cell_eligible: bool = (posmod(cell.x, 3) == 1) and (posmod(cell.y, 3) == 1)
	if lighthouse_cell_eligible and _cfg.cliff_compound_density > 0.001:
		if _hash_cell(cell.x, cell.y, 83) <= clampf(_cfg.cliff_compound_density * 1.35, 0.0, 1.0):
			result = _try_plan_cliff_compound(cell, fx, fz, sea, sampler)

	# 2. Sparse Hilltop Stave Chapels & Mountain Hermitages ("on top or near the top of the odd hill", 2x2 lattice!)
	var chapel_cell_eligible: bool = (posmod(cell.x, 2) == 0) and (posmod(cell.y, 2) == 0)
	if result.is_empty() and chapel_cell_eligible and _cfg.hilltop_chapel_density > 0.001 and cont >= 0.05:
		if _hash_cell(cell.x, cell.y, 67) <= _cfg.hilltop_chapel_density:
			result = _try_plan_hilltop_chapel(cell, sea, sampler)

	# 3. Rotate priority across coastal cells for Rorbu Fishing Coves, Sea Caves, and Offshore Sea Arches
	var order_seed: int = int(floorf(_hash_cell(cell.x, cell.y, 31) * 3.0)) % 3
	for step_k in range(3):
		if not result.is_empty():
			break
		var slot: int = (order_seed + step_k) % 3
		if slot == 0 and _cfg.cove_village_density > 0.001 and cont >= -0.22 and cont <= 0.36:
			if _hash_cell(cell.x, cell.y, 71) <= _cfg.cove_village_density:
				result = _try_plan_rorbu_cove(cell, fx, fz, sea, sampler)
		elif slot == 1 and _cfg.sea_cave_density > 0.001 and cont >= -0.05 and cont <= 0.44:
			if _hash_cell(cell.x, cell.y, 61) <= _cfg.sea_cave_density:
				result = _try_plan_sea_cave(cell, fx, fz, sea, sampler)
		elif slot == 2 and _cfg.sea_arch_density > 0.001 and cont >= -0.35 and cont <= -0.04:
			if _hash_cell(cell.x, cell.y, 43) <= _cfg.sea_arch_density:
				result = _try_plan_sea_arch(cell, fx, fz, sea, sampler)

	_cache_mutex.lock()
	_cell_cache[cell] = result
	_cache_mutex.unlock()
	return result


func _try_plan_hilltop_chapel(
	cell: Vector2i,
	sea: float,
	sampler: ArchipelagoTopographySampler
) -> Dictionary:
	# Search a 4x4 grid inside this 2x2-spaced macro cell for the highest convex upland hilltop or ridge shoulder
	var best_pt := Vector2.ZERO
	var best_h: float = -1.0
	var best_vista := Vector2(0.0, 1.0)
	var best_prominence: float = -1.0

	for sz_i in range(4):
		for sx_i in range(4):
			var cx: float = (float(cell.x) + 0.16 + float(sx_i) * 0.22) * MACRO_CELL_M
			var cz: float = (float(cell.y) + 0.16 + float(sz_i) * 0.22) * MACRO_CELL_M
			if cx * cx + cz * cz < SPAWN_EXCLUSION_RADIUS_M * SPAWN_EXCLUSION_RADIUS_M:
				continue

			var h0: float = sampler.sample_base_land_elevation_no_features_xz(cx, cz) - sea
			# Upland moorland / sub-alpine hilltops & shoulders (78m .. 235m ASL)
			if h0 < 78.0 or h0 > 235.0:
				continue

			var lower_neighbors: int = 0
			var sum_drop: float = 0.0
			var blocked_by_cliff: bool = false
			var steepest_drop: float = -1.0e9
			var vista_dir := Vector2(0.0, 1.0)

			for ang_i in range(8):
				var ang: float = TAU * float(ang_i) / 8.0
				var dir_p := Vector2(cos(ang), sin(ang))
				var h_near: float = sampler.sample_base_land_elevation_no_features_xz(
					cx + dir_p.x * 38.0, cz + dir_p.y * 38.0
				) - sea
				# Must not sit in a ditch or pressed under a steep higher wall (+9m max rise on one side for shoulder sites)
				if h_near > h0 + 9.0 or h_near < 18.0:
					blocked_by_cliff = true
					break
				if h_near < h0 - 1.5:
					lower_neighbors += 1
				sum_drop += (h0 - h_near)

				# Face the chapel lychgate & bell-gable toward the grandest 140m downhill fjord vista!
				var h_vista: float = sampler.sample_base_land_elevation_no_features_xz(
					cx + dir_p.x * 145.0, cz + dir_p.y * 145.0
				) - sea
				var drop_vista: float = h0 - h_vista
				if drop_vista > steepest_drop:
					steepest_drop = drop_vista
					vista_dir = dir_p

			# Require >= 5 of 8 directions dropping downhill and net positive prominence (true hilltop or brow!)
			if blocked_by_cliff or lower_neighbors < 5 or sum_drop < 16.0 or steepest_drop < 32.0:
				continue

			var score: float = sum_drop * 1.5 + steepest_drop * 0.6 + h0 * 0.15
			if score > best_prominence:
				best_prominence = score
				best_pt = Vector2(cx, cz)
				best_h = h0
				best_vista = vista_dir

	if best_prominence < 0.0:
		return {}

	var is_stave: bool = _hash_cell(cell.x, cell.y, 509) > 0.42
	return {
		"type": FEATURE_HILLTOP_CHAPEL,
		"cell": cell,
		"pos_xz": best_pt,
		"sea_level_m": sea,
		"axis_u": best_vista,
		"pad_elevation_m": sea + best_h,
		"pad_radius_m": 13.5,
		"is_stave_kirke": is_stave,
		"salt": int(_hash_cell(cell.x, cell.y, 523) * 100000.0),
	}


func _try_plan_rorbu_cove(
	cell: Vector2i,
	_fx: float,
	_fz: float,
	sea: float,
	sampler: ArchipelagoTopographySampler
) -> Dictionary:
	# Probe 3x3 interior anchors + bisect directly onto the exact shoreline contour (y = sea + 2.2m)!
	for sz_i in range(3):
		for sx_i in range(3):
			var sub_idx: int = sz_i * 3 + sx_i
			var px: float = (float(cell.x) + 0.22 + float(sx_i) * 0.28) * MACRO_CELL_M
			var pz: float = (float(cell.y) + 0.22 + float(sz_i) * 0.28) * MACRO_CELL_M
			if px * px + pz * pz < SPAWN_EXCLUSION_RADIUS_M * SPAWN_EXCLUSION_RADIUS_M:
				continue

			# Estimate local seaward direction from macro continental gradient
			var ge: float = 34.0
			var gx: float = sampler.sample_base_continental_xz(px + ge, pz) - sampler.sample_base_continental_xz(px - ge, pz)
			var gz: float = sampler.sample_base_continental_xz(px, pz + ge) - sampler.sample_base_continental_xz(px, pz - ge)
			var grad := Vector2(gx, gz)
			if grad.length_squared() < 1e-5:
				continue
			var seaward_u: Vector2 = -grad.normalized()

			# Bracket shoreline between 85m landward and 85m seaward
			var land_pt: Vector2 = Vector2(px, pz) - seaward_u * 85.0
			var sea_pt: Vector2 = Vector2(px, pz) + seaward_u * 85.0
			var h_land_bracket: float = sampler.sample_base_land_elevation_no_features_xz(land_pt.x, land_pt.y) - sea
			var h_sea_bracket: float = sampler.sample_base_land_elevation_no_features_xz(sea_pt.x, sea_pt.y) - sea
			if h_land_bracket < 12.0 or h_sea_bracket > -2.0:
				continue

			# 5-step binary search lands right on the shoreline contour regardless of coastal cliff steepness!
			var lo_pt: Vector2 = land_pt
			var hi_pt: Vector2 = sea_pt
			for _b_i in range(5):
				var mid_pt: Vector2 = (lo_pt + hi_pt) * 0.5
				var hm: float = sampler.sample_base_land_elevation_no_features_xz(mid_pt.x, mid_pt.y) - sea
				if hm > 2.2:
					lo_pt = mid_pt
				else:
					hi_pt = mid_pt

			var shore_pt: Vector2 = (lo_pt + hi_pt) * 0.5
			var margin_m: float = 54.0
			var cell_min_x: float = float(cell.x) * MACRO_CELL_M + margin_m
			var cell_max_x: float = float(cell.x + 1) * MACRO_CELL_M - margin_m
			var cell_min_z: float = float(cell.y) * MACRO_CELL_M + margin_m
			var cell_max_z: float = float(cell.y + 1) * MACRO_CELL_M - margin_m
			if shore_pt.x < cell_min_x or shore_pt.x > cell_max_x or shore_pt.y < cell_min_z or shore_pt.y > cell_max_z:
				continue

			# Verify navigable cove water out front (+seaward_u) and dramatic Lofoten island backing behind (-seaward_u)
			var h_sea1: float = sampler.sample_base_land_elevation_no_features_xz(
				shore_pt.x + seaward_u.x * 28.0, shore_pt.y + seaward_u.y * 28.0
			) - sea
			var h_sea2: float = sampler.sample_base_land_elevation_no_features_xz(
				shore_pt.x + seaward_u.x * 75.0, shore_pt.y + seaward_u.y * 75.0
			) - sea
			if h_sea1 > -1.0 or h_sea2 > -2.0:
				continue

			var h_back: float = sampler.sample_base_land_elevation_no_features_xz(
				shore_pt.x - seaward_u.x * 28.0, shore_pt.y - seaward_u.y * 28.0
			) - sea
			if h_back < 10.0 or h_back > 125.0:
				continue

			# Ensure lateral shoreline continuity on both sides (tucked in a cove/shore, not dangling on a tiny skerry)
			var right_v := Vector2(-seaward_u.y, seaward_u.x)
			var h_lat_l: float = sampler.sample_base_land_elevation_no_features_xz(
				shore_pt.x - seaward_u.x * 14.0 - right_v.x * 32.0,
				shore_pt.y - seaward_u.y * 14.0 - right_v.y * 32.0
			) - sea
			var h_lat_r: float = sampler.sample_base_land_elevation_no_features_xz(
				shore_pt.x - seaward_u.x * 14.0 + right_v.x * 32.0,
				shore_pt.y - seaward_u.y * 14.0 + right_v.y * 32.0
			) - sea
			if h_lat_l < 2.0 or h_lat_r < 2.0:
				continue

			return {
				"type": FEATURE_RORBU_COVE,
				"cell": cell,
				"pos_xz": shore_pt,
				"sea_level_m": sea,
				"axis_u": seaward_u,
				"pad_elevation_m": sea + 3.2,
				"clear_radius_m": 52.0,
				"salt": int(_hash_cell(cell.x, cell.y, 401 + sub_idx) * 100000.0),
			}

	return {}


func _try_plan_cliff_compound(
	cell: Vector2i,
	_fx: float,
	_fz: float,
	sea: float,
	sampler: ArchipelagoTopographySampler
) -> Dictionary:
	# Scan 4x4 candidates inside this regional 3x3-spaced cape cell for the most dramatic cliff-top promontory tip!
	var best_pt := Vector2.ZERO
	var best_h: float = 0.0
	var best_seaward := Vector2(0.0, -1.0)
	var best_cape_score: float = -1.0

	for sz_i in range(4):
		for sx_i in range(4):
			var cx: float = (float(cell.x) + 0.16 + float(sx_i) * 0.22) * MACRO_CELL_M
			var cz: float = (float(cell.y) + 0.16 + float(sz_i) * 0.22) * MACRO_CELL_M
			if cx * cx + cz * cz < SPAWN_EXCLUSION_RADIUS_M * SPAWN_EXCLUSION_RADIUS_M:
				continue

			var h0: float = sampler.sample_base_land_elevation_no_features_xz(cx, cz) - sea
			if h0 < 34.0 or h0 > 165.0:
				continue

			# Must sit right near a cliff brink (at least 2 of 8 directions at 82m drop steeply to open sea)
			# AND at the end of a true jutting promontory / cape (>= 5 of 8 directions at 195m are open sea = 225+ deg ocean!)
			var near_sea_dirs: int = 0
			var far_sea_dirs: int = 0
			var seaward_sum := Vector2.ZERO
			var pad_supported: bool = true

			for ang_i in range(8):
				var ang: float = TAU * float(ang_i) / 8.0
				var dir_p := Vector2(cos(ang), sin(ang))
				var h_pad_edge: float = sampler.sample_base_land_elevation_no_features_xz(
					cx + dir_p.x * 16.0, cz + dir_p.y * 16.0
				) - sea
				if h_pad_edge < 14.0:
					pad_supported = false
					break
				if sampler.sample_base_land_elevation_no_features_xz(cx + dir_p.x * 95.0, cz + dir_p.y * 95.0) <= sea + 1.0:
					near_sea_dirs += 1
				if sampler.sample_base_land_elevation_no_features_xz(cx + dir_p.x * 285.0, cz + dir_p.y * 285.0) <= sea - 0.5:
					far_sea_dirs += 1
					seaward_sum += dir_p

			if not pad_supported or near_sea_dirs < 2 or far_sea_dirs < 5:
				continue

			var score: float = float(far_sea_dirs) * 25.0 + float(near_sea_dirs) * 12.0 + h0 * 0.2
			if score > best_cape_score:
				best_cape_score = score
				best_pt = Vector2(cx, cz)
				best_h = h0
				best_seaward = seaward_sum.normalized() if seaward_sum.length_squared() > 0.01 else Vector2(0.0, -1.0)

	if best_cape_score < 0.0:
		return {}

	return {
		"type": FEATURE_CLIFF_COMPOUND,
		"cell": cell,
		"pos_xz": best_pt,
		"sea_level_m": sea,
		"axis_u": best_seaward,
		"pad_elevation_m": sea + best_h,
		"pad_radius_m": 19.0,
		"salt": int(_hash_cell(cell.x, cell.y, 463) * 100000.0),
	}


func _try_plan_sea_arch(
	cell: Vector2i,
	fx: float,
	fz: float,
	sea: float,
	sampler: ArchipelagoTopographySampler
) -> Dictionary:
	# Orient arch span roughly toward shore gradient so pilots flying along channels face the arch window
	var grad_eps: float = 35.0
	var gx: float = sampler.sample_base_continental_xz(fx + grad_eps, fz) - sampler.sample_base_continental_xz(fx - grad_eps, fz)
	var gz: float = sampler.sample_base_continental_xz(fx, fz + grad_eps) - sampler.sample_base_continental_xz(fx, fz - grad_eps)
	var grad_vec := Vector2(gx, gz)
	var axis_u: Vector2
	if grad_vec.length_squared() > 1e-5:
		var jitter_ang: float = (_hash_cell(cell.x, cell.y, 79) - 0.5) * 0.75
		axis_u = grad_vec.normalized().rotated(jitter_ang)
	else:
		var rand_ang: float = _hash_cell(cell.x, cell.y, 79) * PI
		axis_u = Vector2(cos(rand_ang), sin(rand_ang))

	var half_span_m: float = lerpf(34.0, 54.0, _hash_cell(cell.x, cell.y, 97))
	var leg_radius_m: float = lerpf(15.0, 22.0, _hash_cell(cell.x, cell.y, 109))

	# Ensure the window approach perpendicular to the arch is open water on both sides
	var fly_dir := Vector2(-axis_u.y, axis_u.x)
	for check_d in [-95.0, 95.0]:
		var px: float = fx + fly_dir.x * check_d
		var pz: float = fz + fly_dir.y * check_d
		if sampler.sample_base_land_elevation_no_features_xz(px, pz) > sea + 8.0:
			return {}

	var is_gothic: bool = _hash_cell(cell.x, cell.y, 127) > 0.52
	var clear_height_m: float = lerpf(38.0, 68.0, _hash_cell(cell.x, cell.y, 139))
	var crown_thick_m: float = lerpf(10.0, 16.0, _hash_cell(cell.x, cell.y, 151))

	return {
		"type": FEATURE_SEA_ARCH,
		"cell": cell,
		"pos_xz": Vector2(fx, fz),
		"sea_level_m": sea,
		"axis_u": axis_u,
		"half_span_m": half_span_m,
		"leg_radius_m": leg_radius_m,
		"clear_height_m": clear_height_m,
		"crown_thick_m": crown_thick_m,
		"is_gothic": is_gothic,
		"clear_radius_m": half_span_m + leg_radius_m + 24.0,
		"salt": int(_hash_cell(cell.x, cell.y, 173) * 100000.0),
	}


func _try_plan_sea_cave(
	cell: Vector2i,
	fx: float,
	fz: float,
	sea: float,
	sampler: ArchipelagoTopographySampler
) -> Dictionary:
	# Scan 3x3 candidate anchors for a true ridge/peninsula wall:
	# - Continuous elevated mountain extending perpendicular (+-axis_v) on BOTH flanks (no side water inlets!)
	# - Open water approaches along +-axis_u beyond the natural coastal cliff portals
	var step_off: float = 80.0
	var offsets: Array[Vector2] = [
		Vector2.ZERO,
		Vector2(step_off, 0.0),
		Vector2(-step_off, 0.0),
		Vector2(0.0, step_off),
		Vector2(0.0, -step_off),
		Vector2(step_off, step_off),
		Vector2(-step_off, step_off),
		Vector2(step_off, -step_off),
		Vector2(-step_off, -step_off),
	]

	var clear_hw: float = lerpf(19.0, 22.5, _hash_cell(cell.x, cell.y, 211))
	var wall_blend: float = 14.0
	var outer_hw: float = clear_hw + wall_blend
	var cap_hw: float = outer_hw + CAVE_CAP_OVERLAP_M
	var ceiling_h: float = lerpf(27.0, 35.0, _hash_cell(cell.x, cell.y, 223))

	for off in offsets:
		var ax: float = fx + off.x
		var az: float = fz + off.y
		if ax * ax + az * az < SPAWN_EXCLUSION_RADIUS_M * SPAWN_EXCLUSION_RADIUS_M:
			continue

		var center_h: float = sampler.sample_base_land_elevation_no_features_xz(ax, az) - sea
		if center_h < ceiling_h + 20.0 or center_h > 230.0:
			continue

		for a_idx in range(8):
			var ang: float = (float(a_idx) + _hash_cell(cell.x, cell.y, 191) * 0.5) * (PI / 8.0)
			var dir_u := Vector2(cos(ang), sin(ang))
			var dir_v := Vector2(-dir_u.y, dir_u.x)

			# 1. Require a wide continuous ridge perpendicular to the tunnel (+-dir_v) so ground NEVER drops into sea beside it
			var flank_l1: float = sampler.sample_base_land_elevation_no_features_xz(
				ax - dir_v.x * outer_hw, az - dir_v.y * outer_hw
			) - sea
			var flank_r1: float = sampler.sample_base_land_elevation_no_features_xz(
				ax + dir_v.x * outer_hw, az + dir_v.y * outer_hw
			) - sea
			if flank_l1 < ceiling_h + 10.0 or flank_r1 < ceiling_h + 10.0:
				continue

			var outer_flank_d: float = outer_hw + 44.0
			var flank_l2: float = sampler.sample_base_land_elevation_no_features_xz(
				ax - dir_v.x * outer_flank_d, az - dir_v.y * outer_flank_d
			) - sea
			var flank_r2: float = sampler.sample_base_land_elevation_no_features_xz(
				ax + dir_v.x * outer_flank_d, az + dir_v.y * outer_flank_d
			) - sea
			if flank_l2 < 26.0 or flank_r2 < 26.0:
				continue

			# 2. March outward along -dir_u and +dir_u to place portals flush with the natural coastal cliff contour
			var l_neg: float = _march_to_cliff_portal(ax, az, -dir_u, dir_v, outer_hw, ceiling_h, sea, sampler)
			if l_neg < 30.0:
				continue
			var l_pos: float = _march_to_cliff_portal(ax, az, dir_u, dir_v, outer_hw, ceiling_h, sea, sampler)
			if l_pos < 30.0:
				continue

			# 3. Verify open sea beyond both natural cliff portals (no beach berms or inland pockets!)
			var neg_near: float = sampler.sample_base_land_elevation_no_features_xz(
				ax - dir_u.x * (l_neg + 48.0), az - dir_u.y * (l_neg + 48.0)
			) - sea
			var pos_near: float = sampler.sample_base_land_elevation_no_features_xz(
				ax + dir_u.x * (l_pos + 48.0), az + dir_u.y * (l_pos + 48.0)
			) - sea
			if neg_near > 10.0 or pos_near > 10.0:
				continue

			var neg_sea1: float = sampler.sample_base_land_elevation_no_features_xz(
				ax - dir_u.x * (l_neg + 92.0), az - dir_u.y * (l_neg + 92.0)
			) - sea
			var pos_sea1: float = sampler.sample_base_land_elevation_no_features_xz(
				ax + dir_u.x * (l_pos + 92.0), az + dir_u.y * (l_pos + 92.0)
			) - sea
			if neg_sea1 > 0.5 or pos_sea1 > 0.5:
				continue

			var neg_sea2: float = sampler.sample_base_land_elevation_no_features_xz(
				ax - dir_u.x * (l_neg + 145.0), az - dir_u.y * (l_neg + 145.0)
			) - sea
			var pos_sea2: float = sampler.sample_base_land_elevation_no_features_xz(
				ax + dir_u.x * (l_pos + 145.0), az + dir_u.y * (l_pos + 145.0)
			) - sea
			if neg_sea2 > 0.5 or pos_sea2 > 0.5:
				continue

			# Recenter tunnel midway between its two flush cliff portals
			var shift_s: float = (l_pos - l_neg) * 0.5
			var cx: float = ax + dir_u.x * shift_s
			var cz: float = az + dir_u.y * shift_s
			var half_len: float = (l_neg + l_pos) * 0.5

			# Ensure recentered cave stays inside its macro cell so 3x3 neighbor lookup covers 100% of trench reach
			if int(floorf(cx / MACRO_CELL_M)) != cell.x or int(floorf(cz / MACRO_CELL_M)) != cell.y:
				continue

			# 4. Final lateral integrity check along the entire tunnel span: both sidewalls & overlap wings stay solidly on land
			var sidewalls_solid: bool = true
			for u_chk in [-0.85, -0.45, 0.0, 0.45, 0.85]:
				var sx: float = cx + dir_u.x * (u_chk * half_len)
				var sz: float = cz + dir_u.y * (u_chk * half_len)
				var hl: float = sampler.sample_base_land_elevation_no_features_xz(
					sx - dir_v.x * outer_hw, sz - dir_v.y * outer_hw
				) - sea
				var hr: float = sampler.sample_base_land_elevation_no_features_xz(
					sx + dir_v.x * outer_hw, sz + dir_v.y * outer_hw
				) - sea
				var hl_cap: float = sampler.sample_base_land_elevation_no_features_xz(
					sx - dir_v.x * cap_hw, sz - dir_v.y * cap_hw
				) - sea
				var hr_cap: float = sampler.sample_base_land_elevation_no_features_xz(
					sx + dir_v.x * cap_hw, sz + dir_v.y * cap_hw
				) - sea
				if hl < 18.0 or hr < 18.0 or hl_cap < 8.0 or hr_cap < 8.0:
					sidewalls_solid = false
					break
			if not sidewalls_solid:
				continue

			return {
				"type": FEATURE_SEA_CAVE,
				"cell": cell,
				"pos_xz": Vector2(cx, cz),
				"sea_level_m": sea,
				"axis_u": dir_u,
				"half_len_m": half_len,
				"trench_total_half_len_m": half_len + 135.0,
				"clear_half_width_m": clear_hw,
				"wall_blend_m": wall_blend,
				"ceiling_height_m": ceiling_h,
				"salt": int(_hash_cell(cell.x, cell.y, 239) * 100000.0),
			}

	return {}


func _march_to_cliff_portal(
	ax: float,
	az: float,
	ray_dir: Vector2,
	perp_v: Vector2,
	outer_hw: float,
	ceiling_h: float,
	sea: float,
	sampler: ArchipelagoTopographySampler
) -> float:
	var last_valid_d: float = -1.0
	var min_brow_h: float = ceiling_h * 0.68
	for step_idx in range(2, 10): # 32m .. 144m
		var d: float = float(step_idx) * 16.0
		var px: float = ax + ray_dir.x * d
		var pz: float = az + ray_dir.y * d
		var hc: float = sampler.sample_base_land_elevation_no_features_xz(px, pz) - sea
		var hl: float = sampler.sample_base_land_elevation_no_features_xz(
			px - perp_v.x * outer_hw, pz - perp_v.y * outer_hw
		) - sea
		var hr: float = sampler.sample_base_land_elevation_no_features_xz(
			px + perp_v.x * outer_hw, pz + perp_v.y * outer_hw
		) - sea
		if hc >= min_brow_h and hl >= 16.0 and hr >= 16.0:
			last_valid_d = d
		else:
			break
	return last_valid_d


func _build_sea_arch_geometry(feat: Dictionary, build_collision: bool) -> Dictionary:
	var sea: float = float(feat["sea_level_m"])
	var axis_u: Vector2 = feat["axis_u"]
	var axis_v := Vector2(-axis_u.y, axis_u.x)
	var half_span: float = float(feat["half_span_m"])
	var leg_r: float = float(feat["leg_radius_m"])
	var clear_h: float = float(feat["clear_height_m"])
	var crown_thick: float = float(feat["crown_thick_m"])
	var is_gothic: bool = bool(feat["is_gothic"])
	var salt_f: float = float(int(feat["salt"]) % 997)

	var vertices := PackedVector3Array()
	var colors := PackedColorArray()
	var indices := PackedInt32Array()
	var ring_centers: Array[Vector3] = []

	var base_sink_y: float = sea - 10.0
	var crown_center_y: float = sea + clear_h + crown_thick * 0.85

	for r_idx in range(ARCH_RINGS):
		var t: float = float(r_idx) / float(ARCH_RINGS - 1)
		var u_sym: float = t * 2.0 - 1.0 # -1 .. +1
		var abs_u: float = absf(u_sym)

		var arch_shape: float
		if is_gothic:
			arch_shape = 1.0 - pow(abs_u, 1.55)
		else:
			arch_shape = 1.0 - pow(abs_u, 2.15)

		var s_pos: float = u_sym * half_span
		var cy: float = lerpf(base_sink_y, crown_center_y, arch_shape)

		# Tangent along arch curve in (s, y) plane to orient cross-section rings cleanly
		var du: float = 0.02
		var u_next: float = clampf(u_sym + du, -1.0, 1.0)
		var u_prev: float = clampf(u_sym - du, -1.0, 1.0)
		var sh_next: float = 1.0 - pow(absf(u_next), 1.55 if is_gothic else 2.15)
		var sh_prev: float = 1.0 - pow(absf(u_prev), 1.55 if is_gothic else 2.15)
		var tang_2d := Vector2((u_next - u_prev) * half_span, (sh_next - sh_prev) * (crown_center_y - base_sink_y)).normalized()
		var nrm_in_plane := Vector2(-tang_2d.y, tang_2d.x) # Points radially outward/upward over the arch

		var rad_in_plane: float = lerpf(crown_thick, leg_r, pow(abs_u, 1.35))
		var rad_depth: float = lerpf(crown_thick * 1.35, leg_r * 1.28, pow(abs_u, 1.2))

		var c_world := Vector3(axis_u.x * s_pos, cy, axis_u.y * s_pos)
		ring_centers.append(c_world)

		for side_i in range(ARCH_SIDES):
			var phi: float = TAU * float(side_i) / float(ARCH_SIDES)
			var c_phi: float = cos(phi) # +1 = top/outer crest, -1 = inner/underside soffit
			var s_phi: float = sin(phi) # lateral thickness along flight axis

			# Flatten top deck slightly so coastal grass can crown the arch bridge
			var r_ip: float = rad_in_plane * (0.82 if c_phi > 0.35 else 1.0)
			var n_val: float = _rock_noise.get_noise_3d(
				s_pos * 0.9 + salt_f,
				cy * 0.9,
				s_phi * 24.0 + c_phi * 18.0
			)
			var crag_scale: float = 1.0 + n_val * 0.26

			# Add optional gothic shoulder pinnacles above the haunches (abs_u ~ 0.55)
			var spire_bump: float = 0.0
			if is_gothic and c_phi > 0.45:
				var haunch_mask: float = 1.0 - clampf(absf(abs_u - 0.58) / 0.24, 0.0, 1.0)
				spire_bump = haunch_mask * c_phi * 14.0

			var offset_s: float = nrm_in_plane.x * (c_phi * r_ip * crag_scale)
			var offset_y: float = nrm_in_plane.y * (c_phi * r_ip * crag_scale) + spire_bump
			var offset_w: float = s_phi * rad_depth * crag_scale

			var vx: float = axis_u.x * (s_pos + offset_s) + axis_v.x * offset_w
			var vy: float = cy + offset_y
			var vz: float = axis_u.y * (s_pos + offset_s) + axis_v.y * offset_w

			# Guarantee central fly-through arch window never pinches below clear_h curve
			if abs_u < 0.66 and c_phi < -0.15:
				var min_soffit_y: float = sea + clear_h * (1.0 - pow(abs_u / 0.72, 2.0))
				vy = maxf(vy, min_soffit_y)

			# Anchor end rings solidly below seabed
			if r_idx == 0 or r_idx == ARCH_RINGS - 1:
				vy = minf(vy, base_sink_y)

			vertices.append(Vector3(vx, vy, vz))
			var cavity: float = clampf(0.52 + n_val * 0.38 + (0.12 if c_phi > 0.4 else -0.08), 0.0, 1.0)
			colors.append(Color(0.65, 0.85, cavity, 1.0))

	# Connect adjacent rings with guaranteed outward triangle winding
	for r_idx in range(ARCH_RINGS - 1):
		var base_a: int = r_idx * ARCH_SIDES
		var base_b: int = (r_idx + 1) * ARCH_SIDES
		var seg_mid: Vector3 = (ring_centers[r_idx] + ring_centers[r_idx + 1]) * 0.5
		for side_i in range(ARCH_SIDES):
			var next_i: int = (side_i + 1) % ARCH_SIDES
			var i00: int = base_a + side_i
			var i01: int = base_a + next_i
			var i10: int = base_b + side_i
			var i11: int = base_b + next_i

			var quad_mid: Vector3 = (vertices[i00] + vertices[i01] + vertices[i10] + vertices[i11]) * 0.25
			var outward: Vector3 = quad_mid - seg_mid
			_emit_tri_facing(vertices, indices, i00, i10, i11, outward)
			_emit_tri_facing(vertices, indices, i00, i11, i01, outward)

	# Cap submerged leg bases so manifold is closed
	var bot_start_idx: int = vertices.size()
	vertices.append(ring_centers[0] - Vector3(0.0, 2.0, 0.0))
	colors.append(Color(0.8, 1.0, 0.4, 1.0))
	for side_i in range(ARCH_SIDES):
		var next_i: int = (side_i + 1) % ARCH_SIDES
		_emit_tri_facing(vertices, indices, bot_start_idx, side_i, next_i, Vector3.DOWN)

	var bot_end_idx: int = vertices.size()
	var last_base: int = (ARCH_RINGS - 1) * ARCH_SIDES
	vertices.append(ring_centers[ARCH_RINGS - 1] - Vector3(0.0, 2.0, 0.0))
	colors.append(Color(0.8, 1.0, 0.4, 1.0))
	for side_i in range(ARCH_SIDES):
		var next_i: int = (side_i + 1) % ARCH_SIDES
		_emit_tri_facing(vertices, indices, bot_end_idx, last_base + side_i, last_base + next_i, Vector3.DOWN)

	return _finalize_landmark_mesh(vertices, colors, indices, build_collision)


func _build_sea_cave_geometry(
	feat: Dictionary,
	build_collision: bool,
	sampler: ArchipelagoTopographySampler = null
) -> Dictionary:
	var sea: float = float(feat["sea_level_m"])
	var center_xz: Vector2 = feat["pos_xz"]
	var axis_u: Vector2 = feat["axis_u"]
	var axis_v := Vector2(-axis_u.y, axis_u.x)
	var half_len: float = float(feat["half_len_m"])
	var clear_hw: float = float(feat["clear_half_width_m"])
	var wall_blend: float = float(feat["wall_blend_m"])
	var ceiling_h: float = float(feat["ceiling_height_m"])
	var salt_f: float = float(int(feat["salt"]) % 997)

	var vertices := PackedVector3Array()
	var colors := PackedColorArray()
	var indices := PackedInt32Array()

	var trench_outer_hw: float = clear_hw + wall_blend
	var cap_hw: float = trench_outer_hw + CAVE_CAP_OVERLAP_M
	var inner_hw: float = clear_hw + 3.2
	var base_bury_y: float = sea - 6.5
	var lap_step: float = 11.5

	# 1. Outer Cap extends CAVE_CAP_OVERLAP_M (26m) wider than the 2D trench on both flanks:
	#    - Completely bridges over straddling 2D grid triangles & trench Laplacian stripes (eliminating parallel ditches)
	#    - Gently tucks -3.5m beneath untouched natural mountain ground across the outer 13m overlap wing
	var outer_base: int = 0
	for step_i in range(CAVE_LEN_STEPS):
		var v_frac: float = float(step_i) / float(CAVE_LEN_STEPS - 1)
		var u_along: float = v_frac * 2.0 - 1.0
		var s_pos: float = u_along * half_len
		var portal_flare: float = 1.0 + 0.14 * pow(absf(u_along), 3.0)
		var local_ceil_h: float = ceiling_h * portal_flare

		for col_i in range(CAVE_PROFILE_COLS):
			var lat_u: float = (float(col_i) / float(CAVE_PROFILE_COLS - 1)) * 2.0 - 1.0 # -1 .. +1
			var w_pos: float = lat_u * cap_hw
			var abs_w: float = absf(w_pos)

			var lx: float = axis_u.x * s_pos + axis_v.x * w_pos
			var lz: float = axis_u.y * s_pos + axis_v.y * w_pos
			var wx: float = center_xz.x + lx
			var wz: float = center_xz.y + lz

			var nat_y: float = sea + local_ceil_h + 24.0
			var cavity: float = 0.5
			if sampler != null:
				nat_y = sampler.sample_base_land_elevation_no_features_xz(wx, wz)
				# Match exact natural terrain 4-neighbor Laplacian so shader cavity AO blends invisibly with 2D mesh
				var nh_l: float = sampler.sample_base_land_elevation_no_features_xz(wx - lap_step, wz)
				var nh_r: float = sampler.sample_base_land_elevation_no_features_xz(wx + lap_step, wz)
				var nh_d: float = sampler.sample_base_land_elevation_no_features_xz(wx, wz - lap_step)
				var nh_u: float = sampler.sample_base_land_elevation_no_features_xz(wx, wz + lap_step)
				var laplacian: float = nat_y - 0.25 * (nh_l + nh_r + nh_d + nh_u)
				cavity = clampf(0.5 + laplacian / (lap_step * 0.45), 0.0, 1.0)

			# Ensure >= 6.5m rock arch lintel over inner crown while matching exact nat_y across flanks
			var arch_ratio: float = clampf(abs_w / maxf(inner_hw, 1.0), 0.0, 1.0)
			var under_arch_y: float = sea + local_ceil_h * sqrt(maxf(0.0, 1.0 - arch_ratio * arch_ratio))
			var lintel_mask: float = 1.0 - _smooth_range(inner_hw * 0.68, trench_outer_hw, abs_w)
			var wy: float = maxf(nat_y, lerpf(nat_y, under_arch_y + 6.5, lintel_mask))

			# Slight +0.35m cover across trench + 16m grid-straddle zone, then shallow -3.5m glide under untouched hillside
			var tuck_t: float = _smooth_range(trench_outer_hw + 16.0, cap_hw, abs_w)
			var end_wing_tuck: float = pow(absf(u_along), 4.0) * _smooth_range(trench_outer_hw + 1.0, trench_outer_hw + 14.0, abs_w) * 4.2
			wy += lerpf(0.35, -3.5, tuck_t) - end_wing_tuck

			vertices.append(Vector3(lx, wy, lz))
			colors.append(Color(0.25, 0.0, cavity, 1.0))

	# 2. Inner Cavern Ceiling & Portal Cliff Jambs (15 columns matching outer_base 1-to-1)
	#    Columns 0..1 and 13..14 seal the overlap wings; 2..12 trace the vaulted cavern ceiling arch
	var inner_base: int = vertices.size()
	var arch_first_col: int = 2
	var arch_last_col: int = CAVE_PROFILE_COLS - 3
	var arch_span_cols: int = arch_last_col - arch_first_col
	for step_i in range(CAVE_LEN_STEPS):
		var v_frac: float = float(step_i) / float(CAVE_LEN_STEPS - 1)
		var u_along: float = v_frac * 2.0 - 1.0
		var s_pos: float = u_along * half_len
		var portal_flare: float = 1.0 + 0.14 * pow(absf(u_along), 3.0)
		var local_ceil_h: float = ceiling_h * portal_flare

		for col_i in range(CAVE_PROFILE_COLS):
			var w_pos: float = 0.0
			var wy: float = base_bury_y
			var cavity: float = 0.26

			if col_i < arch_first_col:
				var wing_u: float = float(col_i) / float(arch_first_col) # 0 at -cap_hw, 1 at -trench_outer_hw
				w_pos = lerpf(-cap_hw, -trench_outer_hw, wing_u)
				var lx_w: float = axis_u.x * s_pos + axis_v.x * w_pos
				var lz_w: float = axis_u.y * s_pos + axis_v.y * w_pos
				var nat_w: float = sampler.sample_base_land_elevation_no_features_xz(center_xz.x + lx_w, center_xz.y + lz_w) if sampler != null else 25.0
				wy = lerpf(nat_w - 6.0, base_bury_y, wing_u)
			elif col_i > arch_last_col:
				var wing_u: float = float(CAVE_PROFILE_COLS - 1 - col_i) / float(arch_first_col) # 0 at +cap_hw, 1 at +trench_outer_hw
				w_pos = lerpf(cap_hw, trench_outer_hw, wing_u)
				var lx_w: float = axis_u.x * s_pos + axis_v.x * w_pos
				var lz_w: float = axis_u.y * s_pos + axis_v.y * w_pos
				var nat_w: float = sampler.sample_base_land_elevation_no_features_xz(center_xz.x + lx_w, center_xz.y + lz_w) if sampler != null else 25.0
				wy = lerpf(nat_w - 6.0, base_bury_y, wing_u)
			else:
				var arch_idx: int = col_i - arch_first_col
				var theta: float = PI * float(arch_idx) / float(arch_span_cols)
				var lat_c: float = -cos(theta) # -1 .. +1
				var arch_s: float = sin(theta) # 0 at walls, 1 at crown
				w_pos = lat_c * inner_hw
				var n_val: float = _rock_noise.get_noise_3d(s_pos * 0.85 + salt_f, w_pos * 0.85, -43.0)
				wy = lerpf(base_bury_y, sea + local_ceil_h, pow(arch_s, 0.80)) + n_val * 3.0 * arch_s
				if arch_s > 0.42:
					wy = maxf(wy, sea + ceiling_h * 0.78 * arch_s)
				if arch_idx == 0 or arch_idx == arch_span_cols:
					wy = base_bury_y
				cavity = clampf(0.28 + n_val * 0.24, 0.0, 1.0)

			var lx: float = axis_u.x * s_pos + axis_v.x * w_pos
			var lz: float = axis_u.y * s_pos + axis_v.y * w_pos
			vertices.append(Vector3(lx, wy, lz))
			colors.append(Color(0.85, 0.90, cavity, 1.0))

	# Triangulate Outer Mountain Cap (normals face UP)
	for step_i in range(CAVE_LEN_STEPS - 1):
		var ra: int = outer_base + step_i * CAVE_PROFILE_COLS
		var rb: int = outer_base + (step_i + 1) * CAVE_PROFILE_COLS
		for col_i in range(CAVE_PROFILE_COLS - 1):
			var i00: int = ra + col_i
			var i10: int = i00 + 1
			var i01: int = rb + col_i
			var i11: int = i01 + 1
			_emit_tri_facing(vertices, indices, i00, i10, i11, Vector3.UP)
			_emit_tri_facing(vertices, indices, i00, i11, i01, Vector3.UP)

	# Triangulate Inner Cavern Ceiling Vault (arch columns only; normals face INWARD toward tunnel centerline)
	for step_i in range(CAVE_LEN_STEPS - 1):
		var ra: int = inner_base + step_i * CAVE_PROFILE_COLS
		var rb: int = inner_base + (step_i + 1) * CAVE_PROFILE_COLS
		var s_mid: float = (((float(step_i) + 0.5) / float(CAVE_LEN_STEPS - 1)) * 2.0 - 1.0) * half_len
		var tunnel_axis_pt := Vector3(axis_u.x * s_mid, sea + 8.0, axis_u.y * s_mid)
		for col_i in range(arch_first_col, arch_last_col):
			var i00: int = ra + col_i
			var i10: int = i00 + 1
			var i01: int = rb + col_i
			var i11: int = i01 + 1
			var quad_mid: Vector3 = (vertices[i00] + vertices[i10] + vertices[i01] + vertices[i11]) * 0.25
			var inward_to_air: Vector3 = tunnel_axis_pt - quad_mid
			_emit_tri_facing(vertices, indices, i00, i10, i11, inward_to_air)
			_emit_tri_facing(vertices, indices, i00, i11, i01, inward_to_air)

	# Stitch Flush Cliff Portal Faces across the carved cove width (columns 1 .. CAVE_PROFILE_COLS - 2)
	var neg_portal_dir := Vector3(-axis_u.x, 0.12, -axis_u.y)
	for col_i in range(1, CAVE_PROFILE_COLS - 2):
		var o0: int = outer_base + col_i
		var o1: int = o0 + 1
		var n0: int = inner_base + col_i
		var n1: int = n0 + 1
		_emit_tri_facing(vertices, indices, o0, o1, n1, neg_portal_dir)
		_emit_tri_facing(vertices, indices, o0, n1, n0, neg_portal_dir)

	var pos_portal_dir := Vector3(axis_u.x, 0.12, axis_u.y)
	var last_o: int = outer_base + (CAVE_LEN_STEPS - 1) * CAVE_PROFILE_COLS
	var last_n: int = inner_base + (CAVE_LEN_STEPS - 1) * CAVE_PROFILE_COLS
	for col_i in range(1, CAVE_PROFILE_COLS - 2):
		var o0: int = last_o + col_i
		var o1: int = o0 + 1
		var n0: int = last_n + col_i
		var n1: int = n0 + 1
		_emit_tri_facing(vertices, indices, o0, o1, n1, pos_portal_dir)
		_emit_tri_facing(vertices, indices, o0, n1, n0, pos_portal_dir)

	return _finalize_landmark_mesh(vertices, colors, indices, build_collision)


func _finalize_landmark_mesh(
	vertices: PackedVector3Array,
	colors: PackedColorArray,
	indices: PackedInt32Array,
	build_collision: bool
) -> Dictionary:
	var normals := PackedVector3Array()
	normals.resize(vertices.size())
	for vi in range(vertices.size()):
		normals[vi] = Vector3.ZERO

	var tri_count: int = indices.size() / 3
	for ti in range(tri_count):
		var ia: int = indices[ti * 3]
		var ib: int = indices[ti * 3 + 1]
		var ic: int = indices[ti * 3 + 2]
		# Godot front-facing normal convention: (vc - va) x (vb - va)
		var fn: Vector3 = (vertices[ic] - vertices[ia]).cross(vertices[ib] - vertices[ia])
		normals[ia] += fn
		normals[ib] += fn
		normals[ic] += fn

	for vi in range(normals.size()):
		var nl: float = normals[vi].length()
		normals[vi] = (normals[vi] / nl) if nl > 1e-6 else Vector3.UP

	var arrays := []
	arrays.resize(Mesh.ARRAY_MAX)
	arrays[Mesh.ARRAY_VERTEX] = vertices
	arrays[Mesh.ARRAY_NORMAL] = normals
	arrays[Mesh.ARRAY_COLOR] = colors
	arrays[Mesh.ARRAY_INDEX] = indices

	var out: Dictionary = {"arrays": arrays}
	if build_collision:
		var faces := PackedVector3Array()
		faces.resize(indices.size())
		for ii in range(indices.size()):
			faces[ii] = vertices[indices[ii]]
		out["collision_faces"] = faces
	return out


func _emit_tri_facing(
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


func _hash_cell(cx: int, cz: int, salt: int) -> float:
	var n: int = (cx * 374761393) ^ (cz * 668265263) ^ ((_seed + salt) * 1442695041)
	n = (n ^ (n >> 13)) * 1274126177
	n = n ^ (n >> 16)
	return float(n & 0x7FFFFF) / float(0x7FFFFF)


func _smooth_range(edge0: float, edge1: float, x: float) -> float:
	var t: float = clampf((x - edge0) / maxf(edge1 - edge0, 0.0001), 0.0, 1.0)
	return t * t * (3.0 - 2.0 * t)
