class_name ArchipelagoTerrain
extends ITerrainProvider
## Infinite 2D Omnidirectional Stylized Low-Poly Archipelago & Sea-Stack terrain provider:
## - Pluggable ITopographySampler (defaults to ArchipelagoTopographySampler; swappable to Alpine / Mesas)
## - Asynchronous multi-core WorkerThreadPool 3-ring 2D chunk generator + frame-budgeted main-thread commits
## - Reuse of pre-sampled chunk height grids for O(1) bilinear prop scatter + pre-packed MultiMesh buffers
## - Vertical chunk perimeter skirts + snapped 2-ring infinite low-poly ocean mesh & Jolt sea collider

const LAND_SHADER_PATH: String = "res://assets/shaders/stylized_archipelago.gdshader"
const OCEAN_SHADER_PATH: String = "res://assets/shaders/stylized_ocean.gdshader"
const PROP_SHADER_PATH: String = "res://assets/shaders/stylized_prop.gdshader"
const NORMAL_SAMPLE_EPSILON_M: float = 2.0
const SKIRT_DEPTH_M: float = 30.0
const OCEAN_SNAP_STEP_M: float = 64.0
const OCEAN_INNER_HALF_M: float = 1280.0
const OCEAN_INNER_STEP_M: float = 32.0
const OCEAN_OUTER_HALF_M: float = 14080.0
const OCEAN_COLLIDER_THICKNESS_M: float = 4.0
const LIVE_REBUILD_DEBOUNCE_S: float = 0.16
const CHUNK_SWITCH_HYSTERESIS_M: float = 68.0
const MAX_CONCURRENT_WORKER_JOBS: int = 8
const MAX_COMMITS_PER_FRAME: int = 2


class IslandChunk extends RefCounted:
	var coord: Vector2i = Vector2i(999999, 999999)
	var lod_level: int = -1
	var root: Node3D
	var mesh_instance: MeshInstance3D
	var static_body: StaticBody3D
	var collision_shape: CollisionShape3D
	var landmarks_root: Node3D
	var landmarks_meta: Array[Dictionary] = []
	var pines_mm: MultiMeshInstance3D
	var boulders_mm: MultiMeshInstance3D
	var shrubs_mm: MultiMeshInstance3D
	var beacons_mm: MultiMeshInstance3D


class ChunkBuildJob extends RefCounted:
	var epoch: int = 0
	var coord: Vector2i = Vector2i.ZERO
	var lod_level: int = 0
	var center_x: float = 0.0
	var center_z: float = 0.0
	var chunk_size: float = 560.0
	var subdiv: int = 16
	var want_collider: bool = false
	var sea_level_m: float = 0.0
	var spawn_origin: Vector3 = Vector3.ZERO
	var sampler_ref: ITopographySampler
	var scatter_ref: ArchipelagoScatterGenerator
	var task_id: int = -1

	# Pure CPU arrays populated on worker thread (zero RenderingServer / PhysicsServer3D RIDs off main thread!)
	var terrain_arrays: Array = []
	var combined_faces: PackedVector3Array = PackedVector3Array()
	var landmark_items: Array[Dictionary] = []
	var scatter_data: Dictionary = {}


var config: ArchipelagoConfig = ArchipelagoConfig.new()
var topography_sampler: ITopographySampler = ArchipelagoTopographySampler.new()
var scatter_generator: ArchipelagoScatterGenerator = ArchipelagoScatterGenerator.new()

var _active_seed: int = 7071
var _is_loaded: bool = false
var _generation_epoch: int = 0
var _viewer_chunk: Vector2i = Vector2i.ZERO
var _last_viewer_pos: Vector3 = Vector3.ZERO
var _spawn_transform: Transform3D = Transform3D(Basis.IDENTITY, Vector3(0.0, 95.0, 0.0))
var _spawn_velocity: Vector3 = Vector3(0.0, 0.0, -26.0)

var _chunks_root: Node3D
var _active_chunks: Dictionary = {} # Vector2i -> IslandChunk
var _chunk_pool: Array[IslandChunk] = []
var _pending_coords: Array[Vector2i] = []
var _pending_set: Dictionary = {} # Vector2i -> int (desired_lod)
var _inflight_jobs: Array[ChunkBuildJob] = []
var _inflight_coords: Dictionary = {} # Vector2i -> int (lod_level being built)
var _ready_commits: Array[ChunkBuildJob] = []
var _stream_rebuild_count: int = 0

var _ocean_root: Node3D
var _ocean_mesh_instance: MeshInstance3D
var _ocean_body: StaticBody3D
var _ocean_col_shape: CollisionShape3D

var _land_shader_mat: ShaderMaterial
var _ocean_shader_mat: ShaderMaterial
var _prop_shader_mat: ShaderMaterial

var _last_topo_signature: String = ""
var _rebuild_debounce_timer_s: float = -1.0


func get_provider_id() -> StringName:
	return &"stylized_archipelago_2d"


func get_active_seed() -> int:
	return _active_seed


func get_active_chunk_count() -> int:
	return _active_chunks.size()


func get_stream_rebuild_count() -> int:
	return _stream_rebuild_count


func set_topography_sampler(sampler: ITopographySampler) -> void:
	if sampler == null:
		return
	_wait_and_clear_async_pipeline()
	topography_sampler = sampler
	if _is_loaded:
		topography_sampler.configure(config, _active_seed)
		if scatter_generator != null:
			scatter_generator.configure(config, _active_seed)
		_refresh_spawn()
		_rebuild_all_active_chunks()


func load_world(world_config: Resource) -> void:
	unload_world()

	if world_config is ArchipelagoConfig:
		config = world_config as ArchipelagoConfig
	elif config == null:
		config = ArchipelagoConfig.new()

	if config.randomize_seed_on_load:
		var rng := RandomNumberGenerator.new()
		rng.randomize()
		_active_seed = int(rng.randi() & 0x3FFFFFFF)
		if _active_seed == 0:
			_active_seed = 7071
	else:
		_active_seed = config.world_seed if config.world_seed != 0 else 7071

	_generation_epoch += 1
	if topography_sampler == null:
		topography_sampler = ArchipelagoTopographySampler.new()
	topography_sampler.configure(config, _active_seed)
	if scatter_generator == null:
		scatter_generator = ArchipelagoScatterGenerator.new()
	scatter_generator.configure(config, _active_seed)
	_last_topo_signature = _compute_topo_signature()

	_init_materials()
	_refresh_spawn()

	_chunks_root = Node3D.new()
	_chunks_root.name = "ArchipelagoChunks2D"
	add_child(_chunks_root)

	_build_ocean_nodes()

	_is_loaded = true
	_last_viewer_pos = _spawn_transform.origin
	_viewer_chunk = _world_to_chunk_coord(_last_viewer_pos)
	_sync_ocean_position(_last_viewer_pos)

	_schedule_ring_chunks(_viewer_chunk)
	flush_pending_streaming()


func unload_world() -> void:
	_is_loaded = false
	_rebuild_debounce_timer_s = -1.0
	_wait_and_clear_async_pipeline()
	_pending_coords.clear()
	_pending_set.clear()
	_active_chunks.clear()
	_chunk_pool.clear()
	_stream_rebuild_count = 0

	if _chunks_root != null and is_instance_valid(_chunks_root):
		if _chunks_root.get_parent() == self:
			remove_child(_chunks_root)
		_chunks_root.free()
	_chunks_root = null

	if _ocean_root != null and is_instance_valid(_ocean_root):
		if _ocean_root.get_parent() == self:
			remove_child(_ocean_root)
		_ocean_root.free()
	_ocean_root = null
	_ocean_mesh_instance = null
	_ocean_body = null
	_ocean_col_shape = null


func _process(dt: float) -> void:
	if _rebuild_debounce_timer_s >= 0.0:
		_rebuild_debounce_timer_s -= dt
		if _rebuild_debounce_timer_s <= 0.0:
			_rebuild_debounce_timer_s = -1.0
			_apply_topography_rebuild()

	if _is_loaded:
		_pump_async_streaming(MAX_COMMITS_PER_FRAME)


func notify_config_mutated() -> void:
	if not _is_loaded or config == null:
		return
	_sync_shader_uniforms()
	if _ocean_root != null:
		_ocean_root.position.y = config.sea_level_m

	var new_sig: String = _compute_topo_signature()
	if new_sig != _last_topo_signature:
		_last_topo_signature = new_sig
		_rebuild_debounce_timer_s = LIVE_REBUILD_DEBOUNCE_S


func flush_live_config_rebuild() -> void:
	if _rebuild_debounce_timer_s >= 0.0:
		_rebuild_debounce_timer_s = -1.0
		_apply_topography_rebuild()


func update_streaming(viewer_pos: Vector3) -> void:
	if not _is_loaded:
		return

	_last_viewer_pos = viewer_pos
	_sync_ocean_position(viewer_pos)

	if _should_shift_viewer_chunk(viewer_pos):
		_viewer_chunk = _world_to_chunk_coord(viewer_pos)
		_schedule_ring_chunks(_viewer_chunk)

	_pump_async_streaming(MAX_COMMITS_PER_FRAME)


func flush_pending_streaming() -> void:
	if not _is_loaded:
		return

	# Evict any hysteresis-retained chunks beyond exact lod2_radius_chunks when explicitly flushed
	var r0: int = maxi(config.lod0_radius_chunks, 1)
	var r1: int = maxi(config.lod1_radius_chunks, r0 + 1)
	var exact_max_r: int = maxi(config.lod2_radius_chunks, r1 + 1)
	var extra_release: Array[Vector2i] = []
	for existing_key in _active_chunks.keys():
		var coord: Vector2i = existing_key
		var dist: int = maxi(absi(coord.x - _viewer_chunk.x), absi(coord.y - _viewer_chunk.y))
		if dist > exact_max_r:
			extra_release.append(coord)
	for coord in extra_release:
		var chunk: IslandChunk = _active_chunks[coord]
		_active_chunks.erase(coord)
		_deactivate_chunk_to_pool(chunk)

	while not _pending_coords.is_empty() or not _inflight_jobs.is_empty() or not _ready_commits.is_empty():
		_dispatch_worker_jobs(16)
		for job in _inflight_jobs:
			WorkerThreadPool.wait_for_task_completion(job.task_id)
			_inflight_coords.erase(job.coord)
			_ready_commits.append(job)
		_inflight_jobs.clear()
		_commit_ready_jobs(128)


func sample_height(world_pos: Vector3) -> float:
	if topography_sampler == null:
		return 0.0
	return topography_sampler.sample_surface_height_xz(world_pos.x, world_pos.z)


func sample_raw_elevation(world_pos: Vector3) -> float:
	if topography_sampler == null:
		return 0.0
	return topography_sampler.sample_raw_elevation_xz(world_pos.x, world_pos.z)


func sample_normal(world_pos: Vector3) -> Vector3:
	if topography_sampler == null:
		return Vector3.UP
	var sea: float = topography_sampler.get_sea_level_m()
	var raw_c: float = topography_sampler.sample_raw_elevation_xz(world_pos.x, world_pos.z)
	if raw_c <= sea + 0.02:
		return Vector3.UP

	var eps: float = NORMAL_SAMPLE_EPSILON_M
	var hx_pos: float = sample_height(Vector3(world_pos.x + eps, 0.0, world_pos.z))
	var hx_neg: float = sample_height(Vector3(world_pos.x - eps, 0.0, world_pos.z))
	var hz_pos: float = sample_height(Vector3(world_pos.x, 0.0, world_pos.z + eps))
	var hz_neg: float = sample_height(Vector3(world_pos.x, 0.0, world_pos.z - eps))

	var dh_dx: float = (hx_pos - hx_neg) / (2.0 * eps)
	var dh_dz: float = (hz_pos - hz_neg) / (2.0 * eps)
	return Vector3(-dh_dx, 1.0, -dh_dz).normalized()


func sample_corridor_center_x(world_z: float) -> float:
	if topography_sampler == null:
		return _last_viewer_pos.x
	var center_x: float = _last_viewer_pos.x
	var best_x: float = center_x
	var best_h: float = 1.0e9
	for step_i in range(-4, 5):
		var candidate_x: float = center_x + float(step_i) * 85.0
		var h: float = topography_sampler.sample_surface_height_xz(candidate_x, world_z)
		var penalty: float = absf(float(step_i)) * 2.5
		if h + penalty < best_h:
			best_h = h + penalty
			best_x = candidate_x
	return best_x


func get_spawn_transform(_fallback: Transform3D) -> Transform3D:
	return _spawn_transform


func get_spawn_velocity(_fallback: Vector3) -> Vector3:
	return _spawn_velocity


func has_chunk_at(coord: Vector2i) -> bool:
	return _active_chunks.has(coord)


func get_chunk_lod(coord: Vector2i) -> int:
	if not _active_chunks.has(coord):
		return -1
	var chunk: IslandChunk = _active_chunks[coord]
	return chunk.lod_level


func get_active_landmarks() -> Array[Dictionary]:
	var all_landmarks: Array[Dictionary] = []
	for coord_key in _active_chunks.keys():
		var chunk: IslandChunk = _active_chunks[coord_key]
		for feat in chunk.landmarks_meta:
			all_landmarks.append(feat)
	return all_landmarks


func get_total_scattered_prop_counts() -> Dictionary:
	var pines: int = 0
	var boulders: int = 0
	var shrubs: int = 0
	var beacons: int = 0
	for coord_key in _active_chunks.keys():
		var chunk: IslandChunk = _active_chunks[coord_key]
		if chunk.pines_mm != null and chunk.pines_mm.multimesh != null:
			pines += chunk.pines_mm.multimesh.instance_count
		if chunk.boulders_mm != null and chunk.boulders_mm.multimesh != null:
			boulders += chunk.boulders_mm.multimesh.instance_count
		if chunk.shrubs_mm != null and chunk.shrubs_mm.multimesh != null:
			shrubs += chunk.shrubs_mm.multimesh.instance_count
		if chunk.beacons_mm != null and chunk.beacons_mm.multimesh != null:
			beacons += chunk.beacons_mm.multimesh.instance_count
	return {
		"pines": pines,
		"boulders": boulders,
		"shrubs": shrubs,
		"beacons": beacons,
	}


func _wait_and_clear_async_pipeline() -> void:
	_generation_epoch += 1
	for job in _inflight_jobs:
		if job.task_id >= 0:
			WorkerThreadPool.wait_for_task_completion(job.task_id)
	_inflight_jobs.clear()
	_inflight_coords.clear()
	_ready_commits.clear()


func _refresh_spawn() -> void:
	var fallback := Transform3D(Basis.IDENTITY, Vector3(0.0, config.sea_level_m + config.launch_altitude_m, 0.0))
	var spawn_info: Dictionary = topography_sampler.find_scenic_spawn(fallback, config.launch_airspeed_mps)
	_spawn_transform = spawn_info.get("transform", fallback)
	_spawn_velocity = spawn_info.get("velocity", Vector3(0.0, 0.0, -config.launch_airspeed_mps))


func _apply_topography_rebuild() -> void:
	if not _is_loaded:
		return
	_wait_and_clear_async_pipeline()
	topography_sampler.configure(config, _active_seed)
	if scatter_generator != null:
		scatter_generator.configure(config, _active_seed)
	_sync_shader_uniforms()
	_rebuild_all_active_chunks()


func _rebuild_all_active_chunks() -> void:
	_wait_and_clear_async_pipeline()
	_pending_coords.clear()
	_pending_set.clear()
	for coord_key in _active_chunks.keys():
		var coord: Vector2i = coord_key
		var chunk: IslandChunk = _active_chunks[coord]
		chunk.lod_level = -1
	_schedule_ring_chunks(_viewer_chunk)
	flush_pending_streaming()


func _compute_topo_signature() -> String:
	if config == null:
		return ""
	return "%.1f|%.3f|%.1f|%.2f|%.3f|%.2f|%.2f|%.3f|%.2f|%.1f|%.1f|%.2f|%.2f|%.2f|%.2f|%.2f|%.2f|%.1f|%.2f|%.2f|%.2f|%s|%.1f|%d|%d|%d|%d|%d|%d" % [
		config.island_scale_m,
		config.land_coverage,
		config.peak_relief_m,
		config.gradient_damping,
		config.ridge_roundness,
		config.coastal_cliff_steepness,
		config.terrace_strength,
		config.fjord_channel_width,
		config.sea_stack_density,
		config.sea_stack_max_height_m,
		config.sea_stack_cell_size_m,
		config.sea_arch_density,
		config.sea_cave_density,
		config.cove_village_density,
		config.cliff_compound_density,
		config.hilltop_chapel_density,
		config.pine_density,
		config.treeline_m,
		config.boulder_density,
		config.shrub_density,
		config.channel_beacon_density,
		str(config.prop_collision_enabled),
		config.chunk_size_m,
		config.lod0_radius_chunks,
		config.lod1_radius_chunks,
		config.lod2_radius_chunks,
		config.lod0_subdivisions,
		config.lod1_subdivisions,
		config.lod2_subdivisions,
	]


func _init_materials() -> void:
	var land_shader: Shader = load(LAND_SHADER_PATH) as Shader
	_land_shader_mat = ShaderMaterial.new()
	_land_shader_mat.shader = land_shader

	var ocean_shader: Shader = load(OCEAN_SHADER_PATH) as Shader
	_ocean_shader_mat = ShaderMaterial.new()
	_ocean_shader_mat.shader = ocean_shader

	var prop_shader: Shader = load(PROP_SHADER_PATH) as Shader
	_prop_shader_mat = ShaderMaterial.new()
	_prop_shader_mat.shader = prop_shader

	_sync_shader_uniforms()


func _sync_shader_uniforms() -> void:
	if _land_shader_mat != null:
		_land_shader_mat.set_shader_parameter("sea_level_m", config.sea_level_m)
		_land_shader_mat.set_shader_parameter("snowline_m", config.snowline_m)
		_land_shader_mat.set_shader_parameter("cel_bands", config.cel_bands)
		_land_shader_mat.set_shader_parameter("facet_contrast", config.facet_contrast)
		_land_shader_mat.set_shader_parameter("contour_line_strength", config.contour_line_strength)

	if _ocean_shader_mat != null:
		_ocean_shader_mat.set_shader_parameter("sea_level_m", config.sea_level_m)
		_ocean_shader_mat.set_shader_parameter("cel_bands", config.cel_bands)
		_ocean_shader_mat.set_shader_parameter("facet_contrast", config.facet_contrast * 0.9)

	if _prop_shader_mat != null:
		_prop_shader_mat.set_shader_parameter("cel_bands", config.cel_bands)


func _world_to_chunk_coord(pos: Vector3) -> Vector2i:
	var cs: float = maxf(config.chunk_size_m, 120.0)
	return Vector2i(int(roundf(pos.x / cs)), int(roundf(pos.z / cs)))


func _should_shift_viewer_chunk(pos: Vector3) -> bool:
	var cs: float = maxf(config.chunk_size_m, 120.0)
	var cur_center_x: float = float(_viewer_chunk.x) * cs
	var cur_center_z: float = float(_viewer_chunk.y) * cs
	var threshold: float = cs * 0.5 + CHUNK_SWITCH_HYSTERESIS_M
	return absf(pos.x - cur_center_x) > threshold or absf(pos.z - cur_center_z) > threshold


func _desired_lod_for_ring(chebyshev_dist: int) -> int:
	var r0: int = maxi(config.lod0_radius_chunks, 1)
	var r1: int = maxi(config.lod1_radius_chunks, r0 + 1)
	var r2: int = maxi(config.lod2_radius_chunks, r1 + 1)
	if chebyshev_dist <= r0:
		return 0
	if chebyshev_dist <= r1:
		return 1
	if chebyshev_dist <= r2:
		return 2
	return -1


func _schedule_ring_chunks(center: Vector2i) -> void:
	var r0: int = maxi(config.lod0_radius_chunks, 1)
	var r1: int = maxi(config.lod1_radius_chunks, r0 + 1)
	var max_r: int = maxi(config.lod2_radius_chunks, r1 + 1)
	# +1 chunk eviction hysteresis prevents border thrashing when orbiting near chunk lines
	var evict_r: int = max_r + 1

	var to_release: Array[Vector2i] = []
	for existing_key in _active_chunks.keys():
		var coord: Vector2i = existing_key
		var dist: int = maxi(absi(coord.x - center.x), absi(coord.y - center.y))
		if dist > evict_r:
			to_release.append(coord)

	for coord in to_release:
		var chunk: IslandChunk = _active_chunks[coord]
		_active_chunks.erase(coord)
		_deactivate_chunk_to_pool(chunk)

	# Rebuild priority queue strictly from inner LOD 0 rings outward to LOD 2 horizon
	_pending_coords.clear()
	_pending_set.clear()

	for ring in range(0, max_r + 1):
		var target_lod: int = _desired_lod_for_ring(ring)
		if ring == 0:
			_enqueue_if_needed(center, target_lod)
			continue

		for dx in range(-ring, ring + 1):
			_enqueue_if_needed(Vector2i(center.x + dx, center.y - ring), target_lod)
			_enqueue_if_needed(Vector2i(center.x + dx, center.y + ring), target_lod)
		for dz in range(-ring + 1, ring):
			_enqueue_if_needed(Vector2i(center.x - ring, center.y + dz), target_lod)
			_enqueue_if_needed(Vector2i(center.x + ring, center.y + dz), target_lod)


func _enqueue_if_needed(coord: Vector2i, target_lod: int) -> void:
	if target_lod < 0:
		return
	if _active_chunks.has(coord):
		var existing: IslandChunk = _active_chunks[coord]
		if existing.lod_level == target_lod:
			return
	if _inflight_coords.has(coord) and int(_inflight_coords[coord]) == target_lod:
		return
	_pending_coords.append(coord)
	_pending_set[coord] = target_lod


func _pump_async_streaming(commit_budget: int) -> void:
	# 1. Reap completed background worker jobs without stalling main thread
	var still_running: Array[ChunkBuildJob] = []
	for job in _inflight_jobs:
		if WorkerThreadPool.is_task_completed(job.task_id):
			WorkerThreadPool.wait_for_task_completion(job.task_id)
			_inflight_coords.erase(job.coord)
			if job.epoch == _generation_epoch:
				_ready_commits.append(job)
		else:
			still_running.append(job)
	_inflight_jobs = still_running

	# 2. Keep WorkerThreadPool fed up to MAX_CONCURRENT_WORKER_JOBS
	var slots_avail: int = MAX_CONCURRENT_WORKER_JOBS - _inflight_jobs.size()
	if slots_avail > 0 and not _pending_coords.is_empty():
		_dispatch_worker_jobs(slots_avail)

	# 3. Commit at most commit_budget finished chunks onto SceneTree this frame (< 0.3ms)
	if not _ready_commits.is_empty():
		_commit_ready_jobs(commit_budget)


func _dispatch_worker_jobs(max_to_start: int) -> void:
	var started: int = 0
	var cs: float = maxf(config.chunk_size_m, 120.0)

	while started < max_to_start and not _pending_coords.is_empty():
		var coord: Vector2i = _pending_coords.pop_front()
		if not _pending_set.has(coord):
			continue
		var target_lod: int = int(_pending_set[coord])
		_pending_set.erase(coord)

		var dist: int = maxi(absi(coord.x - _viewer_chunk.x), absi(coord.y - _viewer_chunk.y))
		var latest_lod: int = _desired_lod_for_ring(dist)
		if latest_lod < 0:
			continue
		target_lod = latest_lod

		if _active_chunks.has(coord):
			var cur: IslandChunk = _active_chunks[coord]
			if cur.lod_level == target_lod:
				continue
		if _inflight_coords.has(coord) and int(_inflight_coords[coord]) == target_lod:
			continue

		var subdiv: int = config.lod2_subdivisions
		if target_lod == 0:
			subdiv = config.lod0_subdivisions
		elif target_lod == 1:
			subdiv = config.lod1_subdivisions
		subdiv = maxi(subdiv, 4)

		var job := ChunkBuildJob.new()
		job.epoch = _generation_epoch
		job.coord = coord
		job.lod_level = target_lod
		job.center_x = float(coord.x) * cs
		job.center_z = float(coord.y) * cs
		job.chunk_size = cs
		job.subdiv = subdiv
		job.want_collider = config.generate_collider and target_lod == 0
		job.sea_level_m = config.sea_level_m
		job.spawn_origin = _spawn_transform.origin
		job.sampler_ref = topography_sampler
		job.scatter_ref = scatter_generator

		var is_high_prio: bool = (target_lod == 0)
		job.task_id = WorkerThreadPool.add_task(_execute_chunk_build_job.bind(job), is_high_prio, "ArchipelagoChunkBuild")
		_inflight_jobs.append(job)
		_inflight_coords[coord] = target_lod
		started += 1


func _execute_chunk_build_job(job: ChunkBuildJob) -> void:
	# Runs 100% on background WorkerThreadPool thread: pure math & Packed*Array buffers only (zero Server RIDs!)
	var mesh_data: Dictionary = _generate_chunk_geometry_static(
		job.center_x,
		job.center_z,
		job.chunk_size,
		job.subdiv,
		job.want_collider,
		job.sea_level_m,
		job.sampler_ref
	)
	job.terrain_arrays = mesh_data["arrays"]

	var faces := PackedVector3Array()
	if job.want_collider and mesh_data.has("collision_faces"):
		faces = mesh_data["collision_faces"]

	# Build 3D Sea Arch & Cave Vault vertex arrays on background thread
	if job.lod_level <= 1 and job.sampler_ref != null:
		var features: Array[Dictionary] = job.sampler_ref.get_features_for_chunk(
			job.coord.x, job.coord.y, job.chunk_size
		)
		for feat in features:
			var geom: Dictionary = job.sampler_ref.build_feature_geometry(feat, job.want_collider)
			if not geom.has("arrays"):
				continue
			var pos_xz: Vector2 = feat["pos_xz"]
			var local_offset := Vector3(pos_xz.x - job.center_x, 0.0, pos_xz.y - job.center_z)
			job.landmark_items.append({
				"feat": feat,
				"arrays": geom["arrays"],
				"local_offset": local_offset,
				"use_prop_shader": bool(geom.get("use_prop_shader", false)),
			})
			if job.want_collider and geom.has("collision_faces"):
				var lm_faces: PackedVector3Array = geom["collision_faces"]
				var base_idx: int = faces.size()
				faces.resize(base_idx + lm_faces.size())
				for fi in range(lm_faces.size()):
					faces[base_idx + fi] = lm_faces[fi] + local_offset

	# Build MultiMesh scatter packed float buffers on background thread reusing pre-sampled height pad
	if job.lod_level <= 1 and job.scatter_ref != null and job.sampler_ref != null:
		var scatter_pad: PackedFloat32Array = mesh_data["scatter_pad"]
		var pad_n: int = int(mesh_data["pad_n"])
		var pad_step: float = float(mesh_data["pad_step"])
		job.scatter_data = job.scatter_ref.generate_chunk_scatter(
			job.center_x,
			job.center_z,
			job.chunk_size,
			job.lod_level,
			job.want_collider,
			job.spawn_origin,
			job.sampler_ref,
			scatter_pad,
			pad_n,
			pad_step
		)
		if job.want_collider and job.scatter_data.has("collision_faces"):
			var prop_faces: PackedVector3Array = job.scatter_data["collision_faces"]
			if not prop_faces.is_empty():
				var base_p: int = faces.size()
				faces.resize(base_p + prop_faces.size())
				for pi in range(prop_faces.size()):
					faces[base_p + pi] = prop_faces[pi]

	job.combined_faces = faces


func _commit_ready_jobs(budget: int) -> void:
	var committed: int = 0
	while committed < budget and not _ready_commits.is_empty():
		var job: ChunkBuildJob = _ready_commits.pop_front()
		if job.epoch != _generation_epoch:
			continue

		var dist: int = maxi(absi(job.coord.x - _viewer_chunk.x), absi(job.coord.y - _viewer_chunk.y))
		var desired_lod: int = _desired_lod_for_ring(dist)
		if desired_lod < 0:
			continue

		var chunk: IslandChunk
		if _active_chunks.has(job.coord):
			chunk = _active_chunks[job.coord]
		else:
			chunk = _acquire_chunk_slot()
			_active_chunks[job.coord] = chunk

		chunk.coord = job.coord
		chunk.lod_level = job.lod_level
		chunk.root.name = "Chunk_%d_%d_L%d" % [job.coord.x, job.coord.y, job.lod_level]
		chunk.root.position = Vector3(job.center_x, 0.0, job.center_z)

		var terrain_mesh := ArrayMesh.new()
		terrain_mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, job.terrain_arrays)
		chunk.mesh_instance.mesh = terrain_mesh
		chunk.mesh_instance.cast_shadow = (
			GeometryInstance3D.SHADOW_CASTING_SETTING_ON
			if job.lod_level <= 1
			else GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		)

		_clear_chunk_landmarks(chunk)
		for item in job.landmark_items:
			var lm_mesh := ArrayMesh.new()
			lm_mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, item["arrays"])
			var mi := MeshInstance3D.new()
			mi.mesh = lm_mesh
			mi.position = item["local_offset"]
			mi.material_override = _prop_shader_mat if bool(item.get("use_prop_shader", false)) else _land_shader_mat
			mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_ON
			chunk.landmarks_root.add_child(mi)
			chunk.landmarks_meta.append(item["feat"])

		if job.lod_level <= 1 and not job.scatter_data.is_empty():
			var shadow_mode: GeometryInstance3D.ShadowCastingSetting = (
				GeometryInstance3D.SHADOW_CASTING_SETTING_ON
				if job.lod_level == 0
				else GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
			)
			_apply_packed_multimesh(
				chunk.pines_mm,
				int(job.scatter_data.get("pines_count", 0)),
				job.scatter_data.get("pines_buf", PackedFloat32Array()),
				shadow_mode
			)
			_apply_packed_multimesh(
				chunk.boulders_mm,
				int(job.scatter_data.get("boulders_count", 0)),
				job.scatter_data.get("boulders_buf", PackedFloat32Array()),
				shadow_mode
			)
			_apply_packed_multimesh(
				chunk.shrubs_mm,
				int(job.scatter_data.get("shrubs_count", 0)),
				job.scatter_data.get("shrubs_buf", PackedFloat32Array()),
				GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
			)
			_apply_packed_multimesh(
				chunk.beacons_mm,
				int(job.scatter_data.get("beacons_count", 0)),
				job.scatter_data.get("beacons_buf", PackedFloat32Array()),
				GeometryInstance3D.SHADOW_CASTING_SETTING_ON
			)
		else:
			_clear_chunk_scatter(chunk)

		if job.want_collider and not job.combined_faces.is_empty():
			var shape := ConcavePolygonShape3D.new()
			shape.backface_collision = false
			shape.set_faces(job.combined_faces)
			chunk.collision_shape.shape = shape
			chunk.collision_shape.disabled = false
			chunk.static_body.collision_layer = config.collision_layer
			if chunk.static_body.is_inside_tree():
				chunk.static_body.force_update_transform()
		else:
			chunk.collision_shape.shape = null
			chunk.collision_shape.disabled = true

		_stream_rebuild_count += 1
		committed += 1
		# A collider BVH upload counts against budget so we never upload two heavy LOD0 colliders in 1 frame
		if job.want_collider:
			break


func _apply_packed_multimesh(
	mmi: MultiMeshInstance3D,
	count: int,
	packed_buf: PackedFloat32Array,
	shadow_mode: GeometryInstance3D.ShadowCastingSetting
) -> void:
	if mmi == null or mmi.multimesh == null:
		return
	mmi.multimesh.instance_count = count
	if count <= 0:
		mmi.visible = false
		return
	mmi.cast_shadow = shadow_mode
	mmi.multimesh.buffer = packed_buf
	mmi.visible = true


func _acquire_chunk_slot() -> IslandChunk:
	if not _chunk_pool.is_empty():
		var pooled: IslandChunk = _chunk_pool.pop_back()
		pooled.root.visible = true
		return pooled

	var chunk := IslandChunk.new()
	chunk.root = Node3D.new()
	_chunks_root.add_child(chunk.root)

	chunk.mesh_instance = MeshInstance3D.new()
	chunk.mesh_instance.name = "IslandMesh"
	chunk.mesh_instance.material_override = _land_shader_mat
	chunk.mesh_instance.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_ON
	chunk.root.add_child(chunk.mesh_instance)

	chunk.static_body = StaticBody3D.new()
	chunk.static_body.name = "IslandStaticBody"
	chunk.static_body.collision_layer = config.collision_layer
	chunk.static_body.collision_mask = 0
	chunk.collision_shape = CollisionShape3D.new()
	chunk.collision_shape.name = "IslandCollisionShape"
	chunk.static_body.add_child(chunk.collision_shape)
	chunk.root.add_child(chunk.static_body)

	chunk.landmarks_root = Node3D.new()
	chunk.landmarks_root.name = "ChunkLandmarks3D"
	chunk.root.add_child(chunk.landmarks_root)

	chunk.pines_mm = _create_multimesh_layer("PinesMultiMesh", scatter_generator.get_pine_mesh(), true)
	chunk.root.add_child(chunk.pines_mm)

	chunk.boulders_mm = _create_multimesh_layer("BouldersMultiMesh", scatter_generator.get_boulder_mesh(), true)
	chunk.root.add_child(chunk.boulders_mm)

	chunk.shrubs_mm = _create_multimesh_layer("ShrubsMultiMesh", scatter_generator.get_shrub_mesh(), false)
	chunk.root.add_child(chunk.shrubs_mm)

	chunk.beacons_mm = _create_multimesh_layer("BeaconsMultiMesh", scatter_generator.get_beacon_mesh(), true)
	chunk.root.add_child(chunk.beacons_mm)

	return chunk


func _create_multimesh_layer(node_name: String, proto_mesh: ArrayMesh, cast_shadows: bool) -> MultiMeshInstance3D:
	var mmi := MultiMeshInstance3D.new()
	mmi.name = node_name
	mmi.material_override = _prop_shader_mat
	mmi.cast_shadow = (
		GeometryInstance3D.SHADOW_CASTING_SETTING_ON
		if cast_shadows
		else GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	)
	var mm := MultiMesh.new()
	mm.transform_format = MultiMesh.TRANSFORM_3D
	mm.use_custom_data = true
	mm.mesh = proto_mesh
	mm.instance_count = 0
	mmi.multimesh = mm
	return mmi


func _deactivate_chunk_to_pool(chunk: IslandChunk) -> void:
	chunk.coord = Vector2i(999999, 999999)
	chunk.lod_level = -1
	chunk.mesh_instance.mesh = null
	if chunk.collision_shape != null:
		chunk.collision_shape.shape = null
		chunk.collision_shape.disabled = true
	_clear_chunk_landmarks(chunk)
	_clear_chunk_scatter(chunk)
	chunk.root.visible = false
	_chunk_pool.append(chunk)


func _clear_chunk_landmarks(chunk: IslandChunk) -> void:
	chunk.landmarks_meta.clear()
	if chunk.landmarks_root != null:
		for child in chunk.landmarks_root.get_children():
			chunk.landmarks_root.remove_child(child)
			child.free()


func _clear_chunk_scatter(chunk: IslandChunk) -> void:
	for mmi in [chunk.pines_mm, chunk.boulders_mm, chunk.shrubs_mm, chunk.beacons_mm]:
		if mmi != null and mmi.multimesh != null:
			mmi.multimesh.instance_count = 0
			mmi.visible = false


static func _generate_chunk_geometry_static(
	center_x: float,
	center_z: float,
	chunk_size: float,
	subdiv: int,
	build_collision_faces: bool,
	sea_level_m: float,
	sampler: ITopographySampler
) -> Dictionary:
	var half_s: float = chunk_size * 0.5
	var step: float = chunk_size / float(subdiv)
	var verts_n: int = subdiv + 1
	var pad_n: int = verts_n + 2

	var h_pad := PackedFloat32Array()
	h_pad.resize(pad_n * pad_n)
	var min_x: float = center_x - half_s
	var min_z: float = center_z - half_s

	var p_idx: int = 0
	for pz in range(pad_n):
		var wz: float = min_z + float(pz - 1) * step
		for px in range(pad_n):
			var wx: float = min_x + float(px - 1) * step
			h_pad[p_idx] = sampler.sample_raw_elevation_xz(wx, wz)
			p_idx += 1

	# Build cave-roof-aware scatter pad only if a 3D sea cave actually overlaps this chunk (~7% of chunks)
	var scatter_pad: PackedFloat32Array = h_pad
	var arch_topo := sampler as ArchipelagoTopographySampler
	if arch_topo != null and arch_topo.get_feature_generator().has_cave_overlapping_chunk(center_x, center_z, chunk_size, arch_topo):
		scatter_pad = PackedFloat32Array()
		scatter_pad.resize(pad_n * pad_n)
		var sp_idx: int = 0
		for pz in range(pad_n):
			var wz: float = min_z + float(pz - 1) * step
			for px in range(pad_n):
				var wx: float = min_x + float(px - 1) * step
				scatter_pad[sp_idx] = arch_topo.get_feature_generator().sample_roof_or_ground_for_scatter(
					wx, wz, h_pad[sp_idx], sea_level_m, arch_topo
				)
				sp_idx += 1

	var top_vert_count: int = verts_n * verts_n
	var skirt_vert_count: int = verts_n * 4
	var total_verts: int = top_vert_count + skirt_vert_count

	var vertices := PackedVector3Array()
	var normals := PackedVector3Array()
	var colors := PackedColorArray()
	vertices.resize(total_verts)
	normals.resize(total_verts)
	colors.resize(total_verts)

	var inv_2step: float = 1.0 / (2.0 * step)
	var v_idx: int = 0
	for gz in range(verts_n):
		var lx: float = 0.0
		var lz: float = -half_s if gz == 0 else (half_s if gz == subdiv else -half_s + float(gz) * step)
		var wz: float = center_z + lz
		var pad_row: int = (gz + 1) * pad_n
		for gx in range(verts_n):
			lx = -half_s if gx == 0 else (half_s if gx == subdiv else -half_s + float(gx) * step)
			var wx: float = center_x + lx
			var c_pad: int = pad_row + (gx + 1)
			var h_c: float = h_pad[c_pad]
			var h_l: float = h_pad[c_pad - 1]
			var h_r: float = h_pad[c_pad + 1]
			var h_d: float = h_pad[c_pad - pad_n]
			var h_u: float = h_pad[c_pad + pad_n]

			var dh_dx: float = (h_r - h_l) * inv_2step
			var dh_dz: float = (h_u - h_d) * inv_2step
			var nrm: Vector3 = Vector3(-dh_dx, 1.0, -dh_dz).normalized()

			var laplacian: float = h_c - 0.25 * (h_l + h_r + h_d + h_u)
			var cavity01: float = clampf(0.5 + laplacian / maxf(step * 0.45, 1.0), 0.0, 1.0)
			# Gate Voronoi stack-mask check to steep coastal faces only (skips ~88% of vertices)
			var stack_mask: float = 0.0
			if h_c > sea_level_m - 2.0 and h_c < sea_level_m + 175.0 and nrm.y < 0.84:
				stack_mask = sampler.sample_stack_mask_xz(wx, wz)

			vertices[v_idx] = Vector3(lx, h_c, lz)
			normals[v_idx] = nrm
			colors[v_idx] = Color(1.0 - nrm.y, stack_mask, cavity01, 1.0)
			v_idx += 1

	var top_tri_indices: int = subdiv * subdiv * 6
	var skirt_tri_indices: int = subdiv * 4 * 6
	var indices := PackedInt32Array()
	indices.resize(top_tri_indices + skirt_tri_indices)

	var t_idx: int = 0
	for gz in range(subdiv):
		var row_a: int = gz * verts_n
		var row_b: int = (gz + 1) * verts_n
		for gx in range(subdiv):
			var i00: int = row_a + gx
			var i10: int = i00 + 1
			var i01: int = row_b + gx
			var i11: int = i01 + 1

			indices[t_idx] = i00
			indices[t_idx + 1] = i10
			indices[t_idx + 2] = i01
			indices[t_idx + 3] = i10
			indices[t_idx + 4] = i11
			indices[t_idx + 5] = i01
			t_idx += 6

	var collision_faces := PackedVector3Array()
	if build_collision_faces:
		collision_faces.resize(top_tri_indices)
		for ci in range(top_tri_indices):
			collision_faces[ci] = vertices[indices[ci]]

	var s_vert_base: int = top_vert_count
	for i in range(verts_n):
		var top_i: int = i
		vertices[s_vert_base + i] = vertices[top_i] - Vector3(0.0, SKIRT_DEPTH_M, 0.0)
		normals[s_vert_base + i] = normals[top_i]
		colors[s_vert_base + i] = colors[top_i]
	for i in range(subdiv):
		t_idx = _append_skirt_quad_static(indices, t_idx, i, i + 1, s_vert_base + i, s_vert_base + i + 1, true)
	s_vert_base += verts_n

	var south_row: int = subdiv * verts_n
	for i in range(verts_n):
		var top_i: int = south_row + i
		vertices[s_vert_base + i] = vertices[top_i] - Vector3(0.0, SKIRT_DEPTH_M, 0.0)
		normals[s_vert_base + i] = normals[top_i]
		colors[s_vert_base + i] = colors[top_i]
	for i in range(subdiv):
		t_idx = _append_skirt_quad_static(indices, t_idx, south_row + i, south_row + i + 1, s_vert_base + i, s_vert_base + i + 1, false)
	s_vert_base += verts_n

	for i in range(verts_n):
		var top_i: int = i * verts_n
		vertices[s_vert_base + i] = vertices[top_i] - Vector3(0.0, SKIRT_DEPTH_M, 0.0)
		normals[s_vert_base + i] = normals[top_i]
		colors[s_vert_base + i] = colors[top_i]
	for i in range(subdiv):
		t_idx = _append_skirt_quad_static(indices, t_idx, i * verts_n, (i + 1) * verts_n, s_vert_base + i, s_vert_base + i + 1, false)
	s_vert_base += verts_n

	for i in range(verts_n):
		var top_i: int = i * verts_n + subdiv
		vertices[s_vert_base + i] = vertices[top_i] - Vector3(0.0, SKIRT_DEPTH_M, 0.0)
		normals[s_vert_base + i] = normals[top_i]
		colors[s_vert_base + i] = colors[top_i]
	for i in range(subdiv):
		t_idx = _append_skirt_quad_static(indices, t_idx, i * verts_n + subdiv, (i + 1) * verts_n + subdiv, s_vert_base + i, s_vert_base + i + 1, true)

	var arrays := []
	arrays.resize(Mesh.ARRAY_MAX)
	arrays[Mesh.ARRAY_VERTEX] = vertices
	arrays[Mesh.ARRAY_NORMAL] = normals
	arrays[Mesh.ARRAY_COLOR] = colors
	arrays[Mesh.ARRAY_INDEX] = indices

	var result: Dictionary = {
		"arrays": arrays,
		"scatter_pad": scatter_pad,
		"pad_n": pad_n,
		"pad_step": step,
	}
	if build_collision_faces:
		result["collision_faces"] = collision_faces
	return result


static func _append_skirt_quad_static(
	indices: PackedInt32Array,
	t_idx: int,
	top_a: int,
	top_b: int,
	bot_a: int,
	bot_b: int,
	flip_winding: bool
) -> int:
	if flip_winding:
		indices[t_idx] = top_a
		indices[t_idx + 1] = bot_a
		indices[t_idx + 2] = top_b
		indices[t_idx + 3] = top_b
		indices[t_idx + 4] = bot_a
		indices[t_idx + 5] = bot_b
	else:
		indices[t_idx] = top_a
		indices[t_idx + 1] = top_b
		indices[t_idx + 2] = bot_a
		indices[t_idx + 3] = top_b
		indices[t_idx + 4] = bot_b
		indices[t_idx + 5] = bot_a
	return t_idx + 6


func _build_ocean_nodes() -> void:
	_ocean_root = Node3D.new()
	_ocean_root.name = "InfiniteStylizedOcean"
	_ocean_root.position = Vector3(0.0, config.sea_level_m, 0.0)
	add_child(_ocean_root)

	_ocean_mesh_instance = MeshInstance3D.new()
	_ocean_mesh_instance.name = "OceanMesh"
	_ocean_mesh_instance.mesh = _build_two_ring_ocean_mesh()
	_ocean_mesh_instance.material_override = _ocean_shader_mat
	_ocean_mesh_instance.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	_ocean_root.add_child(_ocean_mesh_instance)

	if config.generate_collider:
		_ocean_body = StaticBody3D.new()
		_ocean_body.name = "OceanSurfaceBody"
		_ocean_body.collision_layer = config.collision_layer
		_ocean_body.collision_mask = 0

		_ocean_col_shape = CollisionShape3D.new()
		_ocean_col_shape.name = "OceanBoxCollider"
		var sea_box := BoxShape3D.new()
		sea_box.size = Vector3(OCEAN_OUTER_HALF_M * 2.0, OCEAN_COLLIDER_THICKNESS_M, OCEAN_OUTER_HALF_M * 2.0)
		_ocean_col_shape.shape = sea_box
		_ocean_col_shape.position = Vector3(0.0, -OCEAN_COLLIDER_THICKNESS_M * 0.5, 0.0)
		_ocean_body.add_child(_ocean_col_shape)
		_ocean_root.add_child(_ocean_body)


func _sync_ocean_position(viewer_pos: Vector3) -> void:
	if _ocean_root == null:
		return
	var snapped_x: float = roundf(viewer_pos.x / OCEAN_SNAP_STEP_M) * OCEAN_SNAP_STEP_M
	var snapped_z: float = roundf(viewer_pos.z / OCEAN_SNAP_STEP_M) * OCEAN_SNAP_STEP_M
	_ocean_root.position = Vector3(snapped_x, config.sea_level_m, snapped_z)
	if _ocean_body != null and _ocean_body.is_inside_tree():
		_ocean_body.force_update_transform()


func _build_two_ring_ocean_mesh() -> ArrayMesh:
	var vertices := PackedVector3Array()
	var normals := PackedVector3Array()
	var indices := PackedInt32Array()

	var inner_cells: int = int(roundf((OCEAN_INNER_HALF_M * 2.0) / OCEAN_INNER_STEP_M))
	var inner_verts_n: int = inner_cells + 1
	for gz in range(inner_verts_n):
		var z: float = -OCEAN_INNER_HALF_M + float(gz) * OCEAN_INNER_STEP_M
		for gx in range(inner_verts_n):
			var x: float = -OCEAN_INNER_HALF_M + float(gx) * OCEAN_INNER_STEP_M
			vertices.append(Vector3(x, 0.0, z))
			normals.append(Vector3.UP)

	for gz in range(inner_cells):
		var ra: int = gz * inner_verts_n
		var rb: int = (gz + 1) * inner_verts_n
		for gx in range(inner_cells):
			var i00: int = ra + gx
			var i10: int = i00 + 1
			var i01: int = rb + gx
			var i11: int = i01 + 1
			indices.append(i00)
			indices.append(i10)
			indices.append(i01)
			indices.append(i10)
			indices.append(i11)
			indices.append(i01)

	var ring_coords: Array[float] = [
		-OCEAN_OUTER_HALF_M,
		-5120.0,
		-OCEAN_INNER_HALF_M,
		OCEAN_INNER_HALF_M,
		5120.0,
		OCEAN_OUTER_HALF_M,
	]
	var outer_base: int = vertices.size()
	var rn: int = ring_coords.size()
	for rz in range(rn):
		for rx in range(rn):
			vertices.append(Vector3(ring_coords[rx], 0.0, ring_coords[rz]))
			normals.append(Vector3.UP)

	for rz in range(rn - 1):
		for rx in range(rn - 1):
			if rx == 2 and rz == 2:
				continue
			var i00: int = outer_base + rz * rn + rx
			var i10: int = i00 + 1
			var i01: int = outer_base + (rz + 1) * rn + rx
			var i11: int = i01 + 1
			indices.append(i00)
			indices.append(i10)
			indices.append(i01)
			indices.append(i10)
			indices.append(i11)
			indices.append(i01)

	var arrays := []
	arrays.resize(Mesh.ARRAY_MAX)
	arrays[Mesh.ARRAY_VERTEX] = vertices
	arrays[Mesh.ARRAY_NORMAL] = normals
	arrays[Mesh.ARRAY_INDEX] = indices

	var mesh := ArrayMesh.new()
	mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arrays)
	return mesh
