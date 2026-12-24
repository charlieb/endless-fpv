class_name ArchipelagoConfig
extends Resource
## Tunable parameters for the infinite 2D Stylized Low-Poly Archipelago & Sea-Stack terrain provider.

@export_group("Seed & Launch")
@export var randomize_seed_on_load: bool = true
@export var world_seed: int = 7071
@export_range(-50.0, 100.0, 1.0) var sea_level_m: float = 0.0
@export_range(35.0, 260.0, 5.0) var launch_altitude_m: float = 95.0
@export_range(16.0, 45.0, 1.0) var launch_airspeed_mps: float = 26.0

@export_group("Island & Fjord Topography")
@export_range(700.0, 4200.0, 50.0) var island_scale_m: float = 1850.0
@export_range(0.20, 0.78, 0.02) var land_coverage: float = 0.47
@export_range(120.0, 750.0, 10.0) var peak_relief_m: float = 390.0
@export_range(0.0, 5.0, 0.1) var gradient_damping: float = 2.2
@export_range(0.004, 0.15, 0.004) var ridge_roundness: float = 0.038
@export_range(0.10, 0.95, 0.05) var coastal_cliff_steepness: float = 0.74
@export_range(0.0, 0.65, 0.05) var terrace_strength: float = 0.24
@export_range(0.08, 0.45, 0.02) var fjord_channel_width: float = 0.20

@export_group("Sea Stacks, Arches & Caves")
@export_range(0.0, 1.0, 0.05) var sea_stack_density: float = 0.58
@export_range(40.0, 280.0, 5.0) var sea_stack_max_height_m: float = 160.0
@export_range(120.0, 380.0, 10.0) var sea_stack_cell_size_m: float = 210.0
@export_range(0.0, 1.0, 0.05) var sea_arch_density: float = 0.60
@export_range(0.0, 1.0, 0.05) var sea_cave_density: float = 0.68

@export_group("WFC Villages, Lighthouses & Chapels")
@export_range(0.0, 1.0, 0.05) var cove_village_density: float = 0.65
@export_range(0.0, 1.0, 0.05) var cliff_compound_density: float = 0.60
@export_range(0.0, 1.0, 0.05) var hilltop_chapel_density: float = 0.58

@export_group("Ecological Scatter & Props")
@export_range(0.0, 1.5, 0.05) var pine_density: float = 0.72
@export_range(80.0, 320.0, 10.0) var treeline_m: float = 175.0
@export_range(0.0, 1.5, 0.05) var boulder_density: float = 0.65
@export_range(0.0, 1.5, 0.05) var shrub_density: float = 0.70
@export_range(0.0, 1.0, 0.05) var channel_beacon_density: float = 0.65
@export var prop_collision_enabled: bool = true

@export_group("2D LOD Streaming")
@export_range(320.0, 900.0, 40.0) var chunk_size_m: float = 560.0
@export_range(1, 4, 1) var lod0_radius_chunks: int = 2
@export_range(2, 6, 1) var lod1_radius_chunks: int = 4
@export_range(4, 11, 1) var lod2_radius_chunks: int = 7
@export_range(24, 64, 8) var lod0_subdivisions: int = 48
@export_range(8, 32, 4) var lod1_subdivisions: int = 16
@export_range(4, 16, 4) var lod2_subdivisions: int = 8
@export_range(2, 24, 1) var max_stream_rebuilds_per_frame: int = 8
@export var generate_collider: bool = true
@export var collision_layer: int = 1

@export_group("Stylized Low-Poly Shading")
@export_range(2.0, 6.0, 1.0) var cel_bands: float = 3.0
@export_range(0.0, 0.12, 0.005) var facet_contrast: float = 0.045
@export_range(0.0, 0.35, 0.02) var contour_line_strength: float = 0.15
@export_range(140.0, 500.0, 10.0) var snowline_m: float = 250.0
