class_name ITerrainProvider
extends Node3D
## Contract for hot-swappable terrain and world obstacle generators.


func get_provider_id() -> StringName:
	return &"base_terrain"


func load_world(_config: Resource) -> void:
	push_error("ITerrainProvider.load_world() must be implemented by subclass.")


func unload_world() -> void:
	push_error("ITerrainProvider.unload_world() must be implemented by subclass.")


func update_streaming(_viewer_pos: Vector3) -> void:
	pass


func set_difficulty_scale(_scale: float) -> void:
	pass


func notify_config_mutated() -> void:
	pass


func sample_height(_world_pos: Vector3) -> float:
	return 0.0


func sample_normal(_world_pos: Vector3) -> Vector3:
	return Vector3.UP


func sample_corridor_center_x(_world_z: float) -> float:
	return 0.0


func get_spawn_transform(fallback: Transform3D) -> Transform3D:
	return fallback


func get_spawn_velocity(fallback: Vector3) -> Vector3:
	return fallback


func get_root_node() -> Node3D:
	return self
