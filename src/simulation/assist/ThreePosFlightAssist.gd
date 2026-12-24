class_name ThreePosFlightAssist
extends IAssistController
## 3-Position Flight Assist Controller (Rule C pure control law):
##   Pos 0 = ACRO    (direct rate pass-through)
##   Pos 1 = ANGLE   (PD attitude stabilization + bank/pitch/AoA envelope)
##   Pos 2 = ASSIST+ (PD attitude stabilization + smooth VS-damped AGL floor protector + smoothed predictive lane-assist)

const POS_ACRO: int = 0
const POS_ANGLE: int = 1
const POS_ASSIST_PLUS: int = 2

const ATTITUDE_GAIN_SCALE: float = 0.35
const FLOOR_SOFT_CEILING_MULT: float = 2.4
const FLOOR_SINK_LOOKAHEAD_S: float = 0.70
const FLOOR_VS_GAIN_INV_S: float = 0.85
const FLOOR_VS_FEEDBACK_RAD_PER_MPS: float = 0.035
const FLOOR_LEVEL_TRIM_RAD: float = deg_to_rad(3.0)
const FLOOR_MAX_CLIMB_DEG: float = 18.0
const FLOOR_MIN_THROTTLE: float = 0.75
const FLOOR_ATTACK_TAU_S: float = 0.055
const FLOOR_RELEASE_TAU_S: float = 0.65

const LANE_ATTACK_TAU_S: float = 0.22
const LANE_RELEASE_TAU_S: float = 0.75
const BIAS_SMOOTH_TAU_S: float = 0.22
const CLIMB_VS_DAMP_PER_MPS: float = 0.035
const EVADE_FEEDFORWARD_GAIN: float = 0.22
const EVADE_COORD_YAW_GAIN: float = 0.20
const CLIMB_MIN_THROTTLE: float = 0.68
const CLIMB_MAX_THROTTLE: float = 0.88
const STALL_GUARD_ALPHA_RAD: float = deg_to_rad(13.5)
const LANE_WARNING_URGENCY_MIN: float = 0.05

var params: AssistParams = AssistParams.new()
var _pos_index: int = POS_ACRO
var _floor_blend: float = 0.0
var _lane_blend: float = 0.0
var _smoothed_steer_bias: Vector2 = Vector2.ZERO


func _init(initial_params: AssistParams = null) -> void:
	if initial_params != null:
		params = initial_params


func apply_params(new_params: Resource) -> void:
	if new_params is AssistParams:
		params = new_params as AssistParams


func reset_smoothing() -> void:
	_floor_blend = 0.0
	_lane_blend = 0.0
	_smoothed_steer_bias = Vector2.ZERO


func set_position(pos_index: int) -> void:
	var clamped: int = clampi(pos_index, POS_ACRO, POS_ASSIST_PLUS)
	if clamped != _pos_index:
		_pos_index = clamped
		if _pos_index != POS_ASSIST_PLUS:
			reset_smoothing()
		SimEventBus.assist_position_changed.emit(_pos_index, get_position_label())


func get_position() -> int:
	return _pos_index


func get_position_label() -> StringName:
	match _pos_index:
		POS_ACRO:
			return &"ACRO"
		POS_ANGLE:
			return &"ANGLE"
		POS_ASSIST_PLUS:
			return &"ASSIST+"
		_:
			return &"UNKNOWN"


func evaluate(
	raw_cmd: ControlCommand,
	state: FlightState,
	lookahead: LookaheadReport,
	dt: float
) -> ControlCommand:
	var out: ControlCommand = raw_cmd.duplicate_cmd()

	# Position 0: Pure Acro/Rate pass-through
	if _pos_index == POS_ACRO or state == null:
		return out

	var step_dt: float = maxf(dt, 1.0 / 240.0)

	# Current attitude (radians) and body angular rates (rad/s)
	var euler: Vector3 = state.get_euler_rad()
	var current_pitch: float = euler.x
	var current_roll: float = -euler.z
	var pitch_rate_rad_s: float = state.angular_velocity.x
	var roll_rate_rad_s: float = -state.angular_velocity.z

	var max_bank_rad: float = deg_to_rad(params.max_bank_deg)
	var max_pitch_rad: float = deg_to_rad(params.max_pitch_deg)

	var target_roll: float = clampf(raw_cmd.roll, -1.0, 1.0) * max_bank_rad
	var target_pitch: float = clampf(raw_cmd.pitch, -1.0, 1.0) * max_pitch_rad
	var evade_feedforward := Vector2.ZERO

	if _pos_index == POS_ASSIST_PLUS:
		var pilot_stick_mag: float = clampf(Vector2(raw_cmd.roll, raw_cmd.pitch).length(), 0.0, 1.0)
		var override_scale: float = clampf(1.0 - pilot_stick_mag * params.pilot_override_weight, 0.0, 1.0)

		# 1. Smooth VS-damped AGL floor protector (rounds out dives into level skimming without bounce)
		var safe_agl: float = maxf(params.min_safe_agl_m, 1.0)
		var soft_ceiling_m: float = maxf(safe_agl * FLOOR_SOFT_CEILING_MULT, safe_agl + 10.0)
		var vy: float = state.linear_velocity.y
		var predicted_agl: float = state.altitude_agl_m + minf(vy, 0.0) * FLOOR_SINK_LOOKAHEAD_S

		var raw_floor_demand: float = 0.0
		if predicted_agl < soft_ceiling_m:
			var span: float = maxf(soft_ceiling_m - safe_agl, 1.0)
			var zone_t: float = clampf((soft_ceiling_m - predicted_agl) / span, 0.0, 1.0)
			# Smoothstep entry curve so floor protection eases in imperceptibly and reaches 1.0 at safe_agl
			var smooth_zone: float = zone_t * zone_t * (3.0 - 2.0 * zone_t)
			raw_floor_demand = clampf(smooth_zone * clampf(params.floor_cushion_gain / 0.85, 0.0, 1.25), 0.0, 1.0)

		var floor_tau: float = FLOOR_ATTACK_TAU_S if raw_floor_demand >= _floor_blend else FLOOR_RELEASE_TAU_S
		_floor_blend = lerpf(_floor_blend, raw_floor_demand, 1.0 - exp(-step_dt / floor_tau))

		if _floor_blend > 0.01:
			# Desired minimum vertical speed tapers smoothly to 0 m/s right at safe_agl
			var desired_min_vy: float = (safe_agl - state.altitude_agl_m) * FLOOR_VS_GAIN_INV_S * params.floor_cushion_gain
			var speed_ref: float = maxf(state.airspeed_mps, 14.0)
			var gamma_floor: float = asin(clampf(desired_min_vy / speed_ref, -0.45, 0.40))
			var vy_err: float = desired_min_vy - vy
			var min_safe_pitch: float = clampf(
				FLOOR_LEVEL_TRIM_RAD + gamma_floor + vy_err * FLOOR_VS_FEEDBACK_RAD_PER_MPS,
				-max_pitch_rad,
				deg_to_rad(FLOOR_MAX_CLIMB_DEG)
			)
			var blended_floor_pitch: float = lerpf(target_pitch, maxf(target_pitch, min_safe_pitch), _floor_blend)
			target_pitch = maxf(target_pitch, blended_floor_pitch)
			target_roll = lerpf(target_roll, 0.0, _floor_blend * 0.55)
			if state.altitude_agl_m < safe_agl * 1.15:
				out.throttle = maxf(out.throttle, lerpf(out.throttle, FLOOR_MIN_THROTTLE, _floor_blend))

		# 2. Predictive curved lane-assist with gradual attack/release envelope smoothing
		var raw_lane_demand: float = 0.0
		var target_bias := Vector2.ZERO
		var active_lane: StringName = &"CENTER"
		if lookahead != null and lookahead.urgency > LANE_WARNING_URGENCY_MIN and lookahead.recommended_lane_id != &"CENTER":
			raw_lane_demand = clampf(params.lane_assist_authority * lookahead.urgency * override_scale, 0.0, 1.0)
			target_bias = lookahead.recommended_steer_bias
			active_lane = lookahead.recommended_lane_id

			SimEventBus.lane_warning_triggered.emit(
				lookahead.urgency,
				lookahead.recommended_lane_id,
				lookahead.center_min_clearance_m
			)

		var lane_tau: float = LANE_ATTACK_TAU_S if raw_lane_demand >= _lane_blend else LANE_RELEASE_TAU_S
		_lane_blend = lerpf(_lane_blend, raw_lane_demand, 1.0 - exp(-step_dt / lane_tau))
		if raw_lane_demand > 0.001:
			_smoothed_steer_bias = _smoothed_steer_bias.lerp(target_bias, 1.0 - exp(-step_dt / BIAS_SMOOTH_TAU_S))
		elif _lane_blend < 0.01:
			_smoothed_steer_bias = Vector2.ZERO

		if _lane_blend > 0.01 and _smoothed_steer_bias.length_squared() > 0.001:
			var evade_roll: float = _smoothed_steer_bias.x * max_bank_rad
			var pitch_bias_y: float = _smoothed_steer_bias.y
			# Damp upward climb pitch bias once vertical climb speed is already positive to prevent zoom-bounce
			if pitch_bias_y > 0.0 and vy > 0.0:
				pitch_bias_y = maxf(0.08, pitch_bias_y - vy * CLIMB_VS_DAMP_PER_MPS)
			var evade_pitch: float = pitch_bias_y * max_pitch_rad

			target_roll = lerpf(target_roll, evade_roll, _lane_blend)
			target_pitch = lerpf(target_pitch, evade_pitch, _lane_blend)
			evade_feedforward = Vector2(_smoothed_steer_bias.x, pitch_bias_y) * (_lane_blend * EVADE_FEEDFORWARD_GAIN)

			out.yaw = clampf(out.yaw + _smoothed_steer_bias.x * _lane_blend * EVADE_COORD_YAW_GAIN, -1.0, 1.0)

			if active_lane == &"CLIMB" or _smoothed_steer_bias.y > 0.35:
				out.throttle = maxf(out.throttle, lerpf(CLIMB_MIN_THROTTLE, CLIMB_MAX_THROTTLE, _lane_blend))

	# Angle-of-attack stall protection envelope in stabilized modes (Pos 1 & Pos 2)
	if state.alpha_rad > STALL_GUARD_ALPHA_RAD:
		var alpha_excess: float = state.alpha_rad - STALL_GUARD_ALPHA_RAD
		target_pitch = minf(target_pitch, current_pitch - alpha_excess * 1.2)

	target_roll = clampf(target_roll, -max_bank_rad, max_bank_rad)
	target_pitch = clampf(target_pitch, -max_pitch_rad, max_pitch_rad)

	# Full PD attitude stabilization (proportional attitude error - derivative body angular rate)
	var roll_error: float = wrapf(target_roll - current_roll, -PI, PI)
	var pitch_error: float = clampf(target_pitch - current_pitch, -PI * 0.5, PI * 0.5)

	var pd_roll: float = (params.level_kp * roll_error - params.level_kd * roll_rate_rad_s) * ATTITUDE_GAIN_SCALE
	var pd_pitch: float = (params.level_kp * pitch_error - params.level_kd * pitch_rate_rad_s) * ATTITUDE_GAIN_SCALE

	out.roll = clampf(pd_roll + evade_feedforward.x, -1.0, 1.0)
	out.pitch = clampf(pd_pitch + evade_feedforward.y, -1.0, 1.0)
	return out
