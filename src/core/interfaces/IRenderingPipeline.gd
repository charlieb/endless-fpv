class_name IRenderingPipeline
extends Node
## Contract for hot-swappable FPV camera post-processing, lens, and environment pipelines.


func get_pipeline_id() -> StringName:
	return &"base_pipeline"


func apply_pipeline(_config: Resource, _camera: Camera3D) -> void:
	push_error("IRenderingPipeline.apply_pipeline() must be implemented by subclass.")


func teardown() -> void:
	push_error("IRenderingPipeline.teardown() must be implemented by subclass.")
