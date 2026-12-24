class_name TestInputRouter
extends RefCounted
## Headless verification for centralized InputCommandRouter deadzone/expo/rates, arbitration, and demo takeover.

class MockInputSource extends IInputSource:
	var source_id_val: StringName = &"mock"
	var available: bool = true
	var next_cmd: ControlCommand = ControlCommand.new()

	func _init(id: StringName, is_avail: bool = true) -> void:
		source_id_val = id
		available = is_avail
		next_cmd.source_id = id

	func get_source_id() -> StringName:
		return source_id_val

	func is_available() -> bool:
		return available

	func poll(_dt: float) -> ControlCommand:
		var out: ControlCommand = next_cmd.duplicate_cmd()
		out.source_id = source_id_val
		return out


func run() -> int:
	var passed: bool = true
	var runner: Node = HeadlessTestRunner.current_runner
	if runner == null:
		push_error("FAIL: HeadlessTestRunner context missing.")
		return 1

	# 1. Verify deadzone, expo, rate scale, and throttle min-idle math
	var profile := InputProfile.new()
	profile.deadzone = 0.10
	profile.roll_expo = 0.50
	profile.pitch_expo = 0.0
	profile.yaw_expo = 0.0
	profile.roll_rate_scale = 0.80
	profile.pitch_rate_scale = 0.50
	profile.yaw_rate_scale = 1.0
	profile.throttle_min_idle = 0.08

	var raw := ControlCommand.new()
	raw.roll = 0.05 # Inside deadzone -> 0.0
	raw.pitch = 1.0 # Full stick -> 1.0 * 0.50 = 0.50
	raw.yaw = -0.55 # Outside dz: (0.55 - 0.10) / 0.90 = 0.50 -> -0.50
	raw.throttle = 0.0 # Below idle -> 0.08

	var shaped: ControlCommand = InputCommandRouter.shape_command(raw, profile)
	if not is_zero_approx(shaped.roll):
		push_error("FAIL: Value inside deadzone was not zeroed: %.4f" % shaped.roll)
		passed = false
	if not is_equal_approx(shaped.pitch, 0.50):
		push_error("FAIL: Rate scaling mismatch on pitch: expected 0.50, got %.4f" % shaped.pitch)
		passed = false
	if not is_equal_approx(shaped.yaw, -0.50):
		push_error("FAIL: Deadzone rescaling mismatch on yaw: expected -0.50, got %.4f" % shaped.yaw)
		passed = false
	if not is_equal_approx(shaped.throttle, 0.08):
		push_error("FAIL: Throttle min_idle not enforced: expected 0.08, got %.4f" % shaped.throttle)
		passed = false

	# Verify expo softens mid-stick response (roll = 0.55 -> dz_val = 0.5 -> expo(0.5, 0.5) = 0.3125 -> * 0.8 = 0.25)
	raw.roll = 0.55
	var shaped_expo: ControlCommand = InputCommandRouter.shape_command(raw, profile)
	if not is_equal_approx(shaped_expo.roll, 0.25):
		push_error("FAIL: Expo + rate curve mismatch on roll: expected 0.25, got %.4f" % shaped_expo.roll)
		passed = false

	# 2. Verify .tres input profile loading with channel & inversion fields
	var rc_tres: InputProfile = load("res://data/input_maps/default_rc_tx.tres") as InputProfile
	var gp_tres: InputProfile = load("res://data/input_maps/default_gamepad.tres") as InputProfile
	if rc_tres == null or gp_tres == null:
		push_error("FAIL: Could not load default input map .tres profiles.")
		passed = false
	else:
		if rc_tres.roll_axis != JOY_AXIS_LEFT_X or rc_tres.yaw_axis != JOY_AXIS_RIGHT_X or rc_tres.throttle_axis != JOY_AXIS_TRIGGER_LEFT or rc_tres.assist_switch_axis != JOY_AXIS_TRIGGER_RIGHT or not rc_tres.invert_pitch:
			push_error("FAIL: default_rc_tx.tres axis/inversion mapping incorrect.")
			passed = false
		if gp_tres.roll_axis != JOY_AXIS_RIGHT_X or not gp_tres.invert_throttle or not gp_tres.invert_pitch:
			push_error("FAIL: default_gamepad.tres Mode 2 axis/inversion mapping incorrect.")
			passed = false

	# 3. Verify RC vs Gamepad arbitration and Demo Autopilot manual stick takeover
	var router := InputCommandRouter.new()
	var mock_rc := MockInputSource.new(&"rc_transmitter", true)
	var mock_gp := MockInputSource.new(&"gamepad", true)
	var mock_demo := MockInputSource.new(&"demo_autopilot", true)
	mock_rc.next_cmd.roll = 1.0
	mock_gp.next_cmd.roll = -1.0
	mock_demo.next_cmd.roll = 0.25
	mock_demo.next_cmd.throttle = 0.68

	router.configure_sources(mock_rc, mock_gp, mock_demo)
	router.set_rc_profile(profile)
	router.set_gamepad_profile(profile)
	runner.add_child(router)

	var polled_rc: ControlCommand = router.poll_command(1.0 / 120.0)
	if polled_rc.source_id != &"rc_transmitter" or not is_equal_approx(polled_rc.roll, 0.80):
		push_error("FAIL: Router did not prioritize available RC source or apply RC profile shaping.")
		passed = false

	# Unplug RC -> falls back to Gamepad
	mock_rc.available = false
	var polled_gp: ControlCommand = router.poll_command(1.0 / 120.0)
	if polled_gp.source_id != &"gamepad" or not is_equal_approx(polled_gp.roll, -0.80):
		push_error("FAIL: Router did not fall back to gamepad when RC unavailable.")
		passed = false

	# Enable Demo with neutral manual stick -> Demo stays active (unshaped)
	mock_gp.next_cmd.roll = 0.0
	router.set_demo_enabled(true)
	var polled_demo: ControlCommand = router.poll_command(1.0 / 120.0)
	if not router.is_demo_enabled() or polled_demo.source_id != &"demo_autopilot" or not is_equal_approx(polled_demo.roll, 0.25):
		push_error("FAIL: Demo autopilot did not remain active with neutral pilot sticks.")
		passed = false

	# Move manual stick beyond override threshold -> immediate pilot takeover
	mock_gp.next_cmd.roll = 0.75
	var polled_takeover: ControlCommand = router.poll_command(1.0 / 120.0)
	if router.is_demo_enabled() or polled_takeover.source_id != &"gamepad":
		push_error("FAIL: Manual stick deflection did not override Demo autopilot.")
		passed = false

	runner.remove_child(router)
	router.free()

	return 0 if passed else 1
