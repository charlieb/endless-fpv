class_name PredictiveLaneEvaluator
extends RefCounted
## Projects kinematic curved forward corridors (R = v^2 / (g * tan(bank))) against terrain
## heightfields and 3D physics obstacles, with activation and lane-switching hysteresis (Rule C).

const GRAVITY_MPS2: float = 9.80665
const MIN_EVAL_SPEED_MPS: float = 12.0
const MAX_KINEMATIC_BANK_RAD: float = deg_to_rad(78.0)
const MIN_CURVATURE_INV_M: float = 0.00002
const ARC_STEPS: int = 8
const ROLL_ENTRY_TAU_S: float = 0.20
const PITCH_ENTRY_TAU_S: float = 0.20
const DEFAULT_LAT_PROBE_M: float = 11.0
const ENTER_HAZARD_THRESHOLD: float = 0.06
const EXIT_HAZARD_THRESHOLD: float = 0.025
const TIE_EPSILON: float = 0.02

var _committed_lane_id: StringName = &"CENTER"
var _active_evasion: bool = false


func reset() -> void:
	_committed_lane_id = &"CENTER"
	_active_evasion = false


func get_committed_lane_id() -> StringName:
	return _committed_lane_id


func evaluate(
	state: FlightState,
	terrain: ITerrainProvider,
	space_state: PhysicsDirectSpaceState3D,
	params: AssistParams,
	exclude_rids: Array[RID] = []
) -> LookaheadReport:
	var report := LookaheadReport.new()
	if state == null or params == null:
		return report

	var origin: Vector3 = state.transform.origin
	var vel_vec: Vector3 = state.linear_velocity
	var speed: float = maxf(maxf(state.airspeed_mps, vel_vec.length()), MIN_EVAL_SPEED_MPS)
	var vel_dir: Vector3 = vel_vec.normalized() if vel_vec.length_squared() > 1.0 else (-state.transform.basis.z).normalized()

	var horizon_s: float = maxf(params.lookahead_horizon_s, params.min_lookahead_dist_m / speed)
	var total_arc_m: float = speed * horizon_s
	report.horizon_seconds = horizon_s

	# Initial climb angle & horizontal velocity frame
	var gamma_0: float = asin(clampf(vel_dir.y, -0.92, 0.92))
	var horiz_proj := Vector3(vel_dir.x, 0.0, vel_dir.z)
	var horiz_fwd: Vector3
	if horiz_proj.length_squared() > 0.001:
		horiz_fwd = horiz_proj.normalized()
	else:
		var basis_fwd: Vector3 = -state.transform.basis.z
		horiz_fwd = Vector3(basis_fwd.x, 0.0, basis_fwd.z).normalized()
		if horiz_fwd.length_squared() < 0.001:
			horiz_fwd = Vector3.FORWARD
	var horiz_right: Vector3 = horiz_fwd.cross(Vector3.UP).normalized()

	# Current bank angle (positive = right wing down -> positive right-hand turn curvature)
	var euler: Vector3 = state.get_euler_rad()
	var bank_rad: float = clampf(-euler.z, -MAX_KINEMATIC_BANK_RAD, MAX_KINEMATIC_BANK_RAD)
	var center_kappa: float = (GRAVITY_MPS2 * tan(bank_rad)) / (speed * speed)
	report.current_turn_radius_m = (1.0 / absf(center_kappa)) if absf(center_kappa) > MIN_CURVATURE_INV_M else INF

	# Kinematic lane targets parameterized by AssistParams
	var lat_scale: float = clampf(params.lateral_probe_offset_m / DEFAULT_LAT_PROBE_M, 0.40, 1.50)
	var evade_bank_rad: float = deg_to_rad(clampf(params.max_bank_deg * lat_scale, 20.0, 74.0))
	var climb_gamma_delta: float = deg_to_rad(clampf(params.vertical_probe_offset_m * 2.8, 8.0, params.max_pitch_deg * 0.85))
	var dive_gamma_delta: float = -deg_to_rad(clampf(params.vertical_probe_offset_m * 2.1, 6.0, params.max_pitch_deg * 0.70))
	var level_roll_bias: float = clampf(-bank_rad * 0.85, -0.55, 0.55)

	var lane_specs: Array[Dictionary] = [
		{
			"id": &"CENTER",
			"target_bank": bank_rad,
			"roll_tau": 0.0,
			"target_gamma": gamma_0,
			"pitch_tau": 0.0,
			"lat_probe": 0.0,
			"vert_probe": 0.0,
			"bias": Vector2.ZERO,
		},
		{
			"id": &"LEFT",
			"target_bank": -evade_bank_rad,
			"roll_tau": ROLL_ENTRY_TAU_S,
			"target_gamma": maxf(gamma_0, deg_to_rad(2.5)),
			"pitch_tau": PITCH_ENTRY_TAU_S,
			"lat_probe": -params.lateral_probe_offset_m * 0.35,
			"vert_probe": 0.0,
			"bias": Vector2(-0.90, 0.18),
		},
		{
			"id": &"RIGHT",
			"target_bank": evade_bank_rad,
			"roll_tau": ROLL_ENTRY_TAU_S,
			"target_gamma": maxf(gamma_0, deg_to_rad(2.5)),
			"pitch_tau": PITCH_ENTRY_TAU_S,
			"lat_probe": params.lateral_probe_offset_m * 0.35,
			"vert_probe": 0.0,
			"bias": Vector2(0.90, 0.18),
		},
		{
			"id": &"CLIMB",
			"target_bank": 0.0,
			"roll_tau": ROLL_ENTRY_TAU_S,
			"target_gamma": clampf(maxf(gamma_0 + climb_gamma_delta, climb_gamma_delta), -deg_to_rad(10.0), deg_to_rad(params.max_pitch_deg * 0.90)),
			"pitch_tau": PITCH_ENTRY_TAU_S,
			"lat_probe": 0.0,
			"vert_probe": params.vertical_probe_offset_m * 0.30,
			"bias": Vector2(level_roll_bias, 0.95),
		},
		{
			"id": &"DIVE",
			"target_bank": 0.0,
			"roll_tau": ROLL_ENTRY_TAU_S,
			"target_gamma": clampf(minf(gamma_0 + dive_gamma_delta, dive_gamma_delta), -deg_to_rad(params.max_pitch_deg * 0.80), deg_to_rad(5.0)),
			"pitch_tau": PITCH_ENTRY_TAU_S,
			"lat_probe": 0.0,
			"vert_probe": -params.vertical_probe_offset_m * 0.25,
			"bias": Vector2(level_roll_bias, -0.65),
		},
	]

	var step_dt: float = horizon_s / float(ARC_STEPS)
	var wingtip_probe_m: float = minf(params.clearance_margin_m * 0.45, 2.5)
	var best_candidate: LookaheadReport.LaneCandidate = null
	var committed_candidate: LookaheadReport.LaneCandidate = null

	for spec in lane_specs:
		var cand := _evaluate_curved_lane(
			spec,
			origin,
			horiz_fwd,
			horiz_right,
			speed,
			bank_rad,
			gamma_0,
			step_dt,
			horizon_s,
			total_arc_m,
			wingtip_probe_m,
			terrain,
			space_state,
			params,
			exclude_rids
		)
		report.candidates.append(cand)

		if cand.lane_id == &"CENTER":
			report.center_hazard_score = cand.hazard_score
			report.center_min_clearance_m = cand.min_clearance_m
			continue

		if cand.lane_id == _committed_lane_id:
			committed_candidate = cand

		if _is_better_evasion_candidate(cand, best_candidate, bank_rad, params.clearance_margin_m):
			best_candidate = cand

	# Activation / release urgency hysteresis on CENTER corridor
	var trigger_threshold: float = EXIT_HAZARD_THRESHOLD if _active_evasion else ENTER_HAZARD_THRESHOLD
	if report.center_hazard_score < trigger_threshold or best_candidate == null:
		_active_evasion = false
		_committed_lane_id = &"CENTER"
		report.recommended_lane_id = &"CENTER"
		report.recommended_steer_bias = Vector2.ZERO
		report.urgency = 0.0
		return report

	# Lane-switching hysteresis: remain committed unless another lane is significantly safer
	_active_evasion = true
	if committed_candidate != null and committed_candidate.lane_id != best_candidate.lane_id:
		var significantly_safer: bool = (
			best_candidate.hazard_score + params.lane_switch_hysteresis < committed_candidate.hazard_score
		)
		var committed_blocked_while_other_clear: bool = (
			committed_candidate.hazard_score > 0.35 and best_candidate.hazard_score <= TIE_EPSILON
		)
		if not significantly_safer and not committed_blocked_while_other_clear:
			best_candidate = committed_candidate

	_committed_lane_id = best_candidate.lane_id
	report.recommended_lane_id = best_candidate.lane_id
	report.recommended_steer_bias = best_candidate.steer_bias
	report.urgency = clampf(report.center_hazard_score, 0.0, 1.0)
	return report


func _evaluate_curved_lane(
	spec: Dictionary,
	origin: Vector3,
	init_horiz_fwd: Vector3,
	init_horiz_right: Vector3,
	speed: float,
	init_bank_rad: float,
	init_gamma_rad: float,
	step_dt: float,
	horizon_s: float,
	_total_arc_m: float,
	wingtip_probe_m: float,
	terrain: ITerrainProvider,
	space_state: PhysicsDirectSpaceState3D,
	params: AssistParams,
	exclude_rids: Array[RID]
) -> LookaheadReport.LaneCandidate:
	var cand := LookaheadReport.LaneCandidate.new()
	cand.lane_id = spec["id"]
	cand.steer_bias = spec["bias"]

	var target_bank: float = clampf(float(spec["target_bank"]), -MAX_KINEMATIC_BANK_RAD, MAX_KINEMATIC_BANK_RAD)
	var roll_tau: float = float(spec["roll_tau"])
	var target_gamma: float = float(spec["target_gamma"])
	var pitch_tau: float = float(spec["pitch_tau"])
	var lat_probe: float = float(spec["lat_probe"])
	var vert_probe: float = float(spec["vert_probe"])

	var target_kappa: float = (GRAVITY_MPS2 * tan(target_bank)) / (speed * speed)
	cand.turn_radius_m = (1.0 / absf(target_kappa)) if absf(target_kappa) > MIN_CURVATURE_INV_M else INF

	var cur_pos: Vector3 = origin
	var cur_fwd: Vector3 = init_horiz_fwd
	var cur_right: Vector3 = init_horiz_right
	var cur_bank: float = init_bank_rad
	var cur_gamma: float = init_gamma_rad

	cand.sample_points.append(origin)

	var min_ground_clearance: float = INF
	var min_obs_clearance: float = INF
	var first_impact_frac: float = 1.0
	var accum_violation: float = 0.0
	var ray_blocked: bool = false

	var prev_sample_pt: Vector3 = origin

	for i in range(1, ARC_STEPS + 1):
		var u: float = float(i) / float(ARC_STEPS)

		if roll_tau > 0.001:
			cur_bank = lerpf(cur_bank, target_bank, 1.0 - exp(-step_dt / roll_tau))
		else:
			cur_bank = target_bank

		if pitch_tau > 0.001:
			cur_gamma = lerpf(cur_gamma, target_gamma, 1.0 - exp(-step_dt / pitch_tau))
		else:
			cur_gamma = target_gamma

		var ds_horiz: float = speed * cos(cur_gamma) * step_dt
		var dy: float = speed * sin(cur_gamma) * step_dt
		var kappa: float = (GRAVITY_MPS2 * tan(cur_bank)) / (speed * speed)

		if absf(kappa) > MIN_CURVATURE_INV_M:
			var d_psi: float = kappa * ds_horiz
			var d_fwd: float = sin(d_psi) / kappa
			var d_right: float = (1.0 - cos(d_psi)) / kappa
			cur_pos += cur_fwd * d_fwd + cur_right * d_right + Vector3(0.0, dy, 0.0)
			cur_fwd = (cur_fwd * cos(d_psi) + cur_right * sin(d_psi)).normalized()
			cur_right = cur_fwd.cross(Vector3.UP).normalized()
		else:
			cur_pos += cur_fwd * ds_horiz + Vector3(0.0, dy, 0.0)

		var sample_pt: Vector3 = cur_pos + cur_right * (lat_probe * u) + Vector3(0.0, vert_probe * u, 0.0)
		cand.sample_points.append(sample_pt)

		# 1. Terrain height & lateral wingtip clearance sampling along the curved corridor
		if terrain != null:
			var h_c: float = terrain.sample_height(sample_pt)
			var h_l: float = terrain.sample_height(sample_pt - cur_right * wingtip_probe_m)
			var h_r: float = terrain.sample_height(sample_pt + cur_right * wingtip_probe_m)
			var ground_y: float = maxf(h_c, maxf(h_l, h_r))
			var g_clear: float = sample_pt.y - ground_y
			if g_clear < min_ground_clearance:
				min_ground_clearance = g_clear
			if g_clear < params.clearance_margin_m:
				first_impact_frac = minf(first_impact_frac, u)
				var step_deficit: float = clampf(1.0 - (g_clear / maxf(params.clearance_margin_m, 0.1)), 0.0, 2.0)
				var step_weight: float = lerpf(1.35, 0.55, u)
				accum_violation += (step_deficit * step_weight) / float(ARC_STEPS)

		# 2. Piecewise 3D physics raycast along curved chord segment (catches walls, overhangs, ceilings)
		if space_state != null and not ray_blocked:
			var query := PhysicsRayQueryParameters3D.create(prev_sample_pt, sample_pt)
			query.exclude = exclude_rids
			query.hit_from_inside = true
			var hit: Dictionary = space_state.intersect_ray(query)
			if not hit.is_empty():
				ray_blocked = true
				var hit_pos: Vector3 = hit["position"]
				var seg_len: float = maxf(prev_sample_pt.distance_to(sample_pt), 0.01)
				var seg_frac: float = clampf(prev_sample_pt.distance_to(hit_pos) / seg_len, 0.0, 1.0)
				var impact_u: float = (float(i - 1) + seg_frac) / float(ARC_STEPS)
				min_obs_clearance = 0.0
				first_impact_frac = minf(first_impact_frac, impact_u)
				accum_violation += (1.0 - impact_u) * lerpf(1.40, 0.60, impact_u)

		prev_sample_pt = sample_pt

	cand.min_clearance_m = minf(min_ground_clearance, min_obs_clearance)
	if cand.min_clearance_m < params.clearance_margin_m:
		cand.time_to_impact_s = first_impact_frac * horizon_s
		var peak_deficit: float = clampf(
			1.0 - (cand.min_clearance_m / maxf(params.clearance_margin_m, 0.1)),
			0.0,
			1.5
		)
		# Smoothly taper urgency to 0 at the far horizon edge (first_impact_frac -> 1.0)
		# so grazing rays never cause binary on/off urgency jumps.
		var horizon_closeness: float = clampf(1.04 - first_impact_frac, 0.0, 1.0)
		var proximity_urgency: float = pow(horizon_closeness, 1.25) * 1.35
		cand.hazard_score = peak_deficit * proximity_urgency * 0.65 + accum_violation * 0.75
	else:
		cand.hazard_score = 0.0

	# Safety penalty against diving when already low over terrain
	if cand.lane_id == &"DIVE" and min_ground_clearance < params.min_safe_agl_m * 1.6:
		cand.hazard_score += 0.45

	return cand


func _is_better_evasion_candidate(
	cand: LookaheadReport.LaneCandidate,
	current_best: LookaheadReport.LaneCandidate,
	bank_rad: float,
	clearance_margin_m: float
) -> bool:
	if current_best == null:
		return true

	if absf(cand.hazard_score - current_best.hazard_score) > TIE_EPSILON:
		return cand.hazard_score < current_best.hazard_score

	# Cap open-sky clearance bonus so wide-open lateral turns tie-break smoothly by minimal roll change
	var clearance_cap: float = maxf(clearance_margin_m * 4.0, 20.0)
	var cand_eff_clear: float = minf(cand.min_clearance_m, clearance_cap)
	var best_eff_clear: float = minf(current_best.min_clearance_m, clearance_cap)
	if absf(cand_eff_clear - best_eff_clear) > 0.75:
		return cand_eff_clear > best_eff_clear

	var cand_bank_align: float = bank_rad * cand.steer_bias.x
	var best_bank_align: float = bank_rad * current_best.steer_bias.x
	return cand_bank_align > best_bank_align + 0.01
