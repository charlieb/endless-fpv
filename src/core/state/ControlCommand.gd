class_name ControlCommand
extends RefCounted
## Normalized control command seam consumed by flight assist, flight models, and game modes.

## Normalized throttle in [0.0, 1.0].
var throttle: float = 0.0
## Normalized roll command in [-1.0, 1.0] (right positive).
var roll: float = 0.0
## Normalized pitch command in [-1.0, 1.0] (nose up positive).
var pitch: float = 0.0
## Normalized yaw command in [-1.0, 1.0] (nose right positive).
var yaw: float = 0.0

## 3-position flight assist switch: 0 = Acro/Rate, 1 = Angle/Stabilized, 2 = Assist+ (Lane-Assist).
var assist_switch_pos: int = 0
## Edge-triggered reset flag.
var reset_triggered: bool = false
## Edge-triggered secondary mode action (e.g., boost/pause/switch).
var mode_action_triggered: bool = false
## Identifier of the input source that produced this command.
var source_id: StringName = &"none"


func duplicate_cmd() -> ControlCommand:
	var copy := ControlCommand.new()
	copy.throttle = throttle
	copy.roll = roll
	copy.pitch = pitch
	copy.yaw = yaw
	copy.assist_switch_pos = assist_switch_pos
	copy.reset_triggered = reset_triggered
	copy.mode_action_triggered = mode_action_triggered
	copy.source_id = source_id
	return copy


func has_manual_stick_input(deadzone: float = 0.05) -> bool:
	return (
		absf(roll) > deadzone
		or absf(pitch) > deadzone
		or absf(yaw) > deadzone
	)
