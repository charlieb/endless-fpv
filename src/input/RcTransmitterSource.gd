class_name RcTransmitterSource
extends IInputSource
## USB HID RC Transmitter source (EdgeTX / OpenTX / ELRS / Crossfire joystick mode).
## Outputs raw normalized axes; deadzone, expo, and rate shaping are centralized in InputCommandRouter.

const SWITCH_LOW_THRESHOLD: float = -0.33
const SWITCH_HIGH_THRESHOLD: float = 0.33
const RC_VENDOR_KEYWORDS: PackedStringArray = [
	"edgetx",
	"opentx",
	"radiomaster",
	"tbs",
	"frsky",
	"elrs",
	"jumper",
	"betafpv",
	"flysky",
	"spektrum",
]

var profile: InputProfile = InputProfile.new()
var device_id: int = 0


func _init(input_profile: InputProfile = null, joy_id: int = 0) -> void:
	if input_profile != null:
		profile = input_profile
	device_id = joy_id


func get_source_id() -> StringName:
	return &"rc_transmitter"


func is_available() -> bool:
	return is_rc_device(device_id)


## Returns true when the joypad at [param device_id] reports an RC transmitter
## vendor name (EdgeTX/OpenTX/ELRS/Crossfire/...). Shared by controller
## calibration so it can distinguish a proper RC transmitter from a gamepad.
static func is_rc_device(device_id: int) -> bool:
	if not Input.get_connected_joypads().has(device_id):
		return false
	var joy_name: String = Input.get_joy_name(device_id).to_lower()
	for keyword in RC_VENDOR_KEYWORDS:
		if joy_name.contains(keyword):
			return true
	return false


func poll(_dt: float) -> ControlCommand:
	var cmd := ControlCommand.new()
	cmd.source_id = get_source_id()

	var raw_roll: float = _read_axis(profile.roll_axis, profile.invert_roll)
	var raw_pitch: float = _read_axis(profile.pitch_axis, profile.invert_pitch)
	var raw_thr: float = _read_axis(profile.throttle_axis, profile.invert_throttle)
	var raw_yaw: float = _read_axis(profile.yaw_axis, profile.invert_yaw)
	var raw_sw: float = _read_axis(profile.assist_switch_axis, profile.invert_assist_switch)

	cmd.roll = clampf(raw_roll, -1.0, 1.0)
	cmd.pitch = clampf(raw_pitch, -1.0, 1.0)
	cmd.yaw = clampf(raw_yaw, -1.0, 1.0)
	cmd.throttle = clampf((raw_thr + 1.0) * 0.5, 0.0, 1.0)

	# 3-position switch mapping: [-1..-0.33] -> 0, [-0.33..0.33] -> 1, [0.33..1] -> 2
	if raw_sw < SWITCH_LOW_THRESHOLD:
		cmd.assist_switch_pos = 0
	elif raw_sw > SWITCH_HIGH_THRESHOLD:
		cmd.assist_switch_pos = 2
	else:
		cmd.assist_switch_pos = 1

	cmd.reset_triggered = Input.is_action_just_pressed("sim_reset")
	cmd.mode_action_triggered = Input.is_action_just_pressed("mode_action")
	return cmd


func _read_axis(axis: JoyAxis, inverted: bool) -> float:
	var val: float = Input.get_joy_axis(device_id, axis)
	# Godot/SDL maps trigger axes (4, 5) to [0..1] instead of [-1..1]; normalize to [-1..1]
	if axis == JOY_AXIS_TRIGGER_LEFT or axis == JOY_AXIS_TRIGGER_RIGHT:
		val = val * 2.0 - 1.0
	return -val if inverted else val
