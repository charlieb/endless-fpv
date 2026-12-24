class_name LookaheadReport
extends RefCounted
## Result of predictive trajectory/corridor evaluation for lane-assist and OSD warnings.

class LaneCandidate extends RefCounted:
	var lane_id: StringName = &"CENTER"
	var steer_bias: Vector2 = Vector2.ZERO # x = roll bias [-1, 1], y = pitch bias [-1, 1]
	var min_clearance_m: float = INF
	var time_to_impact_s: float = INF
	var hazard_score: float = 0.0 # 0.0 = clear, >= 1.0 = imminent impact
	var turn_radius_m: float = INF
	var sample_points: PackedVector3Array = PackedVector3Array()

var horizon_seconds: float = 2.5
var current_turn_radius_m: float = INF
var center_hazard_score: float = 0.0
var center_min_clearance_m: float = INF
var recommended_lane_id: StringName = &"CENTER"
var recommended_steer_bias: Vector2 = Vector2.ZERO
var urgency: float = 0.0 # [0.0, 1.0] blend factor for corrective assist
var candidates: Array[LaneCandidate] = []
