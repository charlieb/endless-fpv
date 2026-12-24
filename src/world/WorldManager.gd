class_name WorldManager
extends Node
## Owns and hot-swaps ITerrainProvider and IRenderingPipeline instances cleanly at runtime,
## and performs spatial/environment queries so flight solvers stay decoupled from SceneTree (Rule C & D).

var active_terrain: ITerrainProvider
var active_pipeline: IRenderingPipeline
var wind_velocity_mps: Vector3 = Vector3.ZERO


func swap_terrain(new_terrain: ITerrainProvider, config: Resource = null) -> void:
	if active_terrain != null and is_instance_valid(active_terrain):
		active_terrain.unload_world()
		if active_terrain.get_parent() == self:
			remove_child(active_terrain)
		active_terrain.queue_free()
		active_terrain = null

	active_terrain = new_terrain
	add_child(active_terrain)
	active_terrain.load_world(config)
	SimEventBus.terrain_swapped.emit(active_terrain.get_provider_id())


func swap_rendering_pipeline(new_pipeline: IRenderingPipeline, camera: Camera3D, config: Resource = null) -> void:
	if active_pipeline != null and is_instance_valid(active_pipeline):
		active_pipeline.teardown()
		if active_pipeline.get_parent() == self:
			remove_child(active_pipeline)
		active_pipeline.queue_free()
		active_pipeline = null

	active_pipeline = new_pipeline
	add_child(active_pipeline)
	active_pipeline.apply_pipeline(config, camera)
	SimEventBus.rendering_pipeline_swapped.emit(active_pipeline.get_pipeline_id())


func sample_ground_height(world_pos: Vector3) -> float:
	if active_terrain != null:
		return active_terrain.sample_height(world_pos)
	return 0.0


func sample_ground_normal(world_pos: Vector3) -> Vector3:
	if active_terrain != null:
		return active_terrain.sample_normal(world_pos)
	return Vector3.UP


func update_streaming(viewer_pos: Vector3) -> void:
	if active_terrain != null:
		active_terrain.update_streaming(viewer_pos)


func sample_corridor_center_x(world_z: float) -> float:
	if active_terrain != null:
		return active_terrain.sample_corridor_center_x(world_z)
	return 0.0


func regenerate_world(config: Resource = null) -> void:
	if active_terrain != null:
		active_terrain.load_world(config)
		SimEventBus.terrain_swapped.emit(active_terrain.get_provider_id())


func notify_terrain_config_mutated() -> void:
	if active_terrain != null:
		active_terrain.notify_config_mutated()


func get_terrain_spawn_transform(fallback: Transform3D) -> Transform3D:
	if active_terrain != null:
		return active_terrain.get_spawn_transform(fallback)
	return fallback


func get_terrain_spawn_velocity(fallback: Vector3) -> Vector3:
	if active_terrain != null:
		return active_terrain.get_spawn_velocity(fallback)
	return fallback


func sample_environment(
	from_pos: Vector3,
	predicted_to_pos: Vector3,
	space_state: PhysicsDirectSpaceState3D = null,
	exclude_rids: Array[RID] = []
) -> EnvironmentSample:
	var env := EnvironmentSample.new()
	env.wind_velocity_mps = wind_velocity_mps
	env.ground_height_m = sample_ground_height(predicted_to_pos)
	env.ground_normal = sample_ground_normal(predicted_to_pos)

	if space_state != null:
		# Sync ground height with exact Jolt trimesh surface immediately beneath the airframe
		var probe_from := Vector3(predicted_to_pos.x, predicted_to_pos.y + 1.2, predicted_to_pos.z)
		var probe_to := Vector3(predicted_to_pos.x, predicted_to_pos.y - 3.0, predicted_to_pos.z)
		var ground_probe := PhysicsRayQueryParameters3D.create(probe_from, probe_to)
		ground_probe.exclude = exclude_rids
		ground_probe.hit_back_faces = false
		ground_probe.hit_from_inside = false
		var g_hit: Dictionary = space_state.intersect_ray(ground_probe)
		if not g_hit.is_empty():
			var hit_nrm: Vector3 = g_hit["normal"]
			if hit_nrm.y > 0.45:
				var hit_pos: Vector3 = g_hit["position"]
				env.ground_height_m = maxf(env.ground_height_m, hit_pos.y)
				env.ground_normal = hit_nrm

		if not from_pos.is_equal_approx(predicted_to_pos):
			var query := PhysicsRayQueryParameters3D.create(from_pos, predicted_to_pos)
			query.exclude = exclude_rids
			query.hit_back_faces = false
			query.hit_from_inside = false
			var hit: Dictionary = space_state.intersect_ray(query)
			if not hit.is_empty():
				env.swept_hit_detected = true
				env.swept_hit_position = hit["position"]
				env.swept_hit_normal = hit["normal"]

	return env
