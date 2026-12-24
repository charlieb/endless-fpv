class_name GlacialValleyConfig
extends Resource
## Configuration for the generative Swiss Alpine Glacial Valley terrain provider.

@export_group("Generative Seed & Streaming")
@export var randomize_seed_on_load: bool = true
@export var world_seed: int = 0
@export var terrain_size_m: Vector2 = Vector2(3200.0, 3600.0)
@export_range(32, 256, 8) var subdivisions_x: int = 128
@export_range(12, 96, 4) var chunk_subdivisions_z: int = 36
@export_range(3, 8, 1) var active_chunk_count: int = 5

@export_group("Glacial U-Trough & Peaks")
@export_range(80.0, 320.0, 5.0) var base_valley_half_width_m: float = 165.0
@export_range(120.0, 650.0, 10.0) var trough_wall_height_m: float = 195.0
@export_range(150.0, 750.0, 10.0) var peak_relief_m: float = 340.0
@export_range(80.0, 550.0, 10.0) var meander_amplitude_m: float = 280.0
@export_range(140.0, 420.0, 5.0) var snowline_altitude_m: float = 215.0

@export_group("Physics & Alpine Scenery")
@export var generate_collider: bool = true
@export_flags_3d_physics var collision_layer: int = 1
@export var enable_scenery: bool = true
@export_range(0, 40, 1) var scenery_per_chunk: int = 18
@export_range(0.0, 3.0, 0.1) var obstacle_density_scale: float = 1.0
@export_range(50.0, 300.0, 10.0) var spawn_safe_zone_z_m: float = 130.0

@export_group("Swiss Terrestrial Palette")
@export var glacial_river_color: Color = Color(0.18, 0.56, 0.66)
@export var gravel_bank_color: Color = Color(0.50, 0.51, 0.49)
@export var meadow_color: Color = Color(0.20, 0.39, 0.14)
@export var conifer_belt_color: Color = Color(0.10, 0.24, 0.11)
@export var granite_cliff_color: Color = Color(0.34, 0.35, 0.38)
@export var dark_wet_rock_color: Color = Color(0.21, 0.22, 0.25)
@export var alpine_snow_color: Color = Color(0.93, 0.96, 0.99)
