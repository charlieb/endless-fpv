class_name IAssistController
extends RefCounted
## Contract for 3-position flight assist & predictive lane-assist controllers.


func set_position(_pos_index: int) -> void:
	push_error("IAssistController.set_position() must be implemented by subclass.")


func get_position() -> int:
	return 0


func get_position_label() -> StringName:
	return &"ACRO"


func apply_params(_params: Resource) -> void:
	push_error("IAssistController.apply_params() must be implemented by subclass.")


func evaluate(
	_raw_cmd: ControlCommand,
	_state: FlightState,
	_lookahead: LookaheadReport,
	_dt: float
) -> ControlCommand:
	push_error("IAssistController.evaluate() must be implemented by subclass.")
	return ControlCommand.new()
