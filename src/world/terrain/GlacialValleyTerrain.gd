class_name GlacialValleyTerrain
extends ITerrainProvider
## Generative terrestrial Swiss Alpine Glacial Valley (Lauterbrunnen / Mattertal style):
## - Domain-warped meandering U-shaped glacial trough with braided turquoise meltwater river & moraines
## - Ridged multifractal + gradient-damped ("Swiss") alpine peaks, hanging cirques, and snowline shading
## - Seamless -Z chunk recycling + Jolt trimesh & 3D scenery colliders (conifer groves, granite pinnacles, stone viaducts)

const NORMAL_SAMPLE_EPSILON_M: float = 1.75
const SPAWN_ALIGNMENT_FADE_Z_M: float = 340.0
const SCENERY_EDGE_MARGIN_M: float = 26.0
const SCENERY_SINK_DEPTH_M: float = 5.0
const MIN_SCENERY_SEP_M: float = 24.0


class ValleyChunk extends RefCounted:
	var assigned_cz: int = -999999
	var z_min: float = 0.0
	var z_max: float = 0.0
	var root: Node3D
	var mesh_instance: MeshInstance3D
	var static_body: StaticBody3D
	var collision_shape: CollisionShape3D
	var scenery_root: Node3D
	var scenery_body: StaticBody3D
	var scenery_meta: Array[Dictionary] = []


var config: GlacialValleyConfig = GlacialValleyConfig.new()

var _active_seed: int = 1
var _meander_amp_m: float = 280.0
var _valley_hw_m: float = 165.0
var _trough_height_m: float = 195.0
var _peak_relief_m: float = 340.0
var _snowline_m: float = 215.0

var _spine_noise: FastNoiseLite
var _width_noise: FastNoiseLite
var _ridge_noise: FastNoiseLite
var _cirque_noise: FastNoiseLite
var _detail_noise: FastNoiseLite

var _chunks: Array[ValleyChunk] = []
var _chunk_length_m: float = 720.0
var _chunks_behind: int = 1
var _chunks_ahead: int = 3
var _current_viewer_cz: int = 0
var _recycled_chunk_count: int = 0
var _runtime_difficulty_scale: float = 1.0
var _is_loaded: bool = false

var _terrain_material: StandardMaterial3D
var _granite_material: StandardMaterial3D
var _stone_bridge_material: StandardMaterial3D
var _trunk_material: StandardMaterial3D
var _foliage_material: StandardMaterial3D


func get_provider_id() -> StringName:
	return &"swiss_glacial_valley"


func get_active_seed() -> int:
	return _active_seed


func get_static_body() -> StaticBody3D:
	for chunk in _chunks:
		if chunk.assigned_cz == _current_viewer_cz and chunk.static_body != null:
			return chunk.static_body
	if not _chunks.is_empty():
		return _chunks[0].static_body
	return null


func get_recycled_chunk_count() -> int:
	return _recycled_chunk_count


func get_active_scenery_count() -> int:
	var total: int = 0
	for chunk in _chunks:
		total += chunk.scenery_meta.size()
	return total


func set_difficulty_scale(scale: float) -> void:
	_runtime_difficulty_scale = clampf(scale, 0.25, 3.0)


func load_world(world_config: Resource) -> void:
	unload_world()
	if world_config is GlacialValleyConfig:
		config = world_config as GlacialValleyConfig
	elif config == null:
		config = GlacialValleyConfig.new()

	if config.randomize_seed_on_load or config.world_seed == 0:
		var rng := RandomNumberGenerator.new()
		rng.randomize()
		_active_seed = int(rng.randi() & 0x7fffffff)
		if _active_seed == 0:
			_active_seed = 1
	else:
		_active_seed = abs(config.world_seed)

	_configure_generative_morphology(_active_seed)
	_init_shared_materials()

	var chunk_count: int = maxi(config.active_chunk_count, 3)
	_chunk_length_m = maxf(config.terrain_size_m.y / float(chunk_count), 80.0)
	_chunks_behind = 1
	_chunks_ahead = chunk_count - 1 - _chunks_behind
	_current_viewer_cz = 0
	_recycled_chunk_count = 0

	for slot_idx in range(chunk_count):
		var chunk := _create_chunk_slot(slot_idx)
		_chunks.append(chunk)
		var initial_cz: int = -_chunks_behind + slot_idx
		_build_chunk_at_index(chunk, initial_cz)

	_is_loaded = true
	print("Generated Swiss Glacial Valley [seed=%d | trough=%.0fm | peaks=%.0fm | snowline=%.0fm]" % [
		_active_seed,
		_valley_hw_m * 2.0,
		_trough_height_m + _peak_relief_m,
		_snowline_m
	])


func unload_world() -> void:
	for chunk in _chunks:
		_clear_chunk_scenery(chunk)
		if chunk.collision_shape != null and is_instance_valid(chunk.collision_shape):
			chunk.collision_shape.shape = null
		if chunk.mesh_instance != null and is_instance_valid(chunk.mesh_instance):
			chunk.mesh_instance.mesh = null
			chunk.mesh_instance.material_override = null
		if chunk.root != null and is_instance_valid(chunk.root):
			if chunk.root.get_parent() == self:
				remove_child(chunk.root)
			chunk.root.free()
	_chunks.clear()
	_spine_noise = null
	_width_noise = null
	_ridge_noise = null
	_cirque_noise = null
	_detail_noise = null
	_terrain_material = null
	_granite_material = null
	_stone_bridge_material = null
	_trunk_material = null
	_foliage_material = null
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
	var free_chunks: Array[ValleyChunk] = []
	for chunk in _chunks:
		if desired_cz_list.has(chunk.assigned_cz):
			occupied[chunk.assigned_cz] = true
		else:
			free_chunks.append(chunk)

	var free_idx: int = 0
	for needed_cz in desired_cz_list:
		if not occupied.has(needed_cz) and free_idx < free_chunks.size():
			var recycled_chunk: ValleyChunk = free_chunks[free_idx]
			free_idx += 1
			_build_chunk_at_index(recycled_chunk, needed_cz)
			_recycled_chunk_count += 1


func sample_corridor_center_x(world_z: float) -> float:
	if _spine_noise == null:
		return 0.0
	var spawn_fade: float = smoothstep(0.0, SPAWN_ALIGNMENT_FADE_Z_M, absf(world_z))
	return _spine_noise.get_noise_1d(world_z) * _meander_amp_m * spawn_fade


func _sample_river_center_x(world_z: float, valley_center_x: float, half_width: float) -> float:
	if _detail_noise == null:
		return valley_center_x
	var braid_offset: float = _detail_noise.get_noise_2d(world_z * 0.35, 91.7) * (half_width * 0.32)
	return valley_center_x + braid_offset


func _sample_valley_half_width(world_z: float) -> float:
	if _width_noise == null:
		return _valley_hw_m
	# Vary between narrow granite gorges (0.72x) and wide sunlit glacial basins (1.42x)
	var w_mod: float = lerpf(0.72, 1.42, (_width_noise.get_noise_1d(world_z) + 1.0) * 0.5)
	return _valley_hw_m * w_mod


func sample_height(world_pos: Vector3) -> float:
	if _ridge_noise == null:
		return 0.0

	var wx: float = world_pos.x
	var wz: float = world_pos.z

	var spine_x: float = sample_corridor_center_x(wz)
	var half_w: float = _sample_valley_half_width(wz)
	var dist_from_spine: float = absf(wx - spine_x)
	var u: float = dist_from_spine / maxf(half_w, 20.0)

	# 1. Flat-ish glacial valley floor + incised meltwater river channel + lateral moraine mounds
	var floor_undulation: float = (_detail_noise.get_noise_2d(wx * 0.45, wz * 0.45) + 1.0) * 2.8
	var river_x: float = _sample_river_center_x(wz, spine_x, half_w)
	var river_dist: float = absf(wx - river_x)
	var river_cut: float = (1.0 - smoothstep(6.0, 22.0, river_dist)) * 4.6

	# Lateral moraine rubble ridge tucked along the base of the glacial walls (u ~ 0.68)
	var moraine_bell: float = exp(-pow((u - 0.68) / 0.16, 2.0))
	var moraine_rough: float = 0.55 + 0.45 * _detail_noise.get_noise_2d(wx * 1.3, wz * 1.3)
	var moraine_h: float = moraine_bell * 15.0 * moraine_rough

	var floor_h: float = maxf(1.2, 6.5 + floor_undulation - river_cut + moraine_h)

	# 2. Classic U-shaped parabolic/quartic glacial trough walls (Lauterbrunnen sheer shoulders)
	var wall_ramp: float = smoothstep(0.56, 1.38, u)
	var u_trough_wall: float = pow(wall_ramp, 1.55) * _trough_height_m

	# Carve hanging tributary valleys / glacial cirques into the main trough walls
	var cirque_raw: float = _cirque_noise.get_noise_2d(wx, wz)
	# Where cirque_raw is low (< -0.25), a side hanging valley cuts down toward an alp lip (~85m)
	var hanging_pass_factor: float = smoothstep(-0.55, 0.18, cirque_raw)
	u_trough_wall *= lerpf(0.46, 1.0, hanging_pass_factor)

	# 3. Towering ridged-multifractal Alpine horns, arêtes, and cols above the trough shoulders
	var mountain_mask: float = smoothstep(0.72, 2.15, u)
	var ridged_primary: float = clampf((_ridge_noise.get_noise_2d(wx, wz) + 1.0) * 0.5, 0.0, 1.0)
	# Sharpen peaks into pyramidal Alpine horns (Matterhorn/Eiger profile) while preserving cols
	var horn_profile: float = pow(ridged_primary, 1.55)

	# "Swiss" gradient-style crag detail damped on sheer faces, stronger on upper spurs
	var crag_detail: float = _detail_noise.get_noise_2d(wx * 1.8, wz * 1.8) * 18.0 * smoothstep(0.62, 1.4, u)
	var massif_h: float = mountain_mask * (horn_profile * _peak_relief_m * lerpf(0.55, 1.15, hanging_pass_factor))

	return maxf(0.5, floor_h + u_trough_wall + massif_h + maxf(0.0, crag_detail))


func sample_normal(world_pos: Vector3) -> Vector3:
	var eps: float = NORMAL_SAMPLE_EPSILON_M
	var hx_pos: float = sample_height(Vector3(world_pos.x + eps, 0.0, world_pos.z))
	var hx_neg: float = sample_height(Vector3(world_pos.x - eps, 0.0, world_pos.z))
	var hz_pos: float = sample_height(Vector3(world_pos.x, 0.0, world_pos.z + eps))
	var hz_neg: float = sample_height(Vector3(world_pos.x, 0.0, world_pos.z - eps))

	var dh_dx: float = (hx_pos - hx_neg) / (2.0 * eps)
	var dh_dz: float = (hz_pos - hz_neg) / (2.0 * eps)
	return Vector3(-dh_dx, 1.0, -dh_dz).normalized()


func _configure_generative_morphology(seed_val: int) -> void:
	var morph_rng := RandomNumberGenerator.new()
	morph_rng.seed = seed_val

	# Subtle run-to-run morphological variety so every seed feels like a distinct Swiss valley
	_meander_amp_m = config.meander_amplitude_m * morph_rng.randf_range(0.78, 1.28)
	_valley_hw_m = config.base_valley_half_width_m * morph_rng.randf_range(0.86, 1.18)
	_trough_height_m = config.trough_wall_height_m * morph_rng.randf_range(0.88, 1.18)
	_peak_relief_m = config.peak_relief_m * morph_rng.randf_range(0.88, 1.22)
	_snowline_m = config.snowline_altitude_m * morph_rng.randf_range(0.88, 1.14)

	_spine_noise = FastNoiseLite.new()
	_spine_noise.seed = seed_val
	_spine_noise.noise_type = FastNoiseLite.TYPE_SIMPLEX_SMOOTH
	_spine_noise.frequency = morph_rng.randf_range(0.00042, 0.00068)
	_spine_noise.fractal_type = FastNoiseLite.FRACTAL_FBM
	_spine_noise.fractal_octaves = 2

	_width_noise = FastNoiseLite.new()
	_width_noise.seed = seed_val ^ 0x13579bdf
	_width_noise.noise_type = FastNoiseLite.TYPE_SIMPLEX_SMOOTH
	_width_noise.frequency = 0.00075
	_width_noise.fractal_octaves = 2

	_ridge_noise = FastNoiseLite.new()
	_ridge_noise.seed = seed_val ^ 0x2468ace0
	_ridge_noise.noise_type = FastNoiseLite.TYPE_SIMPLEX_SMOOTH
	_ridge_noise.fractal_type = FastNoiseLite.FRACTAL_RIDGED
	_ridge_noise.fractal_octaves = 5
	_ridge_noise.fractal_lacunarity = 2.12
	_ridge_noise.fractal_gain = 0.52
	_ridge_noise.frequency = morph_rng.randf_range(0.0011, 0.0016)
	_ridge_noise.domain_warp_enabled = true
	_ridge_noise.domain_warp_type = FastNoiseLite.DOMAIN_WARP_SIMPLEX_REDUCED
	_ridge_noise.domain_warp_amplitude = 95.0
	_ridge_noise.domain_warp_frequency = 0.0012

	_cirque_noise = FastNoiseLite.new()
	_cirque_noise.seed = seed_val ^ 0x55aa55aa
	_cirque_noise.noise_type = FastNoiseLite.TYPE_CELLULAR
	_cirque_noise.cellular_distance_function = FastNoiseLite.DISTANCE_EUCLIDEAN
	_cirque_noise.cellular_return_type = FastNoiseLite.RETURN_DISTANCE2_SUB
	_cirque_noise.frequency = 0.0018

	_detail_noise = FastNoiseLite.new()
	_detail_noise.seed = seed_val ^ 0x0f0f0f0f
	_detail_noise.noise_type = FastNoiseLite.TYPE_SIMPLEX_SMOOTH
	_detail_noise.fractal_type = FastNoiseLite.FRACTAL_FBM
	_detail_noise.fractal_octaves = 3
	_detail_noise.frequency = 0.011


func _init_shared_materials() -> void:
	_terrain_material = StandardMaterial3D.new()
	_terrain_material.vertex_color_use_as_albedo = true
	_terrain_material.roughness = 0.86
	_terrain_material.metallic = 0.02

	_granite_material = StandardMaterial3D.new()
	_granite_material.albedo_color = config.granite_cliff_color.darkened(0.06)
	_granite_material.roughness = 0.92
	_granite_material.metallic = 0.03

	_stone_bridge_material = StandardMaterial3D.new()
	_stone_bridge_material.albedo_color = Color(0.47, 0.46, 0.44)
	_stone_bridge_material.roughness = 0.88

	_trunk_material = StandardMaterial3D.new()
	_trunk_material.albedo_color = Color(0.24, 0.16, 0.10)
	_trunk_material.roughness = 0.95

	_foliage_material = StandardMaterial3D.new()
	_foliage_material.albedo_color = config.conifer_belt_color.darkened(0.05)
	_foliage_material.roughness = 0.88


func _create_chunk_slot(slot_idx: int) -> ValleyChunk:
	var chunk := ValleyChunk.new()

	chunk.root = Node3D.new()
	chunk.root.name = "ValleyChunkSlot_%d" % slot_idx
	add_child(chunk.root)

	chunk.mesh_instance = MeshInstance3D.new()
	chunk.mesh_instance.name = "ChunkMesh"
	chunk.mesh_instance.material_override = _terrain_material
	chunk.root.add_child(chunk.mesh_instance)

	if config.generate_collider:
		chunk.static_body = StaticBody3D.new()
		chunk.static_body.name = "TerrainStaticBody"
		chunk.static_body.collision_layer = config.collision_layer
		chunk.static_body.collision_mask = 0

		chunk.collision_shape = CollisionShape3D.new()
		chunk.collision_shape.name = "TerrainCollisionShape"
		chunk.static_body.add_child(chunk.collision_shape)
		chunk.root.add_child(chunk.static_body)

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


func _build_chunk_at_index(chunk: ValleyChunk, cz: int) -> void:
	chunk.assigned_cz = cz
	var center_z: float = -float(cz) * _chunk_length_m
	chunk.z_min = center_z - _chunk_length_m * 0.5
	chunk.z_max = center_z + _chunk_length_m * 0.5

	var array_mesh: ArrayMesh = _build_chunk_mesh(chunk.z_min, chunk.z_max)
	chunk.mesh_instance.mesh = array_mesh
	if chunk.collision_shape != null:
		chunk.collision_shape.shape = array_mesh.create_trimesh_shape()

	_clear_chunk_scenery(chunk)
	if config.enable_scenery:
		_populate_chunk_scenery(chunk, cz)


func _build_chunk_mesh(z_min: float, z_max: float) -> ArrayMesh:
	var subdiv_x: int = maxi(config.subdivisions_x, 16)
	var subdiv_z: int = maxi(config.chunk_subdivisions_z, 8)
	var verts_x: int = subdiv_x + 1
	var verts_z: int = subdiv_z + 1
	var total_verts: int = verts_x * verts_z

	var width_x: float = config.terrain_size_m.x
	var half_width_x: float = width_x * 0.5
	var step_x: float = width_x / float(subdiv_x)
	var span_z: float = z_max - z_min
	var step_z: float = span_z / float(subdiv_z)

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
		var wz: float = z_min if gz == 0 else (z_max if gz == subdiv_z else z_min + float(gz) * step_z)
		var v_coord: float = float(gz) / float(subdiv_z)
		var spine_x: float = sample_corridor_center_x(wz)
		var half_w: float = _sample_valley_half_width(wz)
		var river_x: float = _sample_river_center_x(wz, spine_x, half_w)

		for gx in range(verts_x):
			var wx: float = -half_width_x if gx == 0 else (half_width_x if gx == subdiv_x else -half_width_x + float(gx) * step_x)
			var u_coord: float = float(gx) / float(subdiv_x)
			var sample_pt := Vector3(wx, 0.0, wz)
			var wy: float = sample_height(sample_pt)
			var nrm: Vector3 = sample_normal(sample_pt)
			var river_dist: float = absf(wx - river_x)

			vertices[idx] = Vector3(wx, wy, wz)
			normals[idx] = nrm
			uvs[idx] = Vector2(u_coord, v_coord)
			colors[idx] = _shade_swiss_biome(wx, wz, wy, nrm, river_dist)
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

	var array_mesh := ArrayMesh.new()
	array_mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arrays)
	return array_mesh


func _shade_swiss_biome(wx: float, wz: float, wy: float, normal: Vector3, river_dist: float) -> Color:
	var steepness: float = 1.0 - clampf(normal.y, 0.0, 1.0)
	var tex_var: float = _detail_noise.get_noise_2d(wx * 2.2, wz * 2.2) * 0.5 + 0.5

	# 1. Valley pasture -> subalpine conifer dark green -> high alpine tundra
	var meadow_col: Color = config.meadow_color.lerp(config.meadow_color.lightened(0.10), tex_var)
	var forest_blend: float = smoothstep(18.0, 65.0, wy) * (1.0 - smoothstep(155.0, 210.0, wy))
	var veg_col: Color = meadow_col.lerp(config.conifer_belt_color, forest_blend * 0.82)
	if wy > 165.0:
		var tundra_t: float = smoothstep(165.0, _snowline_m, wy)
		veg_col = veg_col.lerp(config.gravel_bank_color.darkened(0.12), tundra_t * 0.75)

	# 2. Sheer granite glacial trough walls & dark wet waterfall streaks
	var rock_col: Color = config.granite_cliff_color.lerp(config.dark_wet_rock_color, smoothstep(0.45, 0.85, steepness) * tex_var)
	var cliff_mask: float = smoothstep(0.18, 0.44, steepness)
	var col: Color = veg_col.lerp(rock_col, cliff_mask)

	# 3. High-altitude snowpack & glacier ice (clings to ridges/bowls; steepest vertical faces stay bare granite!)
	var snow_elev_noise: float = (_detail_noise.get_noise_2d(wx * 0.7, wz * 0.7)) * 22.0
	var snow_alt_t: float = smoothstep(_snowline_m - 24.0 + snow_elev_noise, _snowline_m + 32.0 + snow_elev_noise, wy)
	var snow_slope_hold: float = 1.0 - smoothstep(0.38, 0.68, steepness)
	var snow_mask: float = clampf(snow_alt_t * snow_slope_hold, 0.0, 1.0)
	col = col.lerp(config.alpine_snow_color, snow_mask)

	# 4. Braided turquoise glacial meltwater river & gravel cobble banks on the valley floor
	if wy < 22.0 and river_dist < 24.0:
		var gravel_t: float = 1.0 - smoothstep(13.0, 23.0, river_dist)
		col = col.lerp(config.gravel_bank_color, gravel_t * 0.85)
		var water_t: float = 1.0 - smoothstep(6.5, 13.5, river_dist)
		col = col.lerp(config.glacial_river_color, water_t)

	return col


func _clear_chunk_scenery(chunk: ValleyChunk) -> void:
	chunk.scenery_meta.clear()
	if chunk.scenery_root != null and is_instance_valid(chunk.scenery_root):
		for child in chunk.scenery_root.get_children():
			chunk.scenery_root.remove_child(child)
			child.free()
	if chunk.scenery_body != null and is_instance_valid(chunk.scenery_body):
		for child in chunk.scenery_body.get_children():
			chunk.scenery_body.remove_child(child)
			child.free()


func _populate_chunk_scenery(chunk: ValleyChunk, cz: int) -> void:
	var target_count: int = clampi(
		int(roundf(float(config.scenery_per_chunk) * config.obstacle_density_scale * _runtime_difficulty_scale)),
		0,
		64
	)
	if target_count <= 0:
		return

	var z_low: float = chunk.z_min + SCENERY_EDGE_MARGIN_M
	var z_high: float = chunk.z_max - SCENERY_EDGE_MARGIN_M
	if z_low >= z_high:
		return

	var placed_xz: Array[Vector2] = []
	var min_sep_sq: float = MIN_SCENERY_SEP_M * MIN_SCENERY_SEP_M

	for idx in range(target_count):
		var u_z: float = _hash_rand01(cz, idx, 11)
		var wz: float = lerpf(z_low, z_high, u_z)
		if absf(wz) < config.spawn_safe_zone_z_m:
			continue

		var spine_x: float = sample_corridor_center_x(wz)
		var half_w: float = _sample_valley_half_width(wz)
		var river_x: float = _sample_river_center_x(wz, spine_x, half_w)

		var u_kind: float = _hash_rand01(cz, idx, 12)
		var u_x: float = _hash_rand01(cz, idx, 13)
		var u_scale: float = _hash_rand01(cz, idx, 14)
		var u_aux: float = _hash_rand01(cz, idx, 15)

		# Occasional Swiss stone viaduct bridge spanning the glacial river (~1 per 2 chunks)
		if idx == 0 and u_kind < 0.48 and wz < -config.spawn_safe_zone_z_m * 1.5:
			_spawn_swiss_viaduct(chunk, river_x, wz, u_scale, u_aux)
			placed_xz.append(Vector2(river_x, wz))
			continue

		var side: float = -1.0 if u_x < 0.5 else 1.0
		var lateral_t: float = absf(u_x * 2.0 - 1.0)
		var wx: float = spine_x + side * lerpf(half_w * 0.18, half_w * 0.92, lateral_t)

		# Keep trees and rock pinnacles out of the active river channel
		if absf(wx - river_x) < 19.0:
			continue

		var cand_xz := Vector2(wx, wz)
		var overlaps: bool = false
		for prev in placed_xz:
			if cand_xz.distance_squared_to(prev) < min_sep_sq:
				overlaps = true
				break
		if overlaps:
			continue

		var ground_y: float = sample_height(Vector3(wx, 0.0, wz))
		var nrm: Vector3 = sample_normal(Vector3(wx, 0.0, wz))

		# Spawn spruce/larch conifers on gentler valley & moraine slopes below treeline, granite pinnacles on steeper spurs
		if u_kind < 0.74 and ground_y < _snowline_m - 35.0 and nrm.y > 0.72:
			placed_xz.append(cand_xz)
			_spawn_alpine_conifer(chunk, wx, ground_y, wz, u_scale, u_aux)
		elif ground_y < _snowline_m + 20.0:
			placed_xz.append(cand_xz)
			_spawn_granite_pinnacle(chunk, wx, ground_y, wz, u_scale, u_aux)


func _spawn_alpine_conifer(chunk: ValleyChunk, wx: float, ground_y: float, wz: float, u_scale: float, u_aux: float) -> void:
	var tree_h: float = lerpf(16.0, 31.0, u_scale)
	var crown_r: float = lerpf(3.4, 6.0, u_aux)

	# Trunk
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

	# Lower & upper spruce cones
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
		col_shape.radius = crown_r * 0.55
		var col := CollisionShape3D.new()
		col.shape = col_shape
		col.position = Vector3(wx, ground_y + tree_h * 0.5, wz)
		chunk.scenery_body.add_child(col)

	chunk.scenery_meta.append({
		"type": &"pine_tree",
		"position": Vector3(wx, ground_y + tree_h * 0.5, wz),
	})


func _spawn_granite_pinnacle(chunk: ValleyChunk, wx: float, ground_y: float, wz: float, u_scale: float, u_aux: float) -> void:
	var vis_h: float = lerpf(26.0, 58.0, u_scale)
	var total_h: float = vis_h + SCENERY_SINK_DEPTH_M
	var base_r: float = lerpf(4.5, 9.0, u_aux)
	var top_r: float = base_r * 0.26
	var center := Vector3(wx, ground_y - SCENERY_SINK_DEPTH_M + total_h * 0.5, wz)

	var mesh := CylinderMesh.new()
	mesh.height = total_h
	mesh.bottom_radius = base_r
	mesh.top_radius = top_r
	mesh.radial_segments = 6
	var mi := MeshInstance3D.new()
	mi.mesh = mesh
	mi.material_override = _granite_material
	mi.position = center
	chunk.scenery_root.add_child(mi)

	if chunk.scenery_body != null:
		var shape := CylinderShape3D.new()
		shape.height = total_h
		shape.radius = (base_r + top_r) * 0.55
		var col := CollisionShape3D.new()
		col.shape = shape
		col.position = center
		chunk.scenery_body.add_child(col)

	chunk.scenery_meta.append({
		"type": &"pinnacle",
		"position": center,
	})


func _spawn_swiss_viaduct(chunk: ValleyChunk, center_x: float, wz: float, u_scale: float, u_aux: float) -> void:
	# Multi-pier Swiss stone viaduct bridge (Landwasser style) with wide fly-under central span
	var central_span_m: float = lerpf(34.0, 48.0, u_scale)
	var deck_clearance_m: float = lerpf(24.0, 36.0, u_aux)
	var pier_w: float = 5.2
	var deck_depth: float = 8.0
	var deck_h: float = 4.6

	var left_x: float = center_x - (central_span_m * 0.5 + pier_w * 0.5)
	var right_x: float = center_x + (central_span_m * 0.5 + pier_w * 0.5)
	var gl: float = sample_height(Vector3(left_x, 0.0, wz))
	var gr: float = sample_height(Vector3(right_x, 0.0, wz))
	var river_y: float = sample_height(Vector3(center_x, 0.0, wz))
	var deck_bottom_y: float = maxf(river_y, maxf(gl, gr)) + deck_clearance_m

	var left_bottom: float = gl - SCENERY_SINK_DEPTH_M
	var left_h: float = maxf(deck_bottom_y - left_bottom, 10.0)
	_add_viaduct_box(chunk, Vector3(pier_w, left_h, deck_depth), Vector3(left_x, left_bottom + left_h * 0.5, wz))

	var right_bottom: float = gr - SCENERY_SINK_DEPTH_M
	var right_h: float = maxf(deck_bottom_y - right_bottom, 10.0)
	_add_viaduct_box(chunk, Vector3(pier_w, right_h, deck_depth), Vector3(right_x, right_bottom + right_h * 0.5, wz))

	# Outer abutment piers & horizontal stone deck
	var outer_span_m: float = central_span_m + pier_w * 2.0 + 36.0
	var deck_pos := Vector3(center_x, deck_bottom_y + deck_h * 0.5, wz)
	_add_viaduct_box(chunk, Vector3(outer_span_m, deck_h, deck_depth * 1.05), deck_pos)

	chunk.scenery_meta.append({
		"type": &"viaduct",
		"position": Vector3(center_x, deck_bottom_y - deck_clearance_m * 0.5, wz),
		"deck_pos": deck_pos,
	})


func _add_viaduct_box(chunk: ValleyChunk, size: Vector3, pos: Vector3) -> void:
	var bm := BoxMesh.new()
	bm.size = size
	var mi := MeshInstance3D.new()
	mi.mesh = bm
	mi.material_override = _stone_bridge_material
	mi.position = pos
	chunk.scenery_root.add_child(mi)

	if chunk.scenery_body != null:
		var bs := BoxShape3D.new()
		bs.size = size
		var col := CollisionShape3D.new()
		col.shape = bs
		col.position = pos
		chunk.scenery_body.add_child(col)


func _hash_rand01(cz: int, item_idx: int, salt: int) -> float:
	var h: int = (_active_seed * 73856093) ^ (cz * 19349663) ^ (item_idx * 83492791) ^ (salt * 2654435761)
	h = abs(h ^ (h >> 13))
	h = (h * 1274126177) & 0x7fffffff
	return float(h % 1000000) / 1000000.0
