class_name IInputSource
extends RefCounted
## Contract for all control input sources (RC TX, Gamepad, Demo Autopilot).


func get_source_id() -> StringName:
	return &"base_input"


func is_available() -> bool:
	return false


func poll(_dt: float) -> ControlCommand:
	push_error("IInputSource.poll() must be implemented by subclass.")
	return ControlCommand.new()
