class_name InputProfile
extends Resource
## Deadzone, expo, control rate scaling, and axis/channel mapping profile for RC transmitters or gamepads.

@export var profile_name: StringName = &"default"

@export_group("Deadzone & Curve Shaping")
@export_range(0.0, 0.35, 0.005) var deadzone: float = 0.04
@export_range(0.0, 0.95, 0.01) var roll_expo: float = 0.25
@export_range(0.0, 0.95, 0.01) var pitch_expo: float = 0.25
@export_range(0.0, 0.95, 0.01) var yaw_expo: float = 0.20
@export_range(0.20, 1.0, 0.05) var roll_rate_scale: float = 1.0
@export_range(0.20, 1.0, 0.05) var pitch_rate_scale: float = 1.0
@export_range(0.20, 1.0, 0.05) var yaw_rate_scale: float = 1.0
@export_range(0.0, 0.30, 0.01) var throttle_min_idle: float = 0.0

@export_group("Calibration / Sensitivity")
## Global control-authority multiplier applied on top of per-axis rate scales.
## 1.0 = full authority (RC transmitter feel). Controller calibration lowers this
## for short-throw gamepads so a full stick deflection maps to a comfortable rate.
@export_range(0.15, 1.0, 0.05) var sensitivity: float = 1.0

@export_group("Axis Channel Mapping")
@export var roll_axis: JoyAxis = JOY_AXIS_RIGHT_X
@export var pitch_axis: JoyAxis = JOY_AXIS_RIGHT_Y
@export var throttle_axis: JoyAxis = JOY_AXIS_LEFT_Y
@export var yaw_axis: JoyAxis = JOY_AXIS_LEFT_X
@export var assist_switch_axis: JoyAxis = JOY_AXIS_TRIGGER_LEFT

@export_group("Axis Inversion")
@export var invert_roll: bool = false
## Pulling the pitch stick back should pitch the nose up (real-plane behavior);
## standard gamepads report the Y axis positive-when-down, so no inversion is needed.
@export var invert_pitch: bool = false
@export var invert_throttle: bool = true
@export var invert_yaw: bool = false
@export var invert_assist_switch: bool = false
