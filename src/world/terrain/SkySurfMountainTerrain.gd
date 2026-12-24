class_name SkySurfMountainTerrain
extends ITerrainProvider
## Full-scale Alpine SkySurf Mountain, Hanging Alp Meadow & Glacial Fjord terrain provider:
## - Idea A: Freestanding 360° convex pyramid summit with 3 radiating razor arête spines & open snow bowls
## - Idea B: Wide, rolling Hanging Alp Meadow plateau (~525m) terminating at a sheer ~380m Lauterbrunnen cliff brink
## - Idea C: Dogleg valley offset around a towering central-offset Granite Buttress Horn ("The Eiger Nose") + back-side gorge
## - Idea D: Summit rock gendarmes, clustered spruce groves, Swiss timber alp chalets, meadow creek -> 3D waterfall -> delta

const SHADER_PATH: String = "res://assets/shaders/alpine_surface.gdshader"
const NORMAL_SAMPLE_EPSILON_M: float = 2.0
const LAUNCH_PITCH_DEG: float = -6.0
const SCENERY_EDGE_MARGIN_M: float = 22.0
const SCENERY_SINK_DEPTH_M: float = 5.0
const MIN_SCENERY_SEP_M: float = 18.0


class SceneryChunk extends RefCounted:
	var assigned_cz: int = -999999
	var z_min: float = 0.0
	var z_max: float = 0.0
	var root: Node3D
	var scenery_root: Node3D
	var scenery_body: StaticBody3D
	var scenery_meta: Array[Dictionary] = []


var config: SkySurfConfig = SkySurfConfig.new()

var _active_seed: int = 1
var _chirality: float = 1.0 # +1.0 = Meadow East / Buttress West; -1.0 = Meadow West / Buttress East
var _summit_alt_m: float = 1420.0
var _meadow_alt_m: float = 525.0
var _lake_level_m: float = 120.0
var _descent_len_m: float = 3450.0
var _lake_len_m: float = 2650.0
var _lake_hw_m: float = 780.0
var _flank_relief_m: float = 1220.0
var _snowline_m: float = 840.0
var _treeline_m: float = 640.0
var _stream_phase: float = 0.0
var _arete_angles_rad: PackedFloat32Array = PackedFloat32Array([-0.64, 0.04, 0.66])

var _meadow_center: Vector2 = Vector2(480.0, -2250.0)
var _buttress_center: Vector2 = Vector2(-360.0, -2380.0)
var _waterfall_brink_xz: Vector2 = Vector2(360.0, -3120.0)

var _spine_noise: FastNoiseLite
var _couloir_noise: FastNoiseLite
var _massif_noise: FastNoiseLite
var _grove_noise: FastNoiseLite
var _detail_noise: FastNoiseLite

var _terrain_root: Node3D
var _terrain_mesh_instance: MeshInstance3D
var _terrain_body: StaticBody3D
var _terrain_col_shape: CollisionShape3D
var _waterfall_root: Node3D

var _chunks: Array[SceneryChunk] = []
var _chunk_length_m: float = 500.0
var _chunks_behind: int = 1
var _chunks_ahead: int = 4
var _current_viewer_cz: int = 0
var _recycled_chunk_count: int = 0
var _runtime_difficulty_scale: float = 1.0
var _is_loaded: bool = false

var _surface_shader_mat: ShaderMaterial
var _granite_material: StandardMaterial3D
var _trunk_material: StandardMaterial3D
var _foliage_material: StandardMaterial3D
var _chalet_wood_material: StandardMaterial3D
var _chalet_roof_material: StandardMaterial3D
var _waterfall_mist_material: StandardMaterial3D


func get_provider_id() -> StringName:
	return &"skysurf_alpine_massif"


func get_active_seed() -> int:
	return _active_seed


func get_lake_level_m() -> float:
	return _lake_level_m


func get_lake_center_z() -> float:
	return -(_descent_len_m + _lake_len_m * 0.48)


func get_meadow_center_xz() -> Vector2:
	return _meadow_center


func get_buttress_center_xz() -> Vector2:
	return _buttress_center


func get_summit_altitude_m() -> float:
	return _summit_alt_m


func get_static_body() -> StaticBody3D:
	return _terrain_body


func get_recycled_chunk_count() -> int:
	return _recycled_chunk_count


func get_active_scenery_count() -> int:
	var total: int = 0
	for chunk in _chunks:
		total += chunk.scenery_meta.size()
	return total


func set_difficulty_scale(scale: float) -> void:
	_runtime_difficulty_scale = clampf(scale, 0.25, 3.0)


func get_spawn_transform(_fallback: Transform3D) -> Transform3D:
	var ground_y: float = sample_height(Vector3.ZERO)
	var launch_pos := Vector3(0.0, ground_y + config.launch_agl_m, 0.0)
	var launch_basis := Basis(Vector3.RIGHT, deg_to_rad(LAUNCH_PITCH_DEG))
	return Transform3D(launch_basis, launch_pos)


func get_spawn_velocity(_fallback: Vector3) -> Vector3:
	var launch_basis := Basis(Vector3.RIGHT, deg_to_rad(LAUNCH_PITCH_DEG))
	return (-launch_basis.z).normalized() * config.launch_airspeed_mps


func load_world(world_config: Resource) -> void:
	unload_world()
	if world_config is SkySurfConfig:
		config = world_config as SkySurfConfig
	elif config == null:
		config = SkySurfConfig.new()

	if config.randomize_seed_on_load or config.world_seed == 0:
		var rng := RandomNumberGenerator.new()
		rng.randomize()
		_active_seed = int(rng.randi() & 0x7fffffff)
		if _active_seed == 0:
			_active_seed = 1
	else:
		_active_seed = abs(config.world_seed)

	_configure_generative_massif(_active_seed)
	_init_materials()

	# 1. Build single watertight graded-density manifold terrain + Jolt trimesh
	_build_watertight_manifold()

	# 2. Build 3D cascading waterfall plume & mist curtain at the Meadow -> Lake cliff brink
	_build_waterfall_landmark()

	# 3. Build streaming 3D scenery chunks (ridge gendarmes, clustered pine groves, & Swiss alp chalets)
	var chunk_count: int = maxi(config.active_chunk_count, 3)
	_chunk_length_m = maxf(config.inner_corridor_size_m.y / float(chunk_count), 80.0)
	_chunks_behind = 1
	_chunks_ahead = chunk_count - 1 - _chunks_behind
	_current_viewer_cz = 0
	_recycled_chunk_count = 0

	for slot_idx in range(chunk_count):
		var chunk := _create_scenery_chunk_slot(slot_idx)
		_chunks.append(chunk)
		var initial_cz: int = -_chunks_behind + slot_idx
		_build_scenery_chunk_at_index(chunk, initial_cz)

	_is_loaded = true

	var summit_ground_y: float = sample_height(Vector3.ZERO)
	var meadow_y: float = sample_height(Vector3(_meadow_center.x, 0.0, _meadow_center.y))
	print("Generated SkySurf Massif [seed=%d | summit=%.0fm -> meadow=%.0fm -> lake=%.0fm | dogleg=%s]" % [
		_active_seed,
		summit_ground_y,
		meadow_y,
		_lake_level_m,
		"East-Alp / West-Horn" if _chirality > 0.0 else "West-Alp / East-Horn"
	])


func unload_world() -> void:
	for chunk in _chunks:
		_clear_chunk_scenery(chunk)
		if chunk.root != null and is_instance_valid(chunk.root):
			if chunk.root.get_parent() == self:
				remove_child(chunk.root)
			chunk.root.free()
	_chunks.clear()

	if _waterfall_root != null and is_instance_valid(_waterfall_root):
		if _waterfall_root.get_parent() == self:
			remove_child(_waterfall_root)
		_waterfall_root.free()
	_waterfall_root = null

	if _terrain_col_shape != null and is_instance_valid(_terrain_col_shape):
		_terrain_col_shape.shape = null
	if _terrain_mesh_instance != null and is_instance_valid(_terrain_mesh_instance):
		_terrain_mesh_instance.mesh = null
		_terrain_mesh_instance.material_override = null
	if _terrain_root != null and is_instance_valid(_terrain_root):
		if _terrain_root.get_parent() == self:
			remove_child(_terrain_root)
		_terrain_root.free()
	_terrain_root = null
	_terrain_mesh_instance = null
	_terrain_body = null
	_terrain_col_shape = null

	_spine_noise = null
	_couloir_noise = null
	_massif_noise = null
	_grove_noise = null
	_detail_noise = null
	_surface_shader_mat = null
	_granite_material = null
	_trunk_material = null
	_foliage_material = null
	_chalet_wood_material = null
	_chalet_roof_material = null
	_waterfall_mist_material = null
	_is_loaded = false


func update_streaming(viewer_pos: Vector3) -> void:
	if not _is_loaded or _chunks.is_empty():
		return

	var target_cz: int = int(roundf(-viewer_pos.z / _chunk_length_m))
	if target_cz == _current_viewer_cz:
		return

	_current_viewer_cz = target_cz
	var desired_cz_list: Array[int] = []
	for offset in range(-_chunks_behind, _chunks_ahead + 1):
		desired_cz_list.append(target_cz + offset)

	var occupied: Dictionary = {}
	var free_chunks: Array[SceneryChunk] = []
	for chunk in _chunks:
		if desired_cz_list.has(chunk.assigned_cz):
			occupied[chunk.assigned_cz] = true
		else:
			free_chunks.append(chunk)

	var free_idx: int = 0
	for needed_cz in desired_cz_list:
		if not occupied.has(needed_cz) and free_idx < free_chunks.size():
			var recycled_chunk: SceneryChunk = free_chunks[free_idx]
			free_idx += 1
			_build_scenery_chunk_at_index(recycled_chunk, needed_cz)
			_recycled_chunk_count += 1


## Follows the primary scenic dogleg: Summit (0) -> Hanging Alp Meadow (+chirality) -> Fjord Lake (-chirality*0.2).
func sample_corridor_center_x(world_z: float) -> float:
	if world_z >= 0.0:
		return 0.0
	var meadow_z: float = _meadow_center.y
	var lake_z: float = get_lake_center_z()
	if world_z >= meadow_z:
		var t1: float = smoothstep(0.0, meadow_z, world_z)
		return lerpf(0.0, _meadow_center.x, t1)
	var t2: float = smoothstep(meadow_z, lake_z, world_z)
	return lerpf(_meadow_center.x, _sample_fjord_center_x(world_z), t2)


func _sample_fjord_center_x(world_z: float) -> float:
	var lake_start_z: float = -_descent_len_m
	var lake_end_z: float = -(_descent_len_m + _lake_len_m)
	var t: float = clampf((world_z - lake_start_z) / minf(lake_end_z - lake_start_z, -200.0), 0.0, 1.0)
	# Fjord swings from behind the Buttress Horn (-chirality) across toward +chirality
	var base_curve: float = lerpf(-_chirality * 180.0, _chirality * 210.0, t)
	var meander: float = _spine_noise.get_noise_1d(world_z) * 140.0 if _spine_noise != null else 0.0
	return base_curve + meander


func _sample_meadow_stream_x(world_z: float) -> float:
	var meander: float = sin(world_z * 0.0042 + _stream_phase) * 125.0
	if _detail_noise != null:
		meander += _detail_noise.get_noise_1d(world_z * 0.55) * 38.0
	return _meadow_center.x - _chirality * 75.0 + meander


func sample_height(world_pos: Vector3) -> float:
	if _massif_noise == null:
		return 0.0
	var surf: Vector4 = _sample_surface_point(world_pos.x, world_pos.z)
	return surf.x


func sample_normal(world_pos: Vector3) -> Vector3:
	var eps: float = NORMAL_SAMPLE_EPSILON_M
	var hx_pos: float = sample_height(Vector3(world_pos.x + eps, 0.0, world_pos.z))
	var hx_neg: float = sample_height(Vector3(world_pos.x - eps, 0.0, world_pos.z))
	var hz_pos: float = sample_height(Vector3(world_pos.x, 0.0, world_pos.z + eps))
	var hz_neg: float = sample_height(Vector3(world_pos.x, 0.0, world_pos.z - eps))

	var dh_dx: float = (hx_pos - hx_neg) / (2.0 * eps)
	var dh_dz: float = (hz_pos - hz_neg) / (2.0 * eps)
	return Vector3(-dh_dx, 1.0, -dh_dz).normalized()


## Returns Vector4(surface_height_m, couloir_snow_bias_01, stream_foam_01, lake_depth_01).
func _sample_surface_point(wx: float, wz: float) -> Vector4:
	# -------------------------------------------------------------------------
	# 1. IDEA A: Freestanding Convex Summit Pyramid + 3 Radiating Arête Spines
	# -------------------------------------------------------------------------
	var apex_z: float = 55.0
	var rel_summit := Vector2(wx, wz - apex_z)
	var r_summit: float = rel_summit.length()
	var azimuth: float = atan2(wx, -(wz - apex_z)) # 0 = -Z forward, + = +X, - = -X

	# Broad 360° convex mountain cone dropping away in all directions (no chute walls at z=0!)
	var cone_decay: float = exp(-pow(r_summit / 1920.0, 1.42))
	var summit_h: float = _lake_level_m + (_summit_alt_m - _lake_level_m) * cone_decay

	# 3 radiating knife-edge arête ridges fanning out from the summit with open bowls between them
	var best_arete: float = 0.0
	var az_warp: float = _spine_noise.get_noise_2d(wx * 0.6, wz * 0.6) * 0.16
	for k in range(_arete_angles_rad.size()):
		var target_az: float = _arete_angles_rad[k] + az_warp * smoothstep(120.0, 900.0, r_summit)
		var d_az: float = absf(wrapf(azimuth - target_az, -PI, PI))
		var spine_bell: float = exp(-pow(d_az / 0.19, 2.0))
		var knife_crest: float = maxf(0.0, 1.0 - d_az / 0.16)
		best_arete = maxf(best_arete, spine_bell * 0.65 + knife_crest * 0.55)

	var arete_radial_env: float = smoothstep(55.0, 260.0, r_summit) * (1.0 - smoothstep(1250.0, 2350.0, r_summit))
	var rock_rib_detail: float = (_couloir_noise.get_noise_2d(wx * 0.75, wz * 0.35) + 0.35) * 34.0
	var bowl_carve: float = -48.0 * (1.0 - best_arete) * arete_radial_env
	var arete_lift: float = best_arete * (135.0 + maxf(0.0, rock_rib_detail)) * arete_radial_env

	var spawn_guard: float = smoothstep(25.0, 115.0, Vector2(wx, wz).length())
	var bedrock_h: float = summit_h + (arete_lift + bowl_carve) * spawn_guard
	var couloir_snow_bias: float = clampf(0.5 + (0.45 - best_arete * 0.65) * arete_radial_env, 0.0, 1.0)
	var stream_foam_01: float = 0.0

	# -------------------------------------------------------------------------
	# 2. IDEA B: Wide, Rolling Hanging Alp Meadow Bench (Lauterbrunnen Shelf)
	# -------------------------------------------------------------------------
	var m_warp_x: float = _detail_noise.get_noise_2d(wx * 0.16, wz * 0.16) * 115.0
	var m_warp_z: float = _detail_noise.get_noise_2d(wx * 0.16 + 43.0, wz * 0.16 - 29.0) * 115.0
	var m_nx: float = (wx - _meadow_center.x + m_warp_x) / 790.0
	var m_nz: float = (wz - _meadow_center.y + m_warp_z) / 860.0
	var meadow_r: float = sqrt(m_nx * m_nx + m_nz * m_nz)

	if meadow_r < 1.25:
		var bench_mask: float = 1.0 - smoothstep(0.58, 1.15, meadow_r)
		# Gentle 3-degree tilt toward the cliff brink + soft rolling glacial drumlin hills
		var gentle_tilt: float = (wz - _meadow_center.y) * 0.052
		var drumlins: float = _spine_noise.get_noise_2d(wx * 2.8, wz * 2.8) * 20.0 + _detail_noise.get_noise_2d(wx * 0.7, wz * 0.7) * 5.5
		var stream_x: float = _sample_meadow_stream_x(wz)
		var stream_dist: float = absf(wx - stream_x)
		var stream_cut: float = (1.0 - smoothstep(4.0, 19.0, stream_dist)) * 6.8
		var meadow_surf: float = _meadow_alt_m + gentle_tilt + drumlins * (1.0 - smoothstep(22.0, 5.0, stream_dist) * 0.7) - stream_cut

		bedrock_h = lerpf(bedrock_h, meadow_surf, bench_mask * 0.94)
		if stream_dist < 11.0 and bench_mask > 0.35:
			stream_foam_01 = maxf(stream_foam_01, (1.0 - smoothstep(3.5, 10.5, stream_dist)) * bench_mask)

	# -------------------------------------------------------------------------
	# 3. IDEA C: Central-Offset Granite Buttress Horn ("The Eiger Nose") & Gorge
	# -------------------------------------------------------------------------
	var b_dx: float = wx - _buttress_center.x
	var b_dz: float = wz - _buttress_center.y
	var b_rx: float = (b_dx + _detail_noise.get_noise_2d(wx * 0.22, wz * 0.22) * 85.0) / 560.0
	var b_rz: float = (b_dz + _detail_noise.get_noise_2d(wx * 0.22 - 19.0, wz * 0.22 + 51.0) * 95.0) / 640.0
	var buttress_r: float = sqrt(b_rx * b_rx + b_rz * b_rz)

	if buttress_r < 1.35:
		var horn_core: float = pow(maxf(0.0, 1.0 - buttress_r / 1.28), 1.38)
		var horn_ridged: float = clampf((_massif_noise.get_noise_2d(wx * 1.45, wz * 1.45) + 1.0) * 0.5, 0.0, 1.0)
		var buttress_peak_h: float = _meadow_alt_m + horn_core * (840.0 + horn_ridged * 340.0)
		bedrock_h = maxf(bedrock_h, lerpf(bedrock_h, buttress_peak_h, smoothstep(1.28, 0.42, buttress_r)))

	# Deep Hanging Gorge Slot carved on the outer flank of the Buttress Horn
	var gorge_axis_x: float = _buttress_center.x - _chirality * 520.0 + sin(wz * 0.0022) * 110.0
	var gorge_dist_x: float = absf(wx - gorge_axis_x)
	var gorge_z_mask: float = smoothstep(-900.0, -1650.0, wz) * (1.0 - smoothstep(-3200.0, -3700.0, wz))
	if gorge_dist_x < 280.0 and gorge_z_mask > 0.01:
		var slot_profile: float = 1.0 - smoothstep(38.0, 240.0, gorge_dist_x)
		var gorge_floor_target: float = lerpf(740.0, _lake_level_m + 35.0, smoothstep(-1100.0, -3450.0, wz))
		bedrock_h = lerpf(bedrock_h, minf(bedrock_h, gorge_floor_target), slot_profile * gorge_z_mask * 0.88)

	# -------------------------------------------------------------------------
	# 4. Outer Panoramic Mountain Ring & Far-Shore Swiss Horns (15km Vista)
	# -------------------------------------------------------------------------
	var basin_ref_x: float = sample_corridor_center_x(wz)
	var outer_dx: float = absf(wx - basin_ref_x)
	# Near summit (z >= -400), push outer walls far back (> 1500m) so summit stays 360° open!
	var open_summit_pad: float = (1.0 - smoothstep(-200.0, -1400.0, wz)) * 950.0
	var outer_wall_start: float = 820.0 + open_summit_pad
	var outer_u: float = maxf(0.0, outer_dx - outer_wall_start) / 1150.0
	var outer_trough: float = pow(smoothstep(0.0, 1.35, outer_u), 1.45) * _flank_relief_m

	var lake_end_z: float = -(_descent_len_m + _lake_len_m)
	var far_wall_t: float = smoothstep(lake_end_z + 180.0, lake_end_z - 2800.0, wz)
	var rear_wall_t: float = smoothstep(650.0, 3100.0, wz)
	var ring_mask: float = clampf(smoothstep(0.05, 1.15, outer_u) + far_wall_t + rear_wall_t * 0.75, 0.0, 1.0)

	var massif_r01: float = clampf((_massif_noise.get_noise_2d(wx, wz) + 1.0) * 0.5, 0.0, 1.0)
	var ring_peaks_h: float = outer_trough + pow(massif_r01, 1.50) * (_flank_relief_m * 1.08) * ring_mask
	bedrock_h += ring_peaks_h

	# Fine crags outside gentle meadow floor
	var meadow_calm: float = 1.0 - smoothstep(0.95, 0.45, meadow_r)
	bedrock_h += _detail_noise.get_noise_2d(wx * 0.55, wz * 0.55) * 15.0 * spawn_guard * meadow_calm

	# -------------------------------------------------------------------------
	# 5. Sheer Lauterbrunnen Cliff Brink -> Curved Glacial Fjord Lake + Delta
	# -------------------------------------------------------------------------
	var lake_center_z: float = get_lake_center_z()
	var lake_half_z: float = _lake_len_m * 0.52
	var fjord_cx: float = _sample_fjord_center_x(wz)
	var s_warp_x: float = _detail_noise.get_noise_2d(wx * 0.24, wz * 0.24) * 135.0
	var s_warp_z: float = _detail_noise.get_noise_2d(wx * 0.24 + 71.3, wz * 0.24 - 39.1) * 125.0

	var norm_lx: float = (wx - fjord_cx + s_warp_x) / maxf(_lake_hw_m, 150.0)
	var norm_lz: float = (wz - lake_center_z + s_warp_z) / maxf(lake_half_z, 150.0)
	var lake_r: float = sqrt(norm_lx * norm_lx + norm_lz * norm_lz)

	if lake_r < 1.18:
		# Tight smoothstep (0.82 -> 1.06) creates a dramatic sheer 380m cliff wall off the Meadow Brink!
		var cliff_drop_t: float = 1.0 - smoothstep(0.80, 1.06, lake_r)
		var lake_bed: float = _lake_level_m - 36.0 * (1.0 - lake_r * 0.55)
		bedrock_h = lerpf(bedrock_h, lake_bed, cliff_drop_t)

	# Carve V-notch waterfall chute at the brink & build rocky alluvial delta fan at its base!
	var wf_dist_x: float = absf(wx - _waterfall_brink_xz.x)
	var wf_dz: float = wz - _waterfall_brink_xz.y
	if wf_dist_x < 55.0 and absf(wf_dz) < 260.0:
		var notch_w: float = 1.0 - smoothstep(10.0, 46.0, wf_dist_x)
		var notch_z: float = 1.0 - smoothstep(40.0, 240.0, absf(wf_dz))
		bedrock_h -= notch_w * notch_z * 28.0
		if wf_dist_x < 22.0 and wf_dz < 40.0 and wf_dz > -220.0:
			stream_foam_01 = maxf(stream_foam_01, (1.0 - smoothstep(6.0, 20.0, wf_dist_x)))

	# Alluvial delta peninsula jutting into the lake below the waterfall
	var delta_center := Vector2(_waterfall_brink_xz.x - _chirality * 35.0, _waterfall_brink_xz.y - 230.0)
	var delta_r: float = Vector2((wx - delta_center.x) / 145.0, (wz - delta_center.y) / 125.0).length()
	if delta_r < 1.0:
		var delta_mound: float = _lake_level_m + 9.5 * pow(1.0 - delta_r, 1.4)
		bedrock_h = maxf(bedrock_h, delta_mound)

	var lake_depth_01: float = 0.0
	var final_h: float = bedrock_h
	if bedrock_h < _lake_level_m:
		lake_depth_01 = clampf((_lake_level_m - bedrock_h) / 26.0, 0.06, 1.0)
		final_h = _lake_level_m
		stream_foam_01 = 0.0

	return Vector4(final_h, couloir_snow_bias, stream_foam_01, lake_depth_01)


func _configure_generative_massif(seed_val: int) -> void:
	var rng := RandomNumberGenerator.new()
	rng.seed = seed_val

	_chirality = 1.0 if rng.randf() >= 0.5 else -1.0
	_summit_alt_m = config.summit_altitude_m * rng.randf_range(0.92, 1.15)
	_meadow_alt_m = config.meadow_altitude_m * rng.randf_range(0.90, 1.12)
	_lake_level_m = config.lake_level_m
	_descent_len_m = config.descent_run_length_m * rng.randf_range(0.90, 1.12)
	_lake_len_m = config.lake_length_m * rng.randf_range(0.90, 1.18)
	_lake_hw_m = config.lake_half_width_m * rng.randf_range(0.88, 1.18)
	_flank_relief_m = config.flanking_peak_relief_m * rng.randf_range(0.90, 1.18)
	_snowline_m = config.snowline_altitude_m * rng.randf_range(0.92, 1.10)
	_treeline_m = minf(config.treeline_altitude_m * rng.randf_range(0.92, 1.10), _snowline_m - 120.0)
	_stream_phase = rng.randf_range(0.0, TAU)

	_arete_angles_rad = PackedFloat32Array([
		deg_to_rad(rng.randf_range(-44.0, -30.0)),
		deg_to_rad(rng.randf_range(-7.0, 7.0) + _chirality * 4.0),
		deg_to_rad(rng.randf_range(30.0, 44.0)),
	])

	var meadow_z: float = -_descent_len_m * 0.64
	_meadow_center = Vector2(_chirality * rng.randf_range(430.0, 560.0), meadow_z)
	_buttress_center = Vector2(-_chirality * rng.randf_range(310.0, 430.0), -_descent_len_m * 0.69)

	var brink_z: float = -_descent_len_m * 0.91
	_waterfall_brink_xz = Vector2(0.0, brink_z)

	_spine_noise = FastNoiseLite.new()
	_spine_noise.seed = seed_val
	_spine_noise.noise_type = FastNoiseLite.TYPE_SIMPLEX_SMOOTH
	_spine_noise.frequency = rng.randf_range(0.00024, 0.00040)
	_spine_noise.fractal_octaves = 2

	_couloir_noise = FastNoiseLite.new()
	_couloir_noise.seed = seed_val ^ 0x1b37c9d5
	_couloir_noise.noise_type = FastNoiseLite.TYPE_SIMPLEX_SMOOTH
	_couloir_noise.fractal_type = FastNoiseLite.FRACTAL_RIDGED
	_couloir_noise.fractal_octaves = 3
	_couloir_noise.fractal_lacunarity = 2.10
	_couloir_noise.fractal_gain = 0.50
	_couloir_noise.frequency = rng.randf_range(0.0032, 0.0046)

	_massif_noise = FastNoiseLite.new()
	_massif_noise.seed = seed_val ^ 0x6a09e667
	_massif_noise.noise_type = FastNoiseLite.TYPE_SIMPLEX_SMOOTH
	_massif_noise.fractal_type = FastNoiseLite.FRACTAL_RIDGED
	_massif_noise.fractal_octaves = 5
	_massif_noise.fractal_lacunarity = 2.12
	_massif_noise.fractal_gain = 0.52
	_massif_noise.frequency = rng.randf_range(0.00042, 0.00062)
	_massif_noise.domain_warp_enabled = true
	_massif_noise.domain_warp_type = FastNoiseLite.DOMAIN_WARP_SIMPLEX_REDUCED
	_massif_noise.domain_warp_amplitude = 210.0
	_massif_noise.domain_warp_frequency = 0.00055

	_grove_noise = FastNoiseLite.new()
	_grove_noise.seed = seed_val ^ 0x3c6ef372
	_grove_noise.noise_type = FastNoiseLite.TYPE_SIMPLEX_SMOOTH
	_grove_noise.fractal_octaves = 2
	_grove_noise.frequency = 0.0032

	_detail_noise = FastNoiseLite.new()
	_detail_noise.seed = seed_val ^ 0xa54ff53a
	_detail_noise.noise_type = FastNoiseLite.TYPE_SIMPLEX_SMOOTH
	_detail_noise.fractal_type = FastNoiseLite.FRACTAL_FBM
	_detail_noise.fractal_octaves = 3
	_detail_noise.frequency = 0.0065

	# Lock waterfall brink X onto the exact meadow stream channel at brink_z
	_waterfall_brink_xz.x = _sample_meadow_stream_x(brink_z)


func _init_materials() -> void:
	var shader: Shader = load(SHADER_PATH) as Shader

	_surface_shader_mat = ShaderMaterial.new()
	_surface_shader_mat.shader = shader
	_surface_shader_mat.set_shader_parameter("lake_level_m", _lake_level_m)
	_surface_shader_mat.set_shader_parameter("snowline_m", _snowline_m)
	_surface_shader_mat.set_shader_parameter("treeline_m", _treeline_m)

	_granite_material = StandardMaterial3D.new()
	_granite_material.albedo_color = Color(0.26, 0.27, 0.30)
	_granite_material.roughness = 0.92

	_trunk_material = StandardMaterial3D.new()
	_trunk_material.albedo_color = Color(0.23, 0.15, 0.09)
	_trunk_material.roughness = 0.95

	_foliage_material = StandardMaterial3D.new()
	_foliage_material.albedo_color = Color(0.09, 0.22, 0.10)
	_foliage_material.roughness = 0.88

	_chalet_wood_material = StandardMaterial3D.new()
	_chalet_wood_material.albedo_color = Color(0.38, 0.24, 0.13)
	_chalet_wood_material.roughness = 0.85

	_chalet_roof_material = StandardMaterial3D.new()
	_chalet_roof_material.albedo_color = Color(0.22, 0.21, 0.20)
	_chalet_roof_material.roughness = 0.90

	_waterfall_mist_material = StandardMaterial3D.new()
	_waterfall_mist_material.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	_waterfall_mist_material.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	_waterfall_mist_material.albedo_color = Color(0.88, 0.95, 1.0, 0.42)
	_waterfall_mist_material.cull_mode = BaseMaterial3D.CULL_DISABLED


## Smooth C1 graded X coordinate: ~11m-14m spacing across wide 2.4km dogleg basin, stretching to ±vista_size_m.x/2.
func _map_graded_x(u_norm_01: float, half_vista_x: float) -> float:
	var s: float = u_norm_01 * 2.0 - 1.0
	var abs_s: float = absf(s)
	return half_vista_x * (0.21 * s + 0.79 * signf(s) * pow(abs_s, 5.0))


## Smooth C1 graded Z coordinate: dense ~16m-20m spacing across Summit -> Meadow -> Cliff Brink -> Fjord Lake.
func _map_graded_z(v_norm_01: float, vista_span_z: float) -> float:
	var z_focus: float = -(_descent_len_m * 0.78)
	var z_max: float = 3500.0
	var z_min: float = z_max - maxf(vista_span_z, 8000.0)
	var pos_span: float = z_max - z_focus
	var neg_span: float = z_focus - z_min

	var s: float = v_norm_01 * 2.0 - 1.0
	if s >= 0.0:
		return z_focus + pos_span * (0.48 * s + 0.52 * pow(s, 4.0))
	var a: float = -s
	return z_focus - neg_span * (0.35 * a + 0.65 * pow(a, 4.5))


func _build_watertight_manifold() -> void:
	_terrain_root = Node3D.new()
	_terrain_root.name = "WatertightMountainManifold"
	add_child(_terrain_root)

	var subdiv_x: int = maxi(config.manifold_subdivisions_x, 48)
	var subdiv_z: int = maxi(config.manifold_subdivisions_z, 64)
	var verts_x: int = subdiv_x + 1
	var verts_z: int = subdiv_z + 1
	var half_vx: float = config.vista_size_m.x * 0.5
	var span_vz: float = config.vista_size_m.y

	var ext_x: int = verts_x + 2
	var ext_z: int = verts_z + 2
	var wx_ext := PackedFloat32Array()
	var wz_ext := PackedFloat32Array()
	wx_ext.resize(ext_x)
	wz_ext.resize(ext_z)

	for ex in range(ext_x):
		var u: float = float(ex - 1) / float(subdiv_x)
		wx_ext[ex] = _map_graded_x(u, half_vx)
	for ez in range(ext_z):
		var v: float = float(ez - 1) / float(subdiv_z)
		wz_ext[ez] = _map_graded_z(v, span_vz)

	var h_grid := PackedFloat32Array()
	h_grid.resize(ext_x * ext_z)

	var total_verts: int = verts_x * verts_z
	var snow_bias_grid := PackedFloat32Array()
	var stream_foam_grid := PackedFloat32Array()
	var lake_depth_grid := PackedFloat32Array()
	snow_bias_grid.resize(total_verts)
	stream_foam_grid.resize(total_verts)
	lake_depth_grid.resize(total_verts)

	for ez in range(ext_z):
		var wz: float = wz_ext[ez]
		var gz: int = ez - 1
		var is_inner_z: bool = gz >= 0 and gz < verts_z
		var row_offset: int = ez * ext_x
		for ex in range(ext_x):
			var wx: float = wx_ext[ex]
			var gx: int = ex - 1
			var sample: Vector4 = _sample_surface_point(wx, wz)
			h_grid[row_offset + ex] = sample.x
			if is_inner_z and gx >= 0 and gx < verts_x:
				var v_idx: int = gz * verts_x + gx
				snow_bias_grid[v_idx] = sample.y
				stream_foam_grid[v_idx] = sample.z
				lake_depth_grid[v_idx] = sample.w

	var vertices := PackedVector3Array()
	var normals := PackedVector3Array()
	var uvs := PackedVector2Array()
	var colors := PackedColorArray()
	vertices.resize(total_verts)
	normals.resize(total_verts)
	uvs.resize(total_verts)
	colors.resize(total_verts)

	var idx: int = 0
	for gz in range(verts_z):
		var ez: int = gz + 1
		var wz: float = wz_ext[ez]
		var dz_span: float = maxf(absf(wz_ext[ez + 1] - wz_ext[ez - 1]), 0.05)
		var dz_sign: float = signf(wz_ext[ez + 1] - wz_ext[ez - 1])
		var v_coord: float = float(gz) / float(subdiv_z)

		for gx in range(verts_x):
			var ex: int = gx + 1
			var wx: float = wx_ext[ex]
			var dx_span: float = maxf(absf(wx_ext[ex + 1] - wx_ext[ex - 1]), 0.05)
			var dx_sign: float = signf(wx_ext[ex + 1] - wx_ext[ex - 1])
			var u_coord: float = float(gx) / float(subdiv_x)

			var wy: float = h_grid[ez * ext_x + ex]
			var l_depth: float = lake_depth_grid[idx]
			var nrm: Vector3
			if l_depth > 0.05:
				nrm = Vector3.UP
			else:
				var dh_dx: float = ((h_grid[ez * ext_x + (ex + 1)] - h_grid[ez * ext_x + (ex - 1)]) * dx_sign) / dx_span
				var dh_dz: float = ((h_grid[(ez + 1) * ext_x + ex] - h_grid[(ez - 1) * ext_x + ex]) * dz_sign) / dz_span
				nrm = Vector3(-dh_dx, 1.0, -dh_dz).normalized()

			vertices[idx] = Vector3(wx, wy, wz)
			normals[idx] = nrm
			uvs[idx] = Vector2(u_coord, v_coord)
			colors[idx] = Color(snow_bias_grid[idx], stream_foam_grid[idx], l_depth, 1.0)
			idx += 1

	var indices := PackedInt32Array()
	indices.resize(subdiv_x * subdiv_z * 6)
	var tri_idx: int = 0
	for gz in range(subdiv_z):
		var row_start: int = gz * verts_x
		var next_row_start: int = (gz + 1) * verts_x
		for gx in range(subdiv_x):
			var i00: int = row_start + gx
			var i10: int = i00 + 1
			var i01: int = next_row_start + gx
			var i11: int = i01 + 1

			indices[tri_idx] = i00
			indices[tri_idx + 1] = i10
			indices[tri_idx + 2] = i01
			indices[tri_idx + 3] = i10
			indices[tri_idx + 4] = i11
			indices[tri_idx + 5] = i01
			tri_idx += 6

	var arrays := []
	arrays.resize(Mesh.ARRAY_MAX)
	arrays[Mesh.ARRAY_VERTEX] = vertices
	arrays[Mesh.ARRAY_NORMAL] = normals
	arrays[Mesh.ARRAY_TEX_UV] = uvs
	arrays[Mesh.ARRAY_COLOR] = colors
	arrays[Mesh.ARRAY_INDEX] = indices

	var manifold_mesh := ArrayMesh.new()
	manifold_mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arrays)

	_terrain_mesh_instance = MeshInstance3D.new()
	_terrain_mesh_instance.name = "ManifoldTerrainMesh"
	_terrain_mesh_instance.mesh = manifold_mesh
	_terrain_mesh_instance.material_override = _surface_shader_mat
	_terrain_root.add_child(_terrain_mesh_instance)

	if config.generate_collider:
		_terrain_body = StaticBody3D.new()
		_terrain_body.name = "TerrainStaticBody"
		_terrain_body.collision_layer = config.collision_layer
		_terrain_body.collision_mask = 0

		_terrain_col_shape = CollisionShape3D.new()
		_terrain_col_shape.name = "TerrainCollisionShape"
		_terrain_col_shape.shape = manifold_mesh.create_trimesh_shape()
		_terrain_body.add_child(_terrain_col_shape)
		_terrain_root.add_child(_terrain_body)


func _build_waterfall_landmark() -> void:
	_waterfall_root = Node3D.new()
	_waterfall_root.name = "LauterbrunnenWaterfall"
	add_child(_waterfall_root)

	var lip_y: float = sample_height(Vector3(_waterfall_brink_xz.x, 0.0, _waterfall_brink_xz.y + 45.0))
	var plunge_h: float = maxf(lip_y - _lake_level_m, 120.0)
	var fall_z: float = _waterfall_brink_xz.y - 75.0

	# Translucent cascading whitewater plume (non-colliding so pilots can fly right through the mist!)
	var plume_mesh := CylinderMesh.new()
	plume_mesh.top_radius = 7.5
	plume_mesh.bottom_radius = 18.0
	plume_mesh.height = plunge_h
	plume_mesh.radial_segments = 8

	var plume_mi := MeshInstance3D.new()
	plume_mi.name = "WaterfallPlume"
	plume_mi.mesh = plume_mesh
	plume_mi.material_override = _waterfall_mist_material
	plume_mi.position = Vector3(_waterfall_brink_xz.x, _lake_level_m + plunge_h * 0.5, fall_z)
	plume_mi.rotation_degrees = Vector3(14.0, 0.0, 0.0)
	_waterfall_root.add_child(plume_mi)

	# Rising spray cloud at the base of the falls
	var mist_sphere := SphereMesh.new()
	mist_sphere.radius = 36.0
	mist_sphere.height = 32.0
	var mist_mi := MeshInstance3D.new()
	mist_mi.name = "WaterfallBaseSpray"
	mist_mi.mesh = mist_sphere
	mist_mi.material_override = _waterfall_mist_material
	mist_mi.position = Vector3(_waterfall_brink_xz.x, _lake_level_m + 10.0, fall_z - 32.0)
	_waterfall_root.add_child(mist_mi)


func _create_scenery_chunk_slot(slot_idx: int) -> SceneryChunk:
	var chunk := SceneryChunk.new()

	chunk.root = Node3D.new()
	chunk.root.name = "SceneryChunkSlot_%d" % slot_idx
	add_child(chunk.root)

	chunk.scenery_root = Node3D.new()
	chunk.scenery_root.name = "AlpineSceneryVisuals"
	chunk.root.add_child(chunk.scenery_root)

	if config.generate_collider:
		chunk.scenery_body = StaticBody3D.new()
		chunk.scenery_body.name = "AlpineSceneryStaticBody"
		chunk.scenery_body.collision_layer = config.collision_layer
		chunk.scenery_body.collision_mask = 0
		chunk.root.add_child(chunk.scenery_body)

	return chunk


func _build_scenery_chunk_at_index(chunk: SceneryChunk, cz: int) -> void:
	chunk.assigned_cz = cz
	var center_z: float = -float(cz) * _chunk_length_m
	chunk.z_min = center_z - _chunk_length_m * 0.5
	chunk.z_max = center_z + _chunk_length_m * 0.5

	_clear_chunk_scenery(chunk)
	if config.enable_scenery:
		_populate_chunk_scenery(chunk, cz)


func _clear_chunk_scenery(chunk: SceneryChunk) -> void:
	chunk.scenery_meta.clear()
	if chunk.scenery_root != null and is_instance_valid(chunk.scenery_root):
		for child in chunk.scenery_root.get_children():
			chunk.scenery_root.remove_child(child)
			child.free()
	if chunk.scenery_body != null and is_instance_valid(chunk.scenery_body):
		for child in chunk.scenery_body.get_children():
			chunk.scenery_body.remove_child(child)
			child.free()


func _populate_chunk_scenery(chunk: SceneryChunk, cz: int) -> void:
	var target_count: int = clampi(
		int(roundf(float(config.scenery_per_chunk) * config.obstacle_density_scale * _runtime_difficulty_scale)),
		0,
		96
	)
	if target_count <= 0:
		return

	var z_low: float = chunk.z_min + SCENERY_EDGE_MARGIN_M
	var z_high: float = chunk.z_max - SCENERY_EDGE_MARGIN_M
	if z_low >= z_high:
		return

	var half_x: float = config.inner_corridor_size_m.x * 0.48
	var placed_xz: Array[Vector2] = []
	var min_sep_sq: float = MIN_SCENERY_SEP_M * MIN_SCENERY_SEP_M
	var chalets_in_chunk: int = 0

	for idx in range(target_count):
		var u_z: float = _hash_rand01(cz, idx, 21)
		var wz: float = lerpf(z_low, z_high, u_z)
		if absf(wz) < config.spawn_safe_zone_z_m:
			continue

		var u_x: float = _hash_rand01(cz, idx, 22)
		var wx: float = lerpf(-half_x, half_x, u_x)

		var cand_xz := Vector2(wx, wz)
		var overlaps: bool = false
		for prev in placed_xz:
			if cand_xz.distance_squared_to(prev) < min_sep_sq:
				overlaps = true
				break
		if overlaps:
			continue

		var sample: Vector4 = _sample_surface_point(wx, wz)
		var ground_y: float = sample.x
		var stream_foam: float = sample.z
		var lake_depth: float = sample.w
		# Never place trees/buildings in lake water or inside the meadow stream channel
		if lake_depth > 0.02 or stream_foam > 0.08 or ground_y <= _lake_level_m + 2.5:
			continue

		var nrm: Vector3 = sample_normal(Vector3(wx, 0.0, wz))
		var u_kind: float = _hash_rand01(cz, idx, 23)
		var u_scale: float = _hash_rand01(cz, idx, 24)
		var u_aux: float = _hash_rand01(cz, idx, 25)

		# Clustered forest islands: _grove_noise > 0.05 forms dense spruce copses with sunny clearings between!
		var grove_val: float = _grove_noise.get_noise_2d(wx, wz)
		var dist_to_meadow: float = Vector2((wx - _meadow_center.x) / 700.0, (wz - _meadow_center.y) / 760.0).length()

		if dist_to_meadow < 0.85 and nrm.y > 0.92 and grove_val < -0.10 and chalets_in_chunk < 2 and u_kind < 0.16:
			# Sunny flat meadow clearing -> Swiss timber alp hut / chalet for unmistakable human scale!
			placed_xz.append(cand_xz)
			chalets_in_chunk += 1
			_spawn_alp_chalet(chunk, wx, ground_y, wz, u_aux * TAU)
		elif ground_y < _treeline_m and nrm.y > 0.74 and grove_val > 0.04:
			placed_xz.append(cand_xz)
			_spawn_conifer(chunk, wx, ground_y, wz, u_scale, u_aux)
		elif ground_y > _snowline_m - 120.0 and nrm.y > 0.42 and u_kind > 0.52:
			# High-altitude jagged granite gendarmes along upper arêtes & rocky shoulders
			placed_xz.append(cand_xz)
			_spawn_granite_gendarme(chunk, wx, ground_y, wz, u_scale, u_aux)


func _spawn_alp_chalet(chunk: SceneryChunk, wx: float, ground_y: float, wz: float, yaw_rad: float) -> void:
	var chalet_node := Node3D.new()
	chalet_node.position = Vector3(wx, ground_y, wz)
	chalet_node.rotation.y = yaw_rad
	chunk.scenery_root.add_child(chalet_node)

	var width_m: float = 9.2
	var length_m: float = 11.4
	var wall_h: float = 4.4

	# Stone foundation + weathered timber cabin walls
	var body_mesh := BoxMesh.new()
	body_mesh.size = Vector3(width_m, wall_h + 2.0, length_m)
	var body_mi := MeshInstance3D.new()
	body_mi.mesh = body_mesh
	body_mi.material_override = _chalet_wood_material
	body_mi.position = Vector3(0.0, wall_h * 0.5 - 1.0, 0.0)
	chalet_node.add_child(body_mi)

	# Low-pitched Swiss overhanging slate gable roof (two angled eaves)
	var eave_w: float = width_m * 0.64
	var roof_len: float = length_m + 2.2
	for side in [-1.0, 1.0]:
		var roof_slab := BoxMesh.new()
		roof_slab.size = Vector3(eave_w, 0.45, roof_len)
		var roof_mi := MeshInstance3D.new()
		roof_mi.mesh = roof_slab
		roof_mi.material_override = _chalet_roof_material
		roof_mi.position = Vector3(side * width_m * 0.27, wall_h + 0.85, 0.0)
		roof_mi.rotation.z = -side * deg_to_rad(23.0)
		chalet_node.add_child(roof_mi)

	if chunk.scenery_body != null:
		var box_shape := BoxShape3D.new()
		box_shape.size = Vector3(width_m + 1.0, wall_h + 2.2, length_m + 1.0)
		var col := CollisionShape3D.new()
		col.shape = box_shape
		col.position = Vector3(wx, ground_y + (wall_h + 2.2) * 0.5, wz)
		col.rotation.y = yaw_rad
		chunk.scenery_body.add_child(col)

	chunk.scenery_meta.append({
		"type": &"alp_chalet",
		"position": Vector3(wx, ground_y + wall_h * 0.5, wz),
	})


func _spawn_conifer(chunk: SceneryChunk, wx: float, ground_y: float, wz: float, u_scale: float, u_aux: float) -> void:
	var tree_h: float = lerpf(15.0, 29.0, u_scale)
	var crown_r: float = lerpf(3.0, 5.5, u_aux)

	var trunk_h: float = tree_h * 0.35 + 2.0
	var trunk_mesh := CylinderMesh.new()
	trunk_mesh.height = trunk_h
	trunk_mesh.bottom_radius = crown_r * 0.16
	trunk_mesh.top_radius = crown_r * 0.10
	trunk_mesh.radial_segments = 6
	var trunk_mi := MeshInstance3D.new()
	trunk_mi.mesh = trunk_mesh
	trunk_mi.material_override = _trunk_material
	trunk_mi.position = Vector3(wx, ground_y - 1.5 + trunk_h * 0.5, wz)
	chunk.scenery_root.add_child(trunk_mi)

	var lower_h: float = tree_h * 0.58
	var lower_cone := CylinderMesh.new()
	lower_cone.height = lower_h
	lower_cone.bottom_radius = crown_r
	lower_cone.top_radius = crown_r * 0.18
	lower_cone.radial_segments = 7
	var lower_mi := MeshInstance3D.new()
	lower_mi.mesh = lower_cone
	lower_mi.material_override = _foliage_material
	lower_mi.position = Vector3(wx, ground_y + tree_h * 0.20 + lower_h * 0.5, wz)
	chunk.scenery_root.add_child(lower_mi)

	var upper_h: float = tree_h * 0.46
	var upper_cone := CylinderMesh.new()
	upper_cone.height = upper_h
	upper_cone.bottom_radius = crown_r * 0.72
	upper_cone.top_radius = 0.05
	upper_cone.radial_segments = 7
	var upper_mi := MeshInstance3D.new()
	upper_mi.mesh = upper_cone
	upper_mi.material_override = _foliage_material
	upper_mi.position = Vector3(wx, ground_y + tree_h * 0.52 + upper_h * 0.5, wz)
	chunk.scenery_root.add_child(upper_mi)

	if chunk.scenery_body != null:
		var col_shape := CylinderShape3D.new()
		col_shape.height = tree_h
		col_shape.radius = crown_r * 0.52
		var col := CollisionShape3D.new()
		col.shape = col_shape
		col.position = Vector3(wx, ground_y + tree_h * 0.5, wz)
		chunk.scenery_body.add_child(col)

	chunk.scenery_meta.append({
		"type": &"conifer",
		"position": Vector3(wx, ground_y + tree_h * 0.5, wz),
	})


func _spawn_granite_gendarme(chunk: SceneryChunk, wx: float, ground_y: float, wz: float, u_scale: float, u_aux: float) -> void:
	var vis_h: float = lerpf(14.0, 42.0, u_scale)
	var total_h: float = vis_h + SCENERY_SINK_DEPTH_M
	var base_r: float = lerpf(4.2, 9.5, u_aux)
	var top_r: float = base_r * 0.24
	var center := Vector3(wx, ground_y - SCENERY_SINK_DEPTH_M + total_h * 0.5, wz)

	var mesh := CylinderMesh.new()
	mesh.height = total_h
	mesh.bottom_radius = base_r
	mesh.top_radius = top_r
	mesh.radial_segments = 5
	var mi := MeshInstance3D.new()
	mi.mesh = mesh
	mi.material_override = _granite_material
	mi.position = center
	mi.rotation.y = u_aux * TAU
	chunk.scenery_root.add_child(mi)

	if chunk.scenery_body != null:
		var shape := CylinderShape3D.new()
		shape.height = total_h
		shape.radius = (base_r + top_r) * 0.52
		var col := CollisionShape3D.new()
		col.shape = shape
		col.position = center
		chunk.scenery_body.add_child(col)

	chunk.scenery_meta.append({
		"type": &"gendarme",
		"position": center,
	})


func _hash_rand01(cz: int, item_idx: int, salt: int) -> float:
	var h: int = (_active_seed * 73856093) ^ (cz * 19349663) ^ (item_idx * 83492791) ^ (salt * 2654435761)
	h = abs(h ^ (h >> 13))
	h = (h * 1274126177) & 0x7fffffff
	return float(h % 1000000) / 1000000.0
