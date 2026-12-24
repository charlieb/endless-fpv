class_name ITopographySampler
extends RefCounted
## Pure stateless math contract for 2D world elevation and biome mask sampling (Rule C).
## Decouples chunk/LOD streaming from specific biome math (Archipelago vs. Alpine vs. Mesas).


func get_sampler_id() -> StringName:
	return &"base_topography"


func configure(_config: Resource, _active_seed: int) -> void:
	pass


func get_sea_level_m() -> float:
	return 0.0


func sample_raw_elevation_xz(_x: float, _z: float) -> float:
	return 0.0


func sample_base_continental_xz(x: float, z: float) -> float:
	return 0.25 if sample_raw_elevation_xz(x, z) > get_sea_level_m() else -0.25


func sample_surface_height_xz(x: float, z: float) -> float:
	return maxf(get_sea_level_m(), sample_raw_elevation_xz(x, z))


func sample_scatter_surface_xz(x: float, z: float) -> float:
	return sample_raw_elevation_xz(x, z)


func sample_stack_mask_xz(_x: float, _z: float) -> float:
	return 0.0


func get_features_for_chunk(_cx: int, _cz: int, _chunk_size_m: float) -> Array[Dictionary]:
	return []


func build_feature_geometry(_feat: Dictionary, _build_collision: bool) -> Dictionary:
	return {}


func find_scenic_spawn(fallback: Transform3D, launch_speed_mps: float) -> Dictionary:
	return {
		"transform": fallback,
		"velocity": -fallback.basis.z.normalized() * launch_speed_mps,
	}
