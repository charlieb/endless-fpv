class_name FixedWingFlightModel
extends IFlightModel
## 6-DOF fixed-wing aerodynamic & rotational inertia solver implementing IFlightModel.
## Godot forward axis convention: -Z is forward, +X is right, +Y is up.

const REF_INERTIA := Vector3(0.045, 0.065, 0.085)
const MIN_INERTIA_COMPONENT: float = 0.002
const MIN_EFFECTIVE_AIRSPEED_MPS: float = 0.5
const MIN_FORWARD_DENOM_MPS: float = 0.25
const MIN_STALL_AIRSPEED_MPS: float = 8.0
const STALL_TRANSITION_RAD: float = deg_to_rad(12.0)
const STALL_SEPARATED_DRAG_COEFF: float = 0.75
const CONTROL_REF_AIRSPEED_MPS: float = 15.0
const AERO_STABILITY_REF_AIRSPEED_MPS: float = 18.0
const AIRFRAME_COLLISION_CLEARANCE_M: float = 0.08
const GROUND_SKID_FRICTION: float = 0.65
const WALL_NORMAL_MAX_Y: float = 0.55
const WALL_CRASH_SPEED_MPS: float = 6.0
const BAD_ATTITUDE_MIN_UP_Y: float = 0.45
const NOSE_IN_SIN_THRESHOLD: float = -0.42
const ATTITUDE_CRASH_AIRSPEED_MPS: float = 8.0
const CRASH_DECEL_MPS2: float = 40.0

var params: FixedWingParams = FixedWingParams.new()
var _state: FlightState = FlightState.new()
var _last_cmd: ControlCommand = ControlCommand.new()
var _is_stalled: bool = false
var _is_crashed: bool = false
var _last_impact_speed_mps: float = 0.0


func _init(initial_params: FixedWingParams = null) -> void:
	if initial_params != null:
		params = initial_params


func apply_params(new_params: Resource) -> void:
	if new_params is FixedWingParams:
		params = new_params as FixedWingParams
	else:
		push_warning("FixedWingFlightModel.apply_params received incompatible resource.")


func reset(transform: Transform3D, velocity: Vector3) -> void:
	_state = FlightState.new()
	_state.transform = transform.orthonormalized()
	_state.linear_velocity = velocity
	_state.angular_velocity = Vector3.ZERO
	_state.airspeed_mps = velocity.length()
	_state.alpha_rad = 0.0
	_state.beta_rad = 0.0
	_state.g_load = 1.0
	_is_stalled = false
	_is_crashed = false
	_last_impact_speed_mps = 0.0


func get_flight_state() -> FlightState:
	return _state


func step(cmd: ControlCommand, env: EnvironmentSample, dt: float) -> FlightOutput:
	_last_cmd = cmd.duplicate_cmd()
	var out := FlightOutput.new()
	if dt <= 0.0:
		out.next_transform = _state.transform
		out.next_linear_velocity = _state.linear_velocity
		out.next_angular_velocity = _state.angular_velocity
		out.is_stalled = _is_stalled
		out.is_crashed = _is_crashed
		return out

	if _is_crashed:
		var stopped_vel: Vector3 = _state.linear_velocity.move_toward(Vector3.ZERO, CRASH_DECEL_MPS2 * dt)
		var stopped_pos: Vector3 = _state.transform.origin + stopped_vel * dt
		stopped_pos.y = maxf(stopped_pos.y, env.ground_height_m)
		_state.transform.origin = stopped_pos
		_state.linear_velocity = stopped_vel
		_state.angular_velocity = Vector3.ZERO
		_state.airspeed_mps = (stopped_vel - env.wind_velocity_mps).length()
		_state.altitude_agl_m = maxf(0.0, stopped_pos.y - env.ground_height_m)
		_state.g_load = 1.0
		out.next_transform = _state.transform
		out.next_linear_velocity = stopped_vel
		out.next_angular_velocity = Vector3.ZERO
		out.ground_contact = true
		out.is_crashed = true
		out.impact_speed_mps = _last_impact_speed_mps
		return out

	var basis: Basis = _state.transform.basis.orthonormalized()
	var forward: Vector3 = -basis.z
	var right: Vector3 = basis.x
	var up: Vector3 = basis.y

	var air_vel: Vector3 = _state.linear_velocity - env.wind_velocity_mps
	var airspeed: float = air_vel.length()
	var effective_speed: float = maxf(airspeed, MIN_EFFECTIVE_AIRSPEED_MPS)

	# Body-frame relative airflow components
	var v_forward: float = air_vel.dot(forward)
	var v_right: float = air_vel.dot(right)
	var v_up: float = air_vel.dot(up)

	# Angle of attack (alpha) and sideslip (beta)
	var alpha: float = atan2(-v_up, maxf(absf(v_forward), MIN_FORWARD_DENOM_MPS))
	var beta: float = clampf(asin(clampf(v_right / effective_speed, -1.0, 1.0)), -PI * 0.45, PI * 0.45)

	var stall_rad: float = deg_to_rad(params.stall_alpha_deg)
	var stall_excess: float = maxf(0.0, absf(alpha) - stall_rad)
	var stall_penetration: float = clampf(stall_excess / maxf(STALL_TRANSITION_RAD, 0.01), 0.0, 1.0)
	_is_stalled = stall_excess > 0.0 and airspeed > MIN_STALL_AIRSPEED_MPS

	# Lift, separated post-stall drag, and sideslip side-force coefficients
	var cl_linear: float = params.cl_zero + params.cl_alpha * alpha
	var cl: float = cl_linear
	var cd_stall: float = 0.0
	if stall_excess > 0.0:
		var stall_blend: float = exp(-stall_excess * 4.5)
		cl = lerpf(sin(2.0 * alpha) * 1.05, cl_linear, stall_blend)
		var sin_a: float = sin(alpha)
		cd_stall = sin_a * sin_a * STALL_SEPARATED_DRAG_COEFF * stall_penetration

	var cd: float = params.cd_parasitic + params.induced_drag_k * cl * cl + cd_stall
	var cy: float = params.side_force_cy_beta * beta

	var q_dyn: float = 0.5 * env.air_density_kgm3 * airspeed * airspeed
	var area: float = params.wing_area_m2

	# Aerodynamic force vectors in world space
	var drag_dir: Vector3 = -air_vel.normalized() if airspeed > 0.05 else -forward
	var lift_dir: Vector3 = up
	if airspeed > MIN_EFFECTIVE_AIRSPEED_MPS:
		var flow_dir: Vector3 = air_vel.normalized()
		var lift_cross: Vector3 = right.cross(flow_dir)
		if lift_cross.length_squared() > 0.0001:
			lift_dir = lift_cross.normalized()

	var lift_force: Vector3 = lift_dir * (q_dyn * area * cl)
	var drag_force: Vector3 = drag_dir * (q_dyn * area * cd)
	var side_force: Vector3 = right * (q_dyn * area * cy)
	var thrust_force: Vector3 = forward * (clampf(cmd.throttle, 0.0, 1.0) * params.max_thrust_n)
	var gravity_force: Vector3 = Vector3(0.0, -env.gravity_mps2 * params.mass_kg, 0.0)

	var total_force: Vector3 = lift_force + drag_force + side_force + thrust_force + gravity_force
	var accel: Vector3 = total_force / maxf(params.mass_kg, 0.05)

	var next_vel: Vector3 = _state.linear_velocity + accel * dt
	var next_pos: Vector3 = _state.transform.origin + next_vel * dt

	# 6-DOF rotational dynamics (body frame: X = pitch, Y = yaw, Z = roll)
	var control_authority: float = clampf(
		(airspeed / CONTROL_REF_AIRSPEED_MPS) + clampf(cmd.throttle, 0.0, 1.0) * params.prop_wash_factor,
		0.18,
		1.35
	)
	var target_rates := Vector3(
		deg_to_rad(cmd.pitch * params.max_pitch_rate_dps) * control_authority,
		deg_to_rad(-cmd.yaw * params.max_yaw_rate_dps) * control_authority,
		deg_to_rad(-cmd.roll * params.max_roll_rate_dps) * control_authority
	)

	var aero_stability_scale: float = clampf(airspeed / AERO_STABILITY_REF_AIRSPEED_MPS, 0.0, 1.5)
	target_rates.x -= alpha * params.weathervane_pitch_gain * aero_stability_scale
	target_rates.y -= beta * params.weathervane_yaw_gain * aero_stability_scale

	# Aileron adverse yaw + natural banked turn coordination
	target_rates.y += cmd.roll * deg_to_rad(params.max_yaw_rate_dps) * params.adverse_yaw_factor * aero_stability_scale
	if airspeed > MIN_STALL_AIRSPEED_MPS and up.y > 0.1:
		var sin_bank: float = clampf(-right.y, -1.0, 1.0)
		var coord_yaw_rate: float = -(env.gravity_mps2 * sin_bank * up.y) / maxf(airspeed, 6.0)
		target_rates.y += coord_yaw_rate * params.coordinated_turn_gain

	# Smooth post-stall nose-down recovery moment & sideslip-coupled wing drop
	if _is_stalled:
		target_rates.x -= signf(alpha) * stall_penetration * params.stall_pitch_drop_gain
		target_rates.z += clampf(beta * 2.5, -1.0, 1.0) * stall_penetration * params.stall_wing_drop_gain

	# Inertia-scaled exponential rate tracking + Euler gyroscopic coupling (-w x (I * w))
	var inertia := Vector3(
		maxf(params.inertia_diagonal.x, MIN_INERTIA_COMPONENT),
		maxf(params.inertia_diagonal.y, MIN_INERTIA_COMPONENT),
		maxf(params.inertia_diagonal.z, MIN_INERTIA_COMPONENT)
	)
	var cur_w: Vector3 = _state.angular_velocity
	var blend_x: float = 1.0 - exp(-params.angular_response_gain * (REF_INERTIA.x / inertia.x) * dt)
	var blend_y: float = 1.0 - exp(-params.angular_response_gain * (REF_INERTIA.y / inertia.y) * dt)
	var blend_z: float = 1.0 - exp(-params.angular_response_gain * (REF_INERTIA.z / inertia.z) * dt)

	var iw := Vector3(inertia.x * cur_w.x, inertia.y * cur_w.y, inertia.z * cur_w.z)
	var gyro_torque: Vector3 = -cur_w.cross(iw)
	var gyro_delta := Vector3(
		gyro_torque.x / inertia.x,
		gyro_torque.y / inertia.y,
		gyro_torque.z / inertia.z
	) * dt

	var next_ang_vel := Vector3(
		lerpf(cur_w.x, target_rates.x, blend_x),
		lerpf(cur_w.y, target_rates.y, blend_y),
		lerpf(cur_w.z, target_rates.z, blend_z)
	) + gyro_delta

	var ang_accel: Vector3 = (next_ang_vel - cur_w) / dt
	var total_torque := Vector3(
		inertia.x * ang_accel.x,
		inertia.y * ang_accel.y,
		inertia.z * ang_accel.z
	) - gyro_torque

	# Swept 3D physics collider & terrain heightfield contact / crash evaluation
	var ground_contact: bool = false
	var impact_speed: float = 0.0

	if env.swept_hit_detected:
		ground_contact = true
		var hit_normal: Vector3 = env.swept_hit_normal.normalized() if env.swept_hit_normal.length_squared() > 0.01 else Vector3.UP
		var into_hit_speed: float = maxf(0.0, -_state.linear_velocity.dot(hit_normal))
		var is_wall_hit: bool = hit_normal.y < WALL_NORMAL_MAX_Y and airspeed >= WALL_CRASH_SPEED_MPS
		var is_bad_attitude_hit: bool = airspeed >= ATTITUDE_CRASH_AIRSPEED_MPS and (
			up.y < BAD_ATTITUDE_MIN_UP_Y or forward.dot(hit_normal) < NOSE_IN_SIN_THRESHOLD
		)
		impact_speed = maxf(impact_speed, airspeed if is_wall_hit else into_hit_speed)
		next_pos = env.swept_hit_position + hit_normal * AIRFRAME_COLLISION_CLEARANCE_M
		if into_hit_speed >= params.crash_impact_speed_mps or is_wall_hit or is_bad_attitude_hit:
			_is_crashed = true
			_last_impact_speed_mps = maxf(impact_speed, into_hit_speed)
			next_vel = Vector3.ZERO
			next_ang_vel = Vector3.ZERO
		else:
			var vn: float = next_vel.dot(hit_normal)
			if vn < 0.0:
				next_vel -= hit_normal * vn
			next_vel *= maxf(0.0, 1.0 - GROUND_SKID_FRICTION * dt)

	if not _is_crashed and next_pos.y <= env.ground_height_m + AIRFRAME_COLLISION_CLEARANCE_M * 0.5:
		ground_contact = true
		var surf_normal: Vector3 = env.ground_normal.normalized() if env.ground_normal.length_squared() > 0.01 else Vector3.UP
		var into_ground_speed: float = maxf(0.0, -_state.linear_velocity.dot(surf_normal))
		var is_bad_ground_attitude: bool = airspeed >= ATTITUDE_CRASH_AIRSPEED_MPS and (
			up.y < BAD_ATTITUDE_MIN_UP_Y or forward.dot(surf_normal) < NOSE_IN_SIN_THRESHOLD
		)
		impact_speed = maxf(impact_speed, airspeed if is_bad_ground_attitude else into_ground_speed)
		next_pos.y = env.ground_height_m + AIRFRAME_COLLISION_CLEARANCE_M
		if into_ground_speed >= params.crash_impact_speed_mps or is_bad_ground_attitude:
			_is_crashed = true
			_last_impact_speed_mps = maxf(impact_speed, into_ground_speed)
			next_vel = Vector3.ZERO
			next_ang_vel = Vector3.ZERO
		else:
			var vn_ground: float = next_vel.dot(surf_normal)
			if vn_ground < 0.0:
				next_vel -= surf_normal * vn_ground
			if next_vel.y < 0.0:
				next_vel.y = 0.0
			next_vel *= maxf(0.0, 1.0 - GROUND_SKID_FRICTION * dt)

	# Suppress stall lock / nose-drop while skidding along ground so throttled touch-and-go climbs away cleanly
	if ground_contact:
		_is_stalled = false

	var ang_speed: float = next_ang_vel.length()
	var next_basis: Basis = basis
	if ang_speed > 0.0001:
		var world_ang_axis: Vector3 = (basis * next_ang_vel).normalized()
		next_basis = Basis(world_ang_axis, ang_speed * dt) * basis
		next_basis = next_basis.orthonormalized()

	var next_transform := Transform3D(next_basis, next_pos)

	# Update internal state (true airspeed accounts for local wind vector)
	_state.transform = next_transform
	_state.linear_velocity = next_vel
	_state.angular_velocity = next_ang_vel
	_state.airspeed_mps = (next_vel - env.wind_velocity_mps).length()
	_state.altitude_agl_m = maxf(0.0, next_pos.y - env.ground_height_m)
	_state.alpha_rad = alpha
	_state.beta_rad = beta
	_state.g_load = ((accel - Vector3(0.0, -env.gravity_mps2, 0.0)).dot(up)) / maxf(env.gravity_mps2, 0.1)

	out.next_transform = next_transform
	out.next_linear_velocity = next_vel
	out.next_angular_velocity = next_ang_vel
	out.total_force_n = total_force
	out.total_torque_nm = total_torque
	out.is_stalled = _is_stalled
	out.ground_contact = ground_contact
	out.is_crashed = _is_crashed
	out.impact_speed_mps = impact_speed
	return out


func get_telemetry() -> TelemetryPacket:
	var pkt := TelemetryPacket.new()
	pkt.vehicle_type = &"fixed_wing"
	pkt.airspeed_mps = _state.airspeed_mps
	pkt.groundspeed_mps = Vector2(_state.linear_velocity.x, _state.linear_velocity.z).length()
	pkt.altitude_msl_m = _state.transform.origin.y
	pkt.altitude_agl_m = _state.altitude_agl_m
	pkt.vertical_speed_mps = _state.linear_velocity.y
	var euler: Vector3 = _state.get_euler_rad()
	pkt.pitch_deg = rad_to_deg(euler.x)
	pkt.roll_deg = rad_to_deg(-euler.z)
	pkt.heading_deg = fposmod(rad_to_deg(-euler.y), 360.0)
	pkt.alpha_deg = rad_to_deg(_state.alpha_rad)
	pkt.beta_deg = rad_to_deg(_state.beta_rad)
	pkt.g_load = _state.g_load
	pkt.throttle_pct = _last_cmd.throttle * 100.0
	pkt.is_stalled = _is_stalled
	pkt.is_crashed = _is_crashed
	return pkt
