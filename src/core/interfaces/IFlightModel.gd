class_name IFlightModel
extends RefCounted
## Contract for all vehicle physics solvers (FixedWingFlightModel, future MultiRotorFlightModel).


func reset(_transform: Transform3D, _velocity: Vector3) -> void:
	push_error("IFlightModel.reset() must be implemented by subclass.")


func step(_cmd: ControlCommand, _env: EnvironmentSample, _dt: float) -> FlightOutput:
	push_error("IFlightModel.step() must be implemented by subclass.")
	return FlightOutput.new()


func get_telemetry() -> TelemetryPacket:
	push_error("IFlightModel.get_telemetry() must be implemented by subclass.")
	return TelemetryPacket.new()


func get_flight_state() -> FlightState:
	push_error("IFlightModel.get_flight_state() must be implemented by subclass.")
	return FlightState.new()


func apply_params(_params: Resource) -> void:
	push_error("IFlightModel.apply_params() must be implemented by subclass.")
