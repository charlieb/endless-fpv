class_name TerrainConfig
extends Resource
## Configuration parameters for procedural terrain geometry, endless -Z chunk streaming,
## deterministic 3D obstacles (arches, spires, ridge pylons), Jolt collision, and vertex shading.

@export_group("Dimensions & Streaming")
@export var terrain_size_m: Vector2 = Vector2(2400.0, 2400.0)
@export_range(16, 256, 8) var subdivisions: int = 112
@export_range(2, 8, 1) var active_chunk_count: int = 4
@export var world_seed: int = 1337

@export_group("Ridge & Valley Shaping")
@export_range(5.0, 150.0, 1.0) var amplitude_m: float = 42.0
@export_range(0.001, 0.05, 0.0005) var frequency: float = 0.0085
@export_range(40.0, 400.0, 5.0) var valley_half_width_m: float = 140.0
@export_range(0.0, 0.60, 0.02) var valley_floor_scale: float = 0.12

@export_group("Physics & 3D Obstacles")
@export var generate_collider: bool = true
@export_flags_3d_physics var collision_layer: int = 1
@export var enable_obstacles: bool = true
@export_range(0, 24, 1) var obstacles_per_chunk: int = 8
@export_range(0.0, 3.0, 0.1) var obstacle_density_scale: float = 1.0
@export_range(40.0, 300.0, 10.0) var spawn_safe_zone_z_m: float = 120.0

@export_group("Elevation & Slope Colors")
@export var valley_floor_color: Color = Color(0.18, 0.29, 0.17)
@export var mid_slope_color: Color = Color(0.28, 0.37, 0.23)
@export var steep_rock_color: Color = Color(0.35, 0.34, 0.32)
@export var high_ridge_color: Color = Color(0.64, 0.66, 0.68)
