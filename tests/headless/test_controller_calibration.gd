class_name TestControllerCalibration
extends RefCounted
## Headless verification for ControllerCalibration math, InputProfile sensitivity
## shaping, calibrated profile round-trip, and router load fallback.

const TEST_CALIBRATED_PATH: String = "user://input_maps/test_calibrated.tres"


func run() -> int:
	var passed: bool = true

	# 1. Sensitivity shaping: default profile keeps full authority; a calibrated
	#    sensitivity reduces full-stick command output.
	var base := InputProfile.new()
	base.deadzone = 0.0
	base.roll_expo = 0.0
	base.pitch_expo = 0.0
	base.yaw_expo = 0.0
	base.roll_rate_scale = 1.0

	var raw := ControlCommand.new()
	raw.roll = 1.0
	raw.pitch = 1.0
	raw.yaw = 1.0

	var full: ControlCommand = InputCommandRouter.shape_command(raw, base)
	if not is_equal_approx(full.roll, 1.0):
		push_error("FAIL: Default sensitivity did not preserve full roll authority (got %.4f)." % full.roll)
		passed = false

	var reduced := InputProfile.new()
	reduced.deadzone = 0.0
	reduced.roll_expo = 0.0
	reduced.pitch_expo = 0.0
	reduced.yaw_expo = 0.0
	reduced.roll_rate_scale = 1.0
	reduced.sensitivity = 0.55
	var shaped: ControlCommand = InputCommandRouter.shape_command(raw, reduced)
	if not is_equal_approx(shaped.roll, 0.55):
		push_error("FAIL: sensitivity multiplier not applied to roll (expected 0.55, got %.4f)." % shaped.roll)
		passed = false
	if not is_equal_approx(shaped.pitch, 0.55) or not is_equal_approx(shaped.yaw, 0.55):
		push_error("FAIL: sensitivity multiplier not applied to pitch/yaw.")
		passed = false

	# 2. Extent-driven sensitivity math.
	var gamepad_sens: float = ControllerCalibration.compute_sensitivity(1.0, 1.0, 1.0, false)
	if not is_equal_approx(gamepad_sens, 0.55):
		push_error("FAIL: Gamepad sensitivity at full extent expected 0.55, got %.4f." % gamepad_sens)
		passed = false

	var rc_sens: float = ControllerCalibration.compute_sensitivity(1.0, 1.0, 1.0, true)
	if not is_equal_approx(rc_sens, 1.0):
		push_error("FAIL: RC sensitivity expected 1.0, got %.4f." % rc_sens)
		passed = false

	var partial_sens: float = ControllerCalibration.compute_sensitivity(0.7, 0.7, 0.7, false)
	if not is_equal_approx(partial_sens, 0.55 / 0.7):
		push_error("FAIL: Partial-range normalization mismatch (expected %.4f, got %.4f)." % [0.55 / 0.7, partial_sens])
		passed = false

	# 3. build_profile applies deadzone + sensitivity from recorded samples.
	var calib := ControllerCalibration.new()
	calib.reset()
	calib.record_center([0.0, 0.0, 0.02, -0.01])
	calib.record_extent(JOY_AXIS_RIGHT_X, -0.98)
	calib.record_extent(JOY_AXIS_RIGHT_X, 0.98)
	calib.record_extent(JOY_AXIS_RIGHT_Y, -1.0)
	calib.record_extent(JOY_AXIS_RIGHT_Y, 1.0)
	calib.record_extent(JOY_AXIS_LEFT_X, -0.95)
	calib.record_extent(JOY_AXIS_LEFT_X, 0.95)

	var built: InputProfile = calib.build_profile(base, false, JOY_AXIS_RIGHT_X, JOY_AXIS_RIGHT_Y, JOY_AXIS_LEFT_X)
	if built == null:
		push_error("FAIL: build_profile returned null.")
		passed = false
	else:
		if not is_equal_approx(built.deadzone, clampf(maxf(0.02 * 1.5, 0.02), 0.02, 0.30)):
			push_error("FAIL: Deadzone from center noise incorrect (got %.4f)." % built.deadzone)
			passed = false
		if built.sensitivity <= 0.0 or built.sensitivity > 1.0:
			push_error("FAIL: Built sensitivity out of range (got %.4f)." % built.sensitivity)
			passed = false
		if not is_equal_approx(base.roll_rate_scale, 1.0):
			push_error("FAIL: build_profile mutated the base profile's rate scale.")
			passed = false

	# 4. Calibrated profile .tres round-trip and router fallback loading.
	var to_save := base.duplicate() as InputProfile
	to_save.deadzone = 0.05
	to_save.sensitivity = 0.6
	var dir_err: Error = DirAccess.make_dir_recursive_absolute(ProjectSettings.globalize_path(TEST_CALIBRATED_PATH.get_base_dir()))
	if dir_err != OK and dir_err != ERR_ALREADY_EXISTS:
		push_error("FAIL: Could not create test dir (err=%d)." % dir_err)
		passed = false

	var save_err: Error = ResourceSaver.save(to_save, TEST_CALIBRATED_PATH)
	if save_err != OK:
		push_error("FAIL: Could not save calibrated profile (err=%d)." % save_err)
		passed = false
	else:
		var loaded := InputCommandRouter.load_profile(TEST_CALIBRATED_PATH, "res://data/input_maps/default_gamepad.tres")
		if loaded == null:
			push_error("FAIL: load_profile returned null for an existing calibrated file.")
			passed = false
		else:
			if not is_equal_approx(loaded.sensitivity, 0.6) or not is_equal_approx(loaded.deadzone, 0.05):
				push_error("FAIL: Calibrated profile did not round-trip (sens=%.4f dz=%.4f)." % [loaded.sensitivity, loaded.deadzone])
				passed = false

	# Fallback to shipped default when no calibrated file exists.
	var fallback := InputCommandRouter.load_profile("user://input_maps/does_not_exist.tres", "res://data/input_maps/default_gamepad.tres")
	if fallback == null:
		push_error("FAIL: load_profile fallback returned null.")
		passed = false
	elif fallback.profile_name != &"gamepad_mode2":
		push_error("FAIL: load_profile fallback did not return the shipped default gamepad profile.")
		passed = false
	elif fallback.invert_pitch:
		push_error("FAIL: Default gamepad pitch must not be inverted (pull-back = nose up requires invert_pitch = false).")
		passed = false

	# Cleanup test file.
	var abs_test_path: String = ProjectSettings.globalize_path(TEST_CALIBRATED_PATH)
	if FileAccess.file_exists(TEST_CALIBRATED_PATH):
		var rm_err: Error = DirAccess.remove_absolute(abs_test_path)
		if rm_err != OK:
			push_error("FAIL: Could not clean up %s (err=%d)." % [TEST_CALIBRATED_PATH, rm_err])
			passed = false

	return 0 if passed else 1
