class_name TestSimMainContracts
extends RefCounted
## Headless contract verification for Rule A decoupling in SimMain, Acro FreeFlight boot, and aircraft_reset signal flow.

class MockCustomParams extends Resource:
	@export var custom_gain: float = 2.5


class MockCustomFlightModel extends IFlightModel:
	var applied_resource: Resource
	var step_count: int = 0
	var reset_count: int = 0
	var _state: FlightState = FlightState.new()

	func apply_params(params: Resource) -> void:
		applied_resource = params

	func reset(transform: Transform3D, velocity: Vector3) -> void:
		reset_count += 1
		_state = FlightState.new()
		_state.transform = transform
		_state.linear_velocity = velocity
		_state.airspeed_mps = velocity.length()

	func get_flight_state() -> FlightState:
		return _state

	func step(_cmd: ControlCommand, _env: EnvironmentSample, dt: float) -> FlightOutput:
		step_count += 1
		_state.transform.origin += _state.linear_velocity * dt
		var out := FlightOutput.new()
		out.next_transform = _state.transform
		out.next_linear_velocity = _state.linear_velocity
		return out

	func get_telemetry() -> TelemetryPacket:
		var pkt := TelemetryPacket.new()
		pkt.vehicle_type = &"mock_custom"
		pkt.airspeed_mps = _state.airspeed_mps
		pkt.altitude_msl_m = _state.transform.origin.y
		return pkt


func run() -> int:
	var passed: bool = true
	var runner: Node = HeadlessTestRunner.current_runner
	if runner == null:
		push_error("FAIL: HeadlessTestRunner context missing.")
		return 1

	# 1. Verify default MVP boot into Acro (Pos 0) FreeFlightMode + StandardFpvPipeline
	var sim := SimMain.new()
	runner.add_child(sim)

	if sim.active_mode == null or sim.active_mode.get_mode_id() != &"free_flight":
		push_error("FAIL: SimMain did not boot into FreeFlightMode.")
		passed = false

	if sim.assist_controller == null or sim.assist_controller.get_position() != 0:
		push_error("FAIL: SimMain did not default into Pos 0 (ACRO) pass-through.")
		passed = false

	if sim.world_manager == null or sim.world_manager.active_pipeline == null or sim.world_manager.active_pipeline.get_pipeline_id() != &"digital_hd_fpv":
		push_error("FAIL: SimMain did not initialize StandardFpvPipeline.")
		passed = false

	# Step physics and verify Acro position remains 0 (not overridden to Angle on frame 1)
	sim._physics_process(1.0 / 120.0)
	if sim.assist_controller.get_position() != 0:
		push_error("FAIL: Assist position drifted out of Pos 0 (ACRO) after physics step.")
		passed = false

	# 2. Verify Rule A: Swap in non-FixedWing IFlightModel + non-FixedWingParams Resource
	var mock_model := MockCustomFlightModel.new()
	var mock_params := MockCustomParams.new()
	sim.swap_flight_model(mock_model, mock_params)

	if mock_model.applied_resource != mock_params:
		push_error("FAIL: SimMain.swap_flight_model did not route generic Resource through apply_params().")
		passed = false

	for _i in range(12):
		sim._physics_process(1.0 / 60.0)

	if mock_model.step_count != 12:
		push_error("FAIL: Mock IFlightModel did not step through SimMain physics loop.")
		passed = false

	var hud_before_reset: Dictionary = sim.active_mode.get_hud_state()
	if float(hud_before_reset.get("elapsed_s", 0.0)) <= 0.0:
		push_error("FAIL: FreeFlightMode elapsed_s did not advance.")
		passed = false

	# 3. Verify clean reset via SimMain.reset_aircraft() & SimEventBus.aircraft_reset
	var reset_signal_state := {"count": 0}
	var on_reset := func(_t: Transform3D) -> void:
		reset_signal_state["count"] = int(reset_signal_state["count"]) + 1
	SimEventBus.aircraft_reset.connect(on_reset)

	sim.reset_aircraft()
	SimEventBus.aircraft_reset.disconnect(on_reset)

	if int(reset_signal_state["count"]) != 1:
		push_error("FAIL: SimEventBus.aircraft_reset was not emitted on reset_aircraft().")
		passed = false

	if not sim.aircraft_rig.global_transform.origin.is_equal_approx(sim.spawn_transform.origin):
		push_error("FAIL: Aircraft rig did not return to spawn_transform on reset.")
		passed = false

	var hud_after_reset: Dictionary = sim.active_mode.get_hud_state()
	if not is_zero_approx(float(hud_after_reset.get("elapsed_s", 1.0))):
		push_error("FAIL: FreeFlightMode did not reset elapsed_s upon SimEventBus.aircraft_reset.")
		passed = false

	# Cleanup scene nodes cleanly before exiting test
	if sim.active_mode != null:
		sim.active_mode.exit()
	runner.remove_child(sim)
	sim.free()

	return 0 if passed else 1
