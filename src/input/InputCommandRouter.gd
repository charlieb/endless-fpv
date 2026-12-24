class_name InputCommandRouter
extends Node
## Single normalized command seam arbitrating RC TX, Gamepad, and Demo Autopilot sources.
## Centralizes deadzone, expo, control rate scaling, and throttle floor clamping (Rule B).

const DEFAULT_RC_PROFILE_PATH: String = "res://data/input_maps/default_rc_tx.tres"
const DEFAULT_GAMEPAD_PROFILE_PATH: String = "res://data/input_maps/default_gamepad.tres"
## User-calibrated gamepad profile written by the settings Controller Setup flow.
const CALIBRATED_GAMEPAD_PROFILE_PATH: String = "user://input_maps/gamepad_calibrated.tres"
const DEMO_OVERRIDE_THRESHOLD: float = 0.12

var _rc_profile: InputProfile
var _gamepad_profile: InputProfile
var _rc_source: IInputSource
var _gamepad_source: IInputSource
var _demo_source: IInputSource
var _demo_enabled: bool = false
var _active_source_id: StringName = &"gamepad"
var _last_command: ControlCommand = ControlCommand.new()


func _ready() -> void:
	if _rc_profile == null:
		_rc_profile = load(DEFAULT_RC_PROFILE_PATH) as InputProfile
	if _rc_profile == null:
		_rc_profile = InputProfile.new()

	if _gamepad_profile == null:
		_gamepad_profile = load_profile(CALIBRATED_GAMEPAD_PROFILE_PATH, DEFAULT_GAMEPAD_PROFILE_PATH)

	if _rc_source == null:
		_rc_source = RcTransmitterSource.new(_rc_profile, 0)
	if _gamepad_source == null:
		_gamepad_source = GamepadSource.new(_gamepad_profile, 0)
	if _demo_source == null:
		_demo_source = DemoAutopilotSource.new()


func configure_sources(rc_source: IInputSource, gamepad_source: IInputSource, demo_source: IInputSource = null) -> void:
	_rc_source = rc_source
	_gamepad_source = gamepad_source
	if demo_source != null:
		_demo_source = demo_source


## Loads a user-calibrated profile when present, falling back to the shipped default.
## Pure + static so it is directly unit-testable without a scene tree.
static func load_profile(calibrated_path: String, default_path: String) -> InputProfile:
	if not calibrated_path.is_empty() and ResourceLoader.exists(calibrated_path):
		var calibrated: InputProfile = ResourceLoader.load(calibrated_path, "", ResourceLoader.CACHE_MODE_REPLACE) as InputProfile
		if calibrated != null:
			return calibrated
	var default_profile: InputProfile = load(default_path) as InputProfile
	return default_profile if default_profile != null else InputProfile.new()


func set_rc_profile(profile: InputProfile) -> void:
	if profile == null:
		return
	_rc_profile = profile
	if _rc_source != null and "profile" in _rc_source:
		_rc_source.set("profile", _rc_profile)


func set_gamepad_profile(profile: InputProfile) -> void:
	if profile == null:
		return
	_gamepad_profile = profile
	if _gamepad_source != null and "profile" in _gamepad_source:
		_gamepad_source.set("profile", _gamepad_profile)


func get_active_profile() -> InputProfile:
	if _rc_source != null and _rc_source.is_available():
		return _rc_profile
	return _gamepad_profile


func set_demo_enabled(enabled: bool) -> void:
	_demo_enabled = enabled
	_select_source()


func is_demo_enabled() -> bool:
	return _demo_enabled


func update_flight_state(state: FlightState) -> void:
	if _demo_source != null and _demo_source.has_method("update_telemetry_context"):
		_demo_source.call("update_telemetry_context", state)


func poll_command(dt: float) -> ControlCommand:
	if Input.is_action_just_pressed("toggle_demo"):
		set_demo_enabled(not _demo_enabled)

	var source: IInputSource = _select_source()
	var cmd: ControlCommand = source.poll(dt)

	# Allow human stick movement to immediately take over from demo mode
	if _demo_enabled:
		var use_rc: bool = _rc_source != null and _rc_source.is_available()
		var manual_source: IInputSource = _rc_source if use_rc else _gamepad_source
		var manual_profile: InputProfile = _rc_profile if use_rc else _gamepad_profile
		if manual_source != null:
			var manual_cmd: ControlCommand = shape_command(manual_source.poll(dt), manual_profile)
			if manual_cmd.has_manual_stick_input(DEMO_OVERRIDE_THRESHOLD):
				_demo_enabled = false
				_select_source()
				_last_command = manual_cmd
				return manual_cmd
	else:
		cmd = shape_command(cmd, _profile_for_source(source))

	_last_command = cmd
	return cmd


func get_last_command() -> ControlCommand:
	return _last_command


static func shape_command(raw_cmd: ControlCommand, profile: InputProfile) -> ControlCommand:
	var shaped: ControlCommand = raw_cmd.duplicate_cmd()
	if profile == null:
		return shaped

	var sensitivity: float = clampf(profile.sensitivity, 0.15, 1.0)
	shaped.roll = apply_axis_curve(raw_cmd.roll, profile.deadzone, profile.roll_expo, profile.roll_rate_scale * sensitivity)
	shaped.pitch = apply_axis_curve(raw_cmd.pitch, profile.deadzone, profile.pitch_expo, profile.pitch_rate_scale * sensitivity)
	shaped.yaw = apply_axis_curve(raw_cmd.yaw, profile.deadzone, profile.yaw_expo, profile.yaw_rate_scale * sensitivity)
	shaped.throttle = clampf(raw_cmd.throttle, profile.throttle_min_idle, 1.0)
	return shaped


static func apply_deadzone(val: float, dz: float) -> float:
	var clamped_dz: float = clampf(dz, 0.0, 0.95)
	if absf(val) < clamped_dz:
		return 0.0
	return signf(val) * ((absf(val) - clamped_dz) / maxf(1.0 - clamped_dz, 0.001))


static func apply_expo(val: float, expo: float) -> float:
	var clamped_expo: float = clampf(expo, 0.0, 1.0)
	return val * (1.0 - clamped_expo) + (val * val * val) * clamped_expo


static func apply_axis_curve(raw_val: float, dz: float, expo: float, rate_scale: float) -> float:
	var clamped_raw: float = clampf(raw_val, -1.0, 1.0)
	var dz_val: float = apply_deadzone(clamped_raw, dz)
	var expo_val: float = apply_expo(dz_val, expo)
	return clampf(expo_val * rate_scale, -1.0, 1.0)


func _profile_for_source(source: IInputSource) -> InputProfile:
	if source == _rc_source:
		return _rc_profile
	if source == _gamepad_source:
		return _gamepad_profile
	return null


func _select_source() -> IInputSource:
	var chosen: IInputSource
	if _demo_enabled and _demo_source != null:
		chosen = _demo_source
	elif _rc_source != null and _rc_source.is_available():
		chosen = _rc_source
	else:
		chosen = _gamepad_source

	if chosen != null and chosen.get_source_id() != _active_source_id:
		_active_source_id = chosen.get_source_id()
		SimEventBus.input_source_changed.emit(_active_source_id)
	return chosen
