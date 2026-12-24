class_name TestPresetsAndTuning
extends RefCounted
## Headless verification for Task 1.4/1.5: RuntimeTunerPanel introspection, .tres preset round-trip, and FpvOsd states.

const TEST_PRESET_PATH: String = "user://presets/test_mvp_wing.tres"


class MockFlightModel extends IFlightModel:
	var apply_calls: int = 0
	var last_applied: Resource = null

	func apply_params(params: Resource) -> void:
		apply_calls += 1
		last_applied = params


func run() -> int:
	var passed: bool = true
	var runner: Node = HeadlessTestRunner.current_runner
	if runner == null:
		push_error("FAIL: HeadlessTestRunner context missing.")
		return 1

	# 1. Verify RuntimeTunerPanel dynamically generates controls from generic Resources
	var wing_res: Resource = (load("res://data/aircraft/default_wing.tres") as Resource).duplicate(true)
	var assist_res: Resource = (load("res://data/assist_profiles/default_assist.tres") as Resource).duplicate(true)
	var gp_res: Resource = (load("res://data/input_maps/default_gamepad.tres") as Resource).duplicate(true)
	if wing_res == null or assist_res == null or gp_res == null:
		push_error("FAIL: Could not load default .tres presets for RuntimeTunerPanel test.")
		return 1

	var mock_model := MockFlightModel.new()
	var tuner := RuntimeTunerPanel.new()
	runner.add_child(tuner)
	tuner.bind_params(wing_res, assist_res, mock_model, null, null, gp_res)

	if tuner.get_control_count() < 15:
		push_error("FAIL: RuntimeTunerPanel generated too few dynamic controls (%d)." % tuner.get_control_count())
		passed = false

	# 2. Verify mutating a parameter, saving to user://presets/*.tres, and loading back calls apply_params()
	var original_thrust: float = float(wing_res.get("max_thrust_n"))
	var mutated_thrust: float = original_thrust + 7.25
	wing_res.set("max_thrust_n", mutated_thrust)

	var save_err: Error = tuner.save_aircraft_preset(TEST_PRESET_PATH)
	if save_err != OK:
		push_error("FAIL: RuntimeTunerPanel.save_aircraft_preset() returned error %d." % save_err)
		passed = false

	# Reset in-memory value before loading back to ensure we actually read from disk
	wing_res.set("max_thrust_n", original_thrust)
	var calls_before_load: int = mock_model.apply_calls
	var loaded_res: Resource = tuner.load_aircraft_preset(TEST_PRESET_PATH)
	if loaded_res == null:
		push_error("FAIL: RuntimeTunerPanel.load_aircraft_preset() returned null.")
		passed = false
	else:
		var restored_thrust: float = float(loaded_res.get("max_thrust_n"))
		if absf(restored_thrust - mutated_thrust) > 0.001:
			push_error("FAIL: Loaded preset value mismatch (expected %.3f, got %.3f)." % [mutated_thrust, restored_thrust])
			passed = false
		if mock_model.apply_calls != calls_before_load + 1 or mock_model.last_applied != loaded_res:
			push_error("FAIL: load_aircraft_preset() did not invoke IFlightModel.apply_params() with loaded Resource.")
			passed = false

	# Clean up temporary test preset file
	var abs_test_path: String = ProjectSettings.globalize_path(TEST_PRESET_PATH)
	if FileAccess.file_exists(TEST_PRESET_PATH):
		var rm_err: Error = DirAccess.remove_absolute(abs_test_path)
		if rm_err != OK:
			push_error("FAIL: Could not clean up %s (err=%d)." % [TEST_PRESET_PATH, rm_err])
			passed = false

	# 3. Verify FpvOsd cleanly renders normal cruise, stalled, and crashed TelemetryPacket states
	var osd := FpvOsd.new()
	runner.add_child(osd)

	var pkt := TelemetryPacket.new()
	pkt.airspeed_mps = 26.5
	pkt.groundspeed_mps = 25.8
	pkt.altitude_agl_m = 42.0
	pkt.altitude_msl_m = 112.0
	pkt.vertical_speed_mps = 1.4
	pkt.pitch_deg = 6.5
	pkt.roll_deg = -18.0
	pkt.heading_deg = 275.0
	pkt.alpha_deg = 4.2
	pkt.beta_deg = -0.8
	pkt.g_load = 1.3
	pkt.throttle_pct = 68.0
	pkt.assist_mode_label = &"ACRO"

	var mode_hud: Dictionary = {"mode": "FREE FLIGHT", "time": "12.4 s"}

	# Normal cruise
	osd.render_telemetry(pkt, mode_hud, &"rc_transmitter")
	if osd._alert_label.text != "":
		push_error("FAIL: FpvOsd showed unexpected alert during normal cruise: '%s'." % osd._alert_label.text)
		passed = false

	# Stalled state
	pkt.is_stalled = true
	osd.render_telemetry(pkt, mode_hud, &"keyboard")
	if not osd._alert_label.text.contains("STALL"):
		push_error("FAIL: FpvOsd did not display STALL warning when is_stalled=true.")
		passed = false

	# Crashed state (takes precedence over stall)
	pkt.is_crashed = true
	osd.render_telemetry(pkt, mode_hud, &"gamepad")
	if not osd._alert_label.text.contains("CRASHED"):
		push_error("FAIL: FpvOsd did not display CRASHED alert when is_crashed=true.")
		passed = false

	# Cleanup spawned nodes to prevent ObjectDB/RID leaks
	runner.remove_child(osd)
	osd.free()
	runner.remove_child(tuner)
	tuner.free()

	return 0 if passed else 1
