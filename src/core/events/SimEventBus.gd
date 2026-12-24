extends Node
## Global decoupled signal hub for cross-system notifications.

signal assist_position_changed(new_position: int, label: StringName)
signal lane_warning_triggered(severity: float, recommended_lane: StringName, clearance_m: float)
signal terrain_swapped(provider_id: StringName)
signal rendering_pipeline_swapped(pipeline_id: StringName)
signal input_source_changed(source_id: StringName)
signal aircraft_reset(transform: Transform3D)
signal run_finished(mode_id: StringName, stats: Dictionary)
