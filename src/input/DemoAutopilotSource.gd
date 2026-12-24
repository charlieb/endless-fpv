class_name DemoAutopilotSource
extends IInputSource
## Automated endless canyon-carving showcase feeding the exact same ControlCommand seam as human pilots (Rule B).
## Operates in Assist+ (Pos 2) at low canyon AGL along the -Z streaming corridor.

const CANYON_HALF_CORRIDOR_M: float = 85.0
const LOOKAHEAD_CARROT_Z_M: float = 220.0
const SLALOM_FREQ_RAD_S: float = 0.52
const SLALOM_BANK_CMD: float = 0.40
const ALT_HOLD_KP: float = 0.042
const MAX_DEMO_PITCH_DOWN: float = -0.32
const MAX_DEMO_PITCH_UP: float = 0.45

var target_altitude_agl_m: float = 16.0
var cruise_throttle: float = 0.72
var _time_s: float = 0.0
var _latest_state: FlightState = FlightState.new()


func get_source_id() -> StringName:
	return &"demo_autopilot"


func is_available() -> bool:
	return true


func update_telemetry_context(state: FlightState) -> void:
	if state != null:
		_latest_state = state


func poll(dt: float) -> ControlCommand:
	_time_s += dt
	var cmd := ControlCommand.new()
	cmd.source_id = get_source_id()
	cmd.assist_switch_pos = 2 # Showcase Assist+ curved predictive lane-assist
	cmd.throttle = cruise_throttle

	# Low-altitude canyon slalom guided along the endless -Z valley centerline
	var desired_bank: float = sin(_time_s * SLALOM_FREQ_RAD_S) * SLALOM_BANK_CMD
	var pos: Vector3 = _latest_state.transform.origin
	var fwd: Vector3 = -_latest_state.transform.basis.z
	var lateral_err: float = pos.x - _latest_state.corridor_center_x
	if absf(lateral_err) > CANYON_HALF_CORRIDOR_M or fwd.z > -0.65:
		var carrot_2d: Vector2 = Vector2(-lateral_err, -LOOKAHEAD_CARROT_Z_M).normalized()
		var fwd_2d: Vector2 = Vector2(fwd.x, fwd.z).normalized()
		if fwd_2d.length_squared() > 0.01:
			var cross_turn: float = fwd_2d.x * carrot_2d.y - fwd_2d.y * carrot_2d.x
			var dot_carrot: float = fwd_2d.dot(carrot_2d)
			if dot_carrot < -0.5 and absf(cross_turn) < 0.25:
				desired_bank = 0.58 if cross_turn >= 0.0 else -0.58
			else:
				desired_bank = clampf(cross_turn * 1.4, -0.65, 0.65)

	var alt_err: float = target_altitude_agl_m - _latest_state.altitude_agl_m
	var desired_pitch: float = clampf(alt_err * ALT_HOLD_KP, MAX_DEMO_PITCH_DOWN, MAX_DEMO_PITCH_UP)

	cmd.roll = desired_bank
	cmd.pitch = desired_pitch
	cmd.yaw = desired_bank * 0.25
	return cmd
