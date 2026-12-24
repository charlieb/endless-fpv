class_name GamepadSource
extends IInputSource
## Standard dual-stick controller input source (Mode 2 mapping by default) with keyboard fallback.
## Outputs raw normalized axes; deadzone, expo, and rate shaping are centralized in InputCommandRouter.

const KEYBOARD_THROTTLE_HIGH: float = 0.72
const KEYBOARD_THROTTLE_CRUISE: float = 0.50
const KEYBOARD_THROTTLE_LOW: float = 0.12
const KEYBOARD_YAW_SCALE: float = 0.45

var profile: InputProfile = InputProfile.new()
var device_id: int = 0
var _assist_pos: int = 0


func _init(input_profile: InputProfile = null, joy_id: int = 0) -> void:
	if input_profile != null:
		profile = input_profile
	device_id = joy_id


func get_source_id() -> StringName:
	return &"gamepad"


func is_available() -> bool:
	return Input.get_connected_joypads().has(device_id)


func poll(_dt: float) -> ControlCommand:
	var cmd := ControlCommand.new()
	cmd.source_id = get_source_id()

	if is_available():
		var raw_throttle: float = _read_axis(profile.throttle_axis, profile.invert_throttle)
		var raw_yaw: float = _read_axis(profile.yaw_axis, profile.invert_yaw)
		var raw_roll: float = _read_axis(profile.roll_axis, profile.invert_roll)
		var raw_pitch: float = _read_axis(profile.pitch_axis, profile.invert_pitch)

		cmd.throttle = clampf((raw_throttle + 1.0) * 0.5, 0.0, 1.0)
		cmd.roll = clampf(raw_roll, -1.0, 1.0)
		cmd.pitch = clampf(raw_pitch, -1.0, 1.0)
		cmd.yaw = clampf(raw_yaw, -1.0, 1.0)
	else:
		# Mode 2 keyboard fallback when no gamepad is connected:
		# Left stick (WASD): Throttle (W/S) + Yaw/Rudder (A/D)
		# Right stick (Arrows): Pitch (Down=up, Up=down) + Roll (Left/Right)
		cmd.source_id = &"keyboard"
		var kb_throttle: float = KEYBOARD_THROTTLE_CRUISE
		if Input.is_key_pressed(KEY_W):
			kb_throttle = KEYBOARD_THROTTLE_HIGH
		elif Input.is_key_pressed(KEY_S):
			kb_throttle = KEYBOARD_THROTTLE_LOW

		var kb_yaw: float = (1.0 if Input.is_key_pressed(KEY_D) else 0.0) - (1.0 if Input.is_key_pressed(KEY_A) else 0.0)
		var kb_roll: float = (1.0 if Input.is_key_pressed(KEY_RIGHT) else 0.0) - (1.0 if Input.is_key_pressed(KEY_LEFT) else 0.0)
		var kb_pitch: float = (1.0 if Input.is_key_pressed(KEY_DOWN) else 0.0) - (1.0 if Input.is_key_pressed(KEY_UP) else 0.0)

		cmd.throttle = kb_throttle
		cmd.roll = kb_roll
		cmd.pitch = kb_pitch
		cmd.yaw = kb_yaw * KEYBOARD_YAW_SCALE

	if Input.is_action_just_pressed("assist_pos_0"):
		_assist_pos = 0
	elif Input.is_action_just_pressed("assist_pos_1"):
		_assist_pos = 1
	elif Input.is_action_just_pressed("assist_pos_2"):
		_assist_pos = 2

	cmd.assist_switch_pos = _assist_pos
	cmd.reset_triggered = Input.is_action_just_pressed("sim_reset")
	cmd.mode_action_triggered = Input.is_action_just_pressed("mode_action")
	return cmd


func _read_axis(axis: JoyAxis, inverted: bool) -> float:
	var val: float = Input.get_joy_axis(device_id, axis)
	return -val if inverted else val
