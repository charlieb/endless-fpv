class_name SkySurfConfig
extends Resource
## Configuration for the full-scale Alpine SkySurf Mountain, Hanging Meadow & Glacial Fjord terrain provider.

@export_group("Generative Seed")
@export var randomize_seed_on_load: bool = true
@export var world_seed: int = 0

@export_group("Watertight Graded-Density Manifold Mesh")
## Full panoramic mountain range dimensions in meters (graded from ~9m-14m core resolution out to horizon).
@export var vista_size_m: Vector2 = Vector2(15200.0, 16800.0)
@export_range(64, 384, 16) var manifold_subdivisions_x: int = 288
@export_range(80, 448, 16) var manifold_subdivisions_z: int = 352
## Scenery streaming corridor width (X) and active Z window in meters for 3D groves, chalets, & gendarmes.
@export var inner_corridor_size_m: Vector2 = Vector2(2400.0, 3000.0)
@export_range(3, 8, 1) var active_chunk_count: int = 6

@export_group("Summit -> Hanging Meadow -> Fjord Geomorphology")
@export_range(900.0, 2400.0, 20.0) var summit_altitude_m: float = 1420.0
@export_range(320.0, 900.0, 15.0) var meadow_altitude_m: float = 525.0
@export_range(40.0, 400.0, 10.0) var lake_level_m: float = 120.0
@export_range(2400.0, 6500.0, 100.0) var descent_run_length_m: float = 3450.0
@export_range(1200.0, 4200.0, 100.0) var lake_length_m: float = 2650.0
@export_range(400.0, 2400.0, 50.0) var lake_half_width_m: float = 780.0
@export_range(500.0, 2800.0, 50.0) var flanking_peak_relief_m: float = 1220.0
@export_range(450.0, 1600.0, 20.0) var snowline_altitude_m: float = 840.0
@export_range(250.0, 1100.0, 20.0) var treeline_altitude_m: float = 640.0
@export_range(10.0, 80.0, 2.0) var launch_agl_m: float = 20.0
@export_range(18.0, 45.0, 1.0) var launch_airspeed_mps: float = 28.0

@export_group("Physics & Alpine Scenery")
@export var generate_collider: bool = true
@export_flags_3d_physics var collision_layer: int = 1
@export var enable_scenery: bool = true
@export_range(0, 72, 2) var scenery_per_chunk: int = 36
@export_range(0.0, 3.0, 0.1) var obstacle_density_scale: float = 1.0
@export_range(40.0, 250.0, 10.0) var spawn_safe_zone_z_m: float = 95.0
