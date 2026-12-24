class_name TestLaneAssist
extends RefCounted
## Headless verification for curved PredictiveLaneEvaluator (turn radius & hysteresis),
## ThreePosFlightAssist (PD rate damping, floor cushion, pilot override), and RaceTheSunMode contracts.

class MockWallTerrain extends ITerrainProvider:
	func sample_height(world_pos: Vector3) -> float:
		# Steep ridge pillar directly ahead in center corridor (abs(x) < 8.0) at z <= -25m
		if world_pos.z <= -25.0 and absf(world_pos.x) < 8.0:
			return 80.0
		return 0.0


class MockRightCliffTerrain extends ITerrainProvider:
	func sample_height(world_pos: Vector3) -> float:
		# Straight ahead along x = 0 is completely clear, but a sheer cliff sits at x >= 16m
		if world_pos.x >= 16.0:
			return 90.0
		return 0.0


class MockCurvedCanyonTerrain extends ITerrainProvider:
	func sample_height(world_pos: Vector3) -> float:
		# S-bend canyon corridor centered at x_center(z) = -0.007 * (z^2) for z in [-60, 0]
		# Outer wall blocks straight ahead and right lanes; only curved LEFT lane stays in the corridor
		var z: float = world_pos.z
		var center_x: float = -0.007 * z * z
		var dist_from_center: float = absf(world_pos.x - center_x)
		if dist_from_center > 14.0:
			return 75.0
		return 0.0


class MockFlatTerrain extends ITerrainProvider:
	func sample_height(_world_pos: Vector3) -> float:
		return 0.0


func run() -> int:
	var passed: bool = true
	var dt: float = 1.0 / 120.0

	# 1. Straight-ahead pillar evasion & lateral routing
	var wall_terrain := MockWallTerrain.new()
	var evaluator := PredictiveLaneEvaluator.new()
	var assist_params := AssistParams.new()

	var state := FlightState.new()
	state.transform = Transform3D(Basis.IDENTITY, Vector3(0.0, 30.0, 0.0))
	state.linear_velocity = Vector3(0.0, 0.0, -30.0)
	state.airspeed_mps = 30.0

	var report: LookaheadReport = evaluator.evaluate(state, wall_terrain, null, assist_params)
	if report.recommended_lane_id == &"CENTER":
		push_error("FAIL: PredictiveLaneEvaluator failed to detect wall ahead in CENTER lane.")
		passed = false
	if report.urgency <= 0.2:
		push_error("FAIL: PredictiveLaneEvaluator urgency too low: %.2f" % report.urgency)
		passed = false

	# 2. Lane-switching hysteresis: tiny bank wobble toward opposite side should NOT flip committed lane
	var initial_lane: StringName = report.recommended_lane_id
	var nudge_sign: float = 1.0 if initial_lane == &"LEFT" else -1.0
	state.transform = Transform3D(Basis(Vector3.FORWARD, deg_to_rad(1.2 * nudge_sign)), Vector3(0.15 * nudge_sign, 30.0, 0.0))
	var second_report: LookaheadReport = evaluator.evaluate(state, wall_terrain, null, assist_params)
	if second_report.recommended_lane_id != initial_lane:
		push_error("FAIL: Hysteresis failed; lane flipped from %s to %s on minor perturbation." % [
			initial_lane, second_report.recommended_lane_id
		])
		passed = false

	# 3. Kinematic turn-radius projection (R = v^2 / (g * tan(bank))):
	# Straight -Z has zero obstacle, but a 45 deg right bank curves CENTER into the cliff at x >= 16m
	evaluator.reset()
	var cliff_terrain := MockRightCliffTerrain.new()
	var banked_state := FlightState.new()
	# Positive rotation around Vector3.FORWARD (-Z) banks right wing down (+45 deg roll)
	banked_state.transform = Transform3D(Basis(Vector3.FORWARD, deg_to_rad(45.0)), Vector3(0.0, 30.0, 0.0))
	banked_state.linear_velocity = Vector3(0.0, 0.0, -30.0)
	banked_state.airspeed_mps = 30.0

	var curved_report: LookaheadReport = evaluator.evaluate(banked_state, cliff_terrain, null, assist_params)
	var expected_r: float = (30.0 * 30.0) / (9.80665 * tan(deg_to_rad(45.0)))
	if absf(curved_report.current_turn_radius_m - expected_r) > 1.0:
		push_error("FAIL: Turn radius mismatch (expected %.2f m, got %.2f m)." % [
			expected_r, curved_report.current_turn_radius_m
		])
		passed = false
	if curved_report.center_hazard_score <= 0.1 or curved_report.recommended_lane_id == &"CENTER":
		push_error("FAIL: Curved CENTER corridor did not detect right cliff along banked turn arc.")
		passed = false

	# 4. ThreePosFlightAssist PD rate damping (level_kd) & Pos 2 floor cushion + pilot override
	var assist := ThreePosFlightAssist.new(assist_params)
	assist.set_position(1) # Pos 1: ANGLE
	var rate_spike_state := FlightState.new()
	rate_spike_state.transform = Transform3D(Basis.IDENTITY, Vector3(0.0, 50.0, 0.0))
	# Rapid right-roll rate (wz < 0 -> right roll) and nose-up pitch rate (wx > 0) at 0 deg attitude error
	rate_spike_state.angular_velocity = Vector3(2.2, 0.0, -2.5)
	var damped_cmd: ControlCommand = assist.evaluate(ControlCommand.new(), rate_spike_state, null, dt)
	if damped_cmd.roll >= -0.05 or damped_cmd.pitch >= -0.05:
		push_error("FAIL: PD derivative term (level_kd) did not oppose angular velocity spike (roll=%.2f, pitch=%.2f)." % [
			damped_cmd.roll, damped_cmd.pitch
		])
		passed = false

	# Pos 2: AGL floor cushion pulls up & boosts throttle when low and sinking
	assist.set_position(2)
	var low_state := FlightState.new()
	low_state.transform = Transform3D(Basis.IDENTITY, Vector3(0.0, 4.0, 0.0))
	low_state.altitude_agl_m = 4.0
	low_state.linear_velocity = Vector3(0.0, -3.5, -24.0)
	var neutral_cmd := ControlCommand.new()
	neutral_cmd.throttle = 0.45
	var cushion_cmd: ControlCommand = assist.evaluate(neutral_cmd, low_state, LookaheadReport.new(), dt)
	if cushion_cmd.pitch <= 0.05 or cushion_cmd.throttle <= 0.45:
		push_error("FAIL: Pos 2 AGL floor cushion did not pull up / boost throttle near ground.")
		passed = false

	# Pos 2: Pilot override authority scales down lane-assist intervention when stick is deflected
	assist.reset_smoothing()
	var high_state := FlightState.new()
	high_state.transform = Transform3D(Basis.IDENTITY, Vector3(0.0, 45.0, 0.0))
	high_state.altitude_agl_m = 45.0
	var mock_lh := LookaheadReport.new()
	mock_lh.urgency = 0.90
	mock_lh.recommended_lane_id = &"LEFT"
	mock_lh.recommended_steer_bias = Vector2(-0.90, 0.15)

	var hands_off_evade: ControlCommand = assist.evaluate(ControlCommand.new(), high_state, mock_lh, dt)
	var full_right_stick := ControlCommand.new()
	full_right_stick.roll = 1.0
	var pilot_override_cmd: ControlCommand = assist.evaluate(full_right_stick, high_state, mock_lh, dt)
	if pilot_override_cmd.roll <= hands_off_evade.roll:
		push_error("FAIL: Pilot stick override did not counteract lane-assist left bank.")
		passed = false

	# 5. Closed-loop 5-second full nose-down stick (-1.0) into Jolt floor collider: verify smooth flare & zero bounce
	var flat_terrain := MockFlatTerrain.new()
	var runner: Node = HeadlessTestRunner.current_runner
	var floor_body: StaticBody3D = null
	var space_state: PhysicsDirectSpaceState3D = null
	if runner != null:
		floor_body = StaticBody3D.new()
		var col := CollisionShape3D.new()
		var box := BoxShape3D.new()
		box.size = Vector3(600.0, 2.0, 600.0)
		col.shape = box
		col.position = Vector3(0.0, -1.0, -150.0) # Top surface at y = 0.0
		floor_body.add_child(col)
		runner.add_child(floor_body)
		space_state = floor_body.get_world_3d().direct_space_state

	var dive_wing := FixedWingFlightModel.new(FixedWingParams.new())
	dive_wing.reset(Transform3D(Basis.IDENTITY, Vector3(0.0, 22.0, 0.0)), Vector3(0.0, 0.0, -25.0))
	var dive_eval := PredictiveLaneEvaluator.new()
	var dive_assist := ThreePosFlightAssist.new(AssistParams.new())
	dive_assist.set_position(2)

	var dive_cmd := ControlCommand.new()
	dive_cmd.throttle = 0.65
	dive_cmd.pitch = -1.0 # Full 100% nose-down stick held into the Jolt floor
	dive_cmd.assist_switch_pos = 2
	var flat_env := EnvironmentSample.new()
	flat_env.ground_height_m = 0.0

	var min_dive_agl: float = INF
	var settled_max_abs_vy: float = 0.0
	var vy_reversals: int = 0
	var prev_vy_sign: float = 0.0

	for step_idx in range(600): # 5.0 seconds at 120 Hz
		var cur_st: FlightState = dive_wing.get_flight_state()
		var lh: LookaheadReport = dive_eval.evaluate(cur_st, flat_terrain, space_state, dive_assist.params)
		var shaped: ControlCommand = dive_assist.evaluate(dive_cmd, cur_st, lh, dt)
		var out: FlightOutput = dive_wing.step(shaped, flat_env, dt)
		min_dive_agl = minf(min_dive_agl, cur_st.altitude_agl_m)
		if out.is_crashed or out.ground_contact:
			push_error("FAIL: Sustained nose-down stick in Assist+ touched ground / crashed.")
			passed = false
			break
		# After initial 2.5s flare-out, check vertical speed stability (no porpoising)
		if step_idx >= 300:
			var vy: float = cur_st.linear_velocity.y
			settled_max_abs_vy = maxf(settled_max_abs_vy, absf(vy))
			if absf(vy) > 0.5:
				var sgn: float = signf(vy)
				if prev_vy_sign != 0.0 and sgn != prev_vy_sign:
					vy_reversals += 1
				prev_vy_sign = sgn

	if min_dive_agl < 3.5:
		push_error("FAIL: Assist+ floor flare dipped too low (min_agl=%.2f m)." % min_dive_agl)
		passed = false
	if settled_max_abs_vy > 1.5 or vy_reversals > 1:
		push_error("FAIL: Assist+ floor hold porpoised/bounced (settled_max_abs_vy=%.2f m/s, reversals=%d)." % [
			settled_max_abs_vy, vy_reversals
		])
		passed = false

	if floor_body != null and runner != null:
		runner.remove_child(floor_body)
		floor_body.free()
	flat_terrain.free()

	# 6. Curved canyon wall trap: outer wall blocks CENTER and RIGHT; only LEFT corridor escapes
	var canyon_terrain := MockCurvedCanyonTerrain.new()
	var canyon_eval := PredictiveLaneEvaluator.new()
	var canyon_state := FlightState.new()
	canyon_state.transform = Transform3D(Basis.IDENTITY, Vector3(0.0, 25.0, 0.0))
	canyon_state.linear_velocity = Vector3(0.0, 0.0, -28.0)
	canyon_state.airspeed_mps = 28.0

	var canyon_report: LookaheadReport = canyon_eval.evaluate(canyon_state, canyon_terrain, null, assist_params)
	if canyon_report.recommended_lane_id != &"LEFT":
		push_error("FAIL: Canyon trap did not select curved LEFT corridor (got %s, center_score=%.2f)." % [
			canyon_report.recommended_lane_id, canyon_report.center_hazard_score
		])
		passed = false
	canyon_terrain.free()

	# 7. Ceiling / overhang trap (physics raycast):
	# Straight ahead is clear terrain, but low ceiling collider at y = 35m blocks CLIMB corridor
	var arch_runner: Node = HeadlessTestRunner.current_runner
	if arch_runner != null:
		var ceiling_body := StaticBody3D.new()
		var ceil_col := CollisionShape3D.new()
		var ceil_box := BoxShape3D.new()
		ceil_box.size = Vector3(100.0, 4.0, 100.0)
		ceil_col.shape = ceil_box
		ceil_col.position = Vector3(0.0, 35.0, -35.0) # Low overhead ceiling ahead
		ceiling_body.add_child(ceil_col)
		arch_runner.add_child(ceiling_body)

		var ceil_space: PhysicsDirectSpaceState3D = ceiling_body.get_world_3d().direct_space_state
		var flat_for_ceil := MockFlatTerrain.new()
		var ceil_eval := PredictiveLaneEvaluator.new()
		var low_ceiling_state := FlightState.new()
		low_ceiling_state.transform = Transform3D(Basis.IDENTITY, Vector3(0.0, 26.0, 0.0))
		low_ceiling_state.linear_velocity = Vector3(0.0, 0.0, -26.0)
		low_ceiling_state.airspeed_mps = 26.0

		var ceil_report: LookaheadReport = ceil_eval.evaluate(low_ceiling_state, flat_for_ceil, ceil_space, assist_params)
		# Find the CLIMB candidate and verify it was flagged hazardous by the physics raycast
		var climb_cand: LookaheadReport.LaneCandidate = null
		for c in ceil_report.candidates:
			if c.lane_id == &"CLIMB":
				climb_cand = c
				break

		if climb_cand == null or climb_cand.hazard_score <= 0.2:
			push_error("FAIL: Ceiling collider trap did not flag CLIMB candidate as hazardous (score=%.2f)." % (
				climb_cand.hazard_score if climb_cand != null else -1.0
			))
			passed = false

		arch_runner.remove_child(ceiling_body)
		ceiling_body.free()
		flat_for_ceil.free()

	# 8. Verify RaceTheSunMode contract progression
	var fw := FixedWingFlightModel.new(FixedWingParams.new())
	fw.reset(state.transform, state.linear_velocity)
	var ctx := SimContext.new()
	ctx.flight_model = fw

	var rts := RaceTheSunMode.new()
	rts.enter(ctx)
	rts.update(1.0)
	var hud: Dictionary = rts.get_hud_state()
	if not hud.has("sun_margin_m") or int(hud["score"]) <= 0:
		push_error("FAIL: RaceTheSunMode did not update score/margin cleanly.")
		passed = false

	wall_terrain.free()
	cliff_terrain.free()
	rts.free()
	return 0 if passed else 1
