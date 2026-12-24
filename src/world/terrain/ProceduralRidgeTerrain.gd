class_name ProceduralRidgeTerrain
extends ITerrainProvider
## Deterministic procedural ridge/canyon terrain with seamless -Z chunk recycling,
## 3D obstacle colliders (stone arches, canyon spires, ridge pylons), and Jolt trimesh collision.

const NORMAL_SAMPLE_EPSILON_M: float = 1.25
const ROCK_SLOPE_START: float = 0.20
const ROCK_SLOPE_FULL: float = 0.52
const OBSTACLE_EDGE_MARGIN_M: float = 22.0
const OBSTACLE_SINK_DEPTH_M: float = 5.0
const MIN_OBSTACLE_SEPARATION_M: float = 28.0


class TerrainChunk extends RefCounted:
	var assigned_cz: int = -999999
	var z_min: float = 0.0
	var z_max: float = 0.0
	var root: Node3D
	var mesh_instance: MeshInstance3D
	var static_body: StaticBody3D
	var collision_shape: CollisionShape3D
	var obstacles_root: Node3D
	var obstacles_body: StaticBody3D
	var obstacles_meta: Array[Dictionary] = []


var config: TerrainConfig = TerrainConfig.new()
var amplitude_m: float = 42.0:
	set(value):
		amplitude_m = value
		if config != null:
			config.amplitude_m = value
var frequency: float = 0.0085:
	set(value):
		frequency = value
		if config != null:
			config.frequency = value

var _chunks: Array[TerrainChunk] = []
var _chunk_length_m: float = 600.0
var _chunks_behind: int = 1
var _chunks_ahead: int = 2
var _current_viewer_cz: int = 0
var _recycled_chunk_count: int = 0
var _runtime_difficulty_scale: float = 1.0
var _is_loaded: bool = false

var _terrain_material: StandardMaterial3D
var _rock_material: StandardMaterial3D
var _pylon_material: StandardMaterial3D
var _beacon_material: StandardMaterial3D


func get_provider_id() -> StringName:
	return &"procedural_ridge"


func get_static_body() -> StaticBody3D:
	for chunk in _chunks:
		if chunk.assigned_cz == _current_viewer_cz and chunk.static_body != null:
			return chunk.static_body
	if not _chunks.is_empty():
		return _chunks[0].static_body
	return null


func get_chunk_length_m() -> float:
	return _chunk_length_m


func get_active_chunk_indices() -> PackedInt32Array:
	var out := PackedInt32Array()
	for chunk in _chunks:
		out.append(chunk.assigned_cz)
	out.sort()
	return out


func get_recycled_chunk_count() -> int:
	return _recycled_chunk_count


func get_active_obstacle_count() -> int:
	var total: int = 0
	for chunk in _chunks:
		total += chunk.obstacles_meta.size()
	return total


func get_chunk_obstacles(cz: int) -> Array[Dictionary]:
	for chunk in _chunks:
		if chunk.assigned_cz == cz:
			return chunk.obstacles_meta.duplicate(true)
	return []


func set_difficulty_scale(scale: float) -> void:
	var clamped: float = clampf(scale, 0.25, 3.0)
	if is_equal_approx(clamped, _runtime_difficulty_scale):
		return
	_runtime_difficulty_scale = clamped


func load_world(world_config: Resource) -> void:
	unload_world()
	if world_config is TerrainConfig:
		config = world_config as TerrainConfig
		amplitude_m = config.amplitude_m
		frequency = config.frequency
	else:
		config.amplitude_m = amplitude_m
		config.frequency = frequency

	_init_shared_materials()

	var chunk_count: int = maxi(config.active_chunk_count, 2)
	_chunk_length_m = maxf(config.terrain_size_m.y / float(chunk_count), 40.0)
	_chunks_behind = 1 if chunk_count >= 3 else 0
	_chunks_ahead = chunk_count - 1 - _chunks_behind
	_current_viewer_cz = 0
	_recycled_chunk_count = 0

	for slot_idx in range(chunk_count):
		var chunk := _create_chunk_slot(slot_idx)
		_chunks.append(chunk)
		var initial_cz: int = -_chunks_behind + slot_idx
		_build_chunk_at_index(chunk, initial_cz)

	_is_loaded = true


func unload_world() -> void:
	for chunk in _chunks:
		_clear_chunk_obstacles(chunk)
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
	_terrain_material = null
	_rock_material = null
	_pylon_material = null
	_beacon_material = null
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

	# Keep chunks that are already assigned to one of the desired indices
	var occupied: Dictionary = {}
	var free_chunks: Array[TerrainChunk] = []
	for chunk in _chunks:
		if desired_cz_list.has(chunk.assigned_cz):
			occupied[chunk.assigned_cz] = true
		else:
			free_chunks.append(chunk)

	# Recycle out-of-range chunks into newly uncovered forward/rear indices
	var free_idx: int = 0
	for needed_cz in desired_cz_list:
		if not occupied.has(needed_cz) and free_idx < free_chunks.size():
			var recycled_chunk: TerrainChunk = free_chunks[free_idx]
			free_idx += 1
			_build_chunk_at_index(recycled_chunk, needed_cz)
			_recycled_chunk_count += 1


func sample_height(world_pos: Vector3) -> float:
	var half_width: float = config.valley_half_width_m if config != null else 140.0
	var floor_scale: float = config.valley_floor_scale if config != null else 0.12
	var valley_factor: float = clampf(absf(world_pos.x) / maxf(half_width, 1.0), floor_scale, 1.0)
	var ridge: float = (
		sin(world_pos.x * frequency) * cos(world_pos.z * frequency) * 0.65
		+ sin(world_pos.z * frequency * 2.1) * 0.35
	)
	return maxf(0.0, (ridge + 0.6) * amplitude_m * valley_factor)


func sample_normal(world_pos: Vector3) -> Vector3:
	var eps: float = NORMAL_SAMPLE_EPSILON_M
	var hx_pos: float = sample_height(Vector3(world_pos.x + eps, 0.0, world_pos.z))
	var hx_neg: float = sample_height(Vector3(world_pos.x - eps, 0.0, world_pos.z))
	var hz_pos: float = sample_height(Vector3(world_pos.x, 0.0, world_pos.z + eps))
	var hz_neg: float = sample_height(Vector3(world_pos.x, 0.0, world_pos.z - eps))

	var dh_dx: float = (hx_pos - hx_neg) / (2.0 * eps)
	var dh_dz: float = (hz_pos - hz_neg) / (2.0 * eps)
	return Vector3(-dh_dx, 1.0, -dh_dz).normalized()


func _init_shared_materials() -> void:
	_terrain_material = StandardMaterial3D.new()
	_terrain_material.vertex_color_use_as_albedo = true
	_terrain_material.roughness = 0.88
	_terrain_material.metallic = 0.02

	_rock_material = StandardMaterial3D.new()
	_rock_material.albedo_color = config.steep_rock_color.darkened(0.08)
	_rock_material.roughness = 0.92
	_rock_material.metallic = 0.03

	_pylon_material = StandardMaterial3D.new()
	_pylon_material.albedo_color = Color(0.20, 0.23, 0.27)
	_pylon_material.roughness = 0.48
	_pylon_material.metallic = 0.55

	_beacon_material = StandardMaterial3D.new()
	_beacon_material.albedo_color = Color(1.0, 0.72, 0.22)
	_beacon_material.emission_enabled = true
	_beacon_material.emission = Color(1.0, 0.62, 0.14)
	_beacon_material.emission_energy_multiplier = 1.8
	_beacon_material.roughness = 0.30


func _create_chunk_slot(slot_idx: int) -> TerrainChunk:
	var chunk := TerrainChunk.new()

	chunk.root = Node3D.new()
	chunk.root.name = "TerrainChunkSlot_%d" % slot_idx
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

	chunk.obstacles_root = Node3D.new()
	chunk.obstacles_root.name = "ObstaclesVisuals"
	chunk.root.add_child(chunk.obstacles_root)

	if config.generate_collider:
		chunk.obstacles_body = StaticBody3D.new()
		chunk.obstacles_body.name = "ObstaclesStaticBody"
		chunk.obstacles_body.collision_layer = config.collision_layer
		chunk.obstacles_body.collision_mask = 0
		chunk.root.add_child(chunk.obstacles_body)

	return chunk


func _build_chunk_at_index(chunk: TerrainChunk, cz: int) -> void:
	chunk.assigned_cz = cz
	var center_z: float = -float(cz) * _chunk_length_m
	chunk.z_min = center_z - _chunk_length_m * 0.5
	chunk.z_max = center_z + _chunk_length_m * 0.5

	var array_mesh: ArrayMesh = _build_chunk_mesh(chunk.z_min, chunk.z_max)
	chunk.mesh_instance.mesh = array_mesh
	if chunk.collision_shape != null:
		chunk.collision_shape.shape = array_mesh.create_trimesh_shape()

	_clear_chunk_obstacles(chunk)
	if config.enable_obstacles:
		_populate_chunk_obstacles(chunk, cz)


func _build_chunk_mesh(z_min: float, z_max: float) -> ArrayMesh:
	var chunk_count: int = maxi(config.active_chunk_count, 2)
	var subdiv_x: int = maxi(config.subdivisions, 8)
	var subdiv_z: int = maxi(int(roundf(float(config.subdivisions) / float(chunk_count))), 8)
	var verts_x: int = subdiv_x + 1
	var verts_z: int = subdiv_z + 1
	var total_verts: int = verts_x * verts_z

	var width_x: float = config.terrain_size_m.x
	var half_width_x: float = width_x * 0.5
	var step_x: float = width_x / float(subdiv_x)
	var span_z: float = z_max - z_min
	var step_z: float = span_z / float(subdiv_z)
	var max_peak_h: float = maxf(amplitude_m * 1.55, 1.0)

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
		# Pin exact z_min / z_max at seam edges to prevent any floating-point crack between chunks
		var wz: float = z_min if gz == 0 else (z_max if gz == subdiv_z else z_min + float(gz) * step_z)
		var v_coord: float = float(gz) / float(subdiv_z)
		for gx in range(verts_x):
			var wx: float = -half_width_x if gx == 0 else (half_width_x if gx == subdiv_x else -half_width_x + float(gx) * step_x)
			var u_coord: float = float(gx) / float(subdiv_x)
			var sample_pt := Vector3(wx, 0.0, wz)
			var wy: float = sample_height(sample_pt)
			var nrm: Vector3 = sample_normal(sample_pt)

			vertices[idx] = Vector3(wx, wy, wz)
			normals[idx] = nrm
			uvs[idx] = Vector2(u_coord, v_coord)
			colors[idx] = _shade_vertex_color(wy, max_peak_h, nrm)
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

			# Counter-clockwise winding when viewed from +Y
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


func _clear_chunk_obstacles(chunk: TerrainChunk) -> void:
	chunk.obstacles_meta.clear()
	if chunk.obstacles_root != null and is_instance_valid(chunk.obstacles_root):
		for child in chunk.obstacles_root.get_children():
			chunk.obstacles_root.remove_child(child)
			child.free()
	if chunk.obstacles_body != null and is_instance_valid(chunk.obstacles_body):
		for child in chunk.obstacles_body.get_children():
			chunk.obstacles_body.remove_child(child)
			child.free()


func _populate_chunk_obstacles(chunk: TerrainChunk, cz: int) -> void:
	var target_count: int = clampi(
		int(roundf(float(config.obstacles_per_chunk) * config.obstacle_density_scale * _runtime_difficulty_scale)),
		0,
		48
	)
	if target_count <= 0:
		return

	var z_low: float = chunk.z_min + minf(OBSTACLE_EDGE_MARGIN_M, _chunk_length_m * 0.2)
	var z_high: float = chunk.z_max - minf(OBSTACLE_EDGE_MARGIN_M, _chunk_length_m * 0.2)
	if z_low >= z_high:
		return

	var valley_hw: float = maxf(config.valley_half_width_m, 40.0)
	var max_half_x: float = minf(valley_hw * 0.90, config.terrain_size_m.x * 0.42)
	var placed_xz: Array[Vector2] = []
	var min_sep_sq: float = MIN_OBSTACLE_SEPARATION_M * MIN_OBSTACLE_SEPARATION_M

	for obs_idx in range(target_count):
		var u_z: float = _hash_rand01(cz, obs_idx, 1)
		var wz: float = lerpf(z_low, z_high, u_z)

		# Keep spawn corridor and rear area behind spawn clear of obstacles
		if wz > -config.spawn_safe_zone_z_m:
			continue

		var u_type: float = _hash_rand01(cz, obs_idx, 2)
		var u_x: float = _hash_rand01(cz, obs_idx, 3)
		var u_scale: float = _hash_rand01(cz, obs_idx, 4)
		var u_aux: float = _hash_rand01(cz, obs_idx, 5)

		var wx: float
		var obs_type: StringName
		if u_type < 0.28:
			obs_type = &"arch"
			wx = lerpf(-max_half_x * 0.35, max_half_x * 0.35, u_x)
		elif u_type < 0.66:
			obs_type = &"spire"
			wx = lerpf(-max_half_x * 0.78, max_half_x * 0.78, u_x)
		else:
			obs_type = &"pylon"
			var side: float = -1.0 if u_x < 0.5 else 1.0
			var shoulder_t: float = absf(u_x * 2.0 - 1.0)
			wx = side * lerpf(max_half_x * 0.20, max_half_x * 0.88, shoulder_t)

		var candidate_xz := Vector2(wx, wz)
		var overlaps: bool = false
		for prev_xz in placed_xz:
			if candidate_xz.distance_squared_to(prev_xz) < min_sep_sq:
				overlaps = true
				break
		if overlaps:
			continue

		placed_xz.append(candidate_xz)

		match obs_type:
			&"arch":
				_spawn_stone_arch(chunk, wx, wz, u_scale, u_aux)
			&"spire":
				_spawn_canyon_spire(chunk, wx, wz, u_scale, u_aux)
			&"pylon":
				_spawn_ridge_pylon(chunk, wx, wz, u_scale, u_aux)


func _spawn_stone_arch(chunk: TerrainChunk, wx: float, wz: float, u_scale: float, u_aux: float) -> void:
	var clear_span_m: float = lerpf(28.0, 44.0, u_scale)
	var opening_height_m: float = lerpf(20.0, 32.0, u_aux)
	var pillar_width_m: float = 5.5
	var arch_depth_m: float = 7.5
	var lintel_height_m: float = 5.5

	var left_x: float = wx - (clear_span_m * 0.5 + pillar_width_m * 0.5)
	var right_x: float = wx + (clear_span_m * 0.5 + pillar_width_m * 0.5)
	var ground_l: float = sample_height(Vector3(left_x, 0.0, wz))
	var ground_r: float = sample_height(Vector3(right_x, 0.0, wz))
	var base_floor_y: float = maxf(ground_l, ground_r)
	var lintel_bottom_y: float = base_floor_y + opening_height_m

	# Left pillar
	var left_bottom_y: float = ground_l - OBSTACLE_SINK_DEPTH_M
	var left_h: float = maxf(lintel_bottom_y - left_bottom_y, 8.0)
	var left_pos := Vector3(left_x, left_bottom_y + left_h * 0.5, wz)
	_add_box_obstacle_part(chunk, Vector3(pillar_width_m, left_h, arch_depth_m), left_pos, _rock_material, true)

	# Right pillar
	var right_bottom_y: float = ground_r - OBSTACLE_SINK_DEPTH_M
	var right_h: float = maxf(lintel_bottom_y - right_bottom_y, 8.0)
	var right_pos := Vector3(right_x, right_bottom_y + right_h * 0.5, wz)
	_add_box_obstacle_part(chunk, Vector3(pillar_width_m, right_h, arch_depth_m), right_pos, _rock_material, true)

	# Overhead stone lintel beam
	var lintel_width_m: float = clear_span_m + pillar_width_m * 2.2
	var lintel_pos := Vector3(wx, lintel_bottom_y + lintel_height_m * 0.5, wz)
	_add_box_obstacle_part(chunk, Vector3(lintel_width_m, lintel_height_m, arch_depth_m * 1.08), lintel_pos, _rock_material, true)

	chunk.obstacles_meta.append({
		"type": &"arch",
		"position": Vector3(wx, base_floor_y + opening_height_m * 0.5, wz),
		"left_pillar_pos": left_pos,
		"right_pillar_pos": right_pos,
		"lintel_pos": lintel_pos,
		"clear_span_m": clear_span_m,
		"opening_height_m": opening_height_m,
	})


func _spawn_canyon_spire(chunk: TerrainChunk, wx: float, wz: float, u_scale: float, u_aux: float) -> void:
	var ground_y: float = sample_height(Vector3(wx, 0.0, wz))
	var visible_h: float = lerpf(28.0, 62.0, u_scale)
	var total_h: float = visible_h + OBSTACLE_SINK_DEPTH_M
	var base_radius: float = lerpf(4.0, 8.2, u_aux)
	var top_radius: float = base_radius * 0.30
	var center_pos := Vector3(wx, ground_y - OBSTACLE_SINK_DEPTH_M + total_h * 0.5, wz)

	var cyl_mesh := CylinderMesh.new()
	cyl_mesh.height = total_h
	cyl_mesh.bottom_radius = base_radius
	cyl_mesh.top_radius = top_radius
	cyl_mesh.radial_segments = 7
	cyl_mesh.rings = 1

	var mi := MeshInstance3D.new()
	mi.mesh = cyl_mesh
	mi.material_override = _rock_material
	mi.position = center_pos
	chunk.obstacles_root.add_child(mi)

	if chunk.obstacles_body != null:
		var cyl_shape := CylinderShape3D.new()
		cyl_shape.height = total_h
		cyl_shape.radius = (base_radius + top_radius) * 0.55
		var col := CollisionShape3D.new()
		col.shape = cyl_shape
		col.position = center_pos
		chunk.obstacles_body.add_child(col)

	chunk.obstacles_meta.append({
		"type": &"spire",
		"position": center_pos,
		"height_m": visible_h,
		"radius_m": (base_radius + top_radius) * 0.55,
	})


func _spawn_ridge_pylon(chunk: TerrainChunk, wx: float, wz: float, u_scale: float, u_aux: float) -> void:
	var ground_y: float = sample_height(Vector3(wx, 0.0, wz))
	var visible_h: float = lerpf(32.0, 56.0, u_scale)
	var total_h: float = visible_h + OBSTACLE_SINK_DEPTH_M
	var width_m: float = lerpf(3.6, 5.2, u_aux)
	var shaft_pos := Vector3(wx, ground_y - OBSTACLE_SINK_DEPTH_M + total_h * 0.5, wz)

	_add_box_obstacle_part(chunk, Vector3(width_m, total_h, width_m), shaft_pos, _pylon_material, true)

	# High-contrast solar beacon band near pylon crown
	var beacon_h: float = 2.6
	var beacon_pos := Vector3(wx, ground_y + visible_h - beacon_h * 0.6, wz)
	_add_box_obstacle_part(chunk, Vector3(width_m * 1.18, beacon_h, width_m * 1.18), beacon_pos, _beacon_material, false)

	chunk.obstacles_meta.append({
		"type": &"pylon",
		"position": shaft_pos,
		"height_m": visible_h,
		"width_m": width_m,
	})


func _add_box_obstacle_part(
	chunk: TerrainChunk,
	size: Vector3,
	pos: Vector3,
	mat: Material,
	with_collider: bool
) -> void:
	var box_mesh := BoxMesh.new()
	box_mesh.size = size
	var mi := MeshInstance3D.new()
	mi.mesh = box_mesh
	mi.material_override = mat
	mi.position = pos
	chunk.obstacles_root.add_child(mi)

	if with_collider and chunk.obstacles_body != null:
		var box_shape := BoxShape3D.new()
		box_shape.size = size
		var col := CollisionShape3D.new()
		col.shape = box_shape
		col.position = pos
		chunk.obstacles_body.add_child(col)


func _hash_rand01(cz: int, item_idx: int, salt: int) -> float:
	var h: int = (config.world_seed * 73856093) ^ (cz * 19349663) ^ (item_idx * 83492791) ^ (salt * 2654435761)
	h = abs(h ^ (h >> 13))
	h = (h * 1274126177) & 0x7fffffff
	return float(h % 1000000) / 1000000.0


func _shade_vertex_color(height_m: float, max_height_m: float, normal: Vector3) -> Color:
	var elev_t: float = clampf(height_m / max_height_m, 0.0, 1.0)
	var base_col: Color
	if elev_t < 0.55:
		base_col = config.valley_floor_color.lerp(config.mid_slope_color, elev_t / 0.55)
	else:
		base_col = config.mid_slope_color.lerp(config.high_ridge_color, (elev_t - 0.55) / 0.45)

	var steepness: float = 1.0 - clampf(normal.y, 0.0, 1.0)
	var rock_blend: float = smoothstep(ROCK_SLOPE_START, ROCK_SLOPE_FULL, steepness)
	return base_col.lerp(config.steep_rock_color, rock_blend)
