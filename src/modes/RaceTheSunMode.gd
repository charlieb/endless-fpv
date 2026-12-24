class_name RaceTheSunMode
extends IGameMode
## Race the Sun mode: fly north (-Z) ahead of an advancing shadow terminator while building score.

var terminator_speed_mps: float = 24.0
var initial_lead_m: float = 160.0
var proximity_bonus_agl_m: float = 12.0

var _ctx: SimContext
var _terminator_z: float = 160.0
var _distance_m: float = 0.0
var _score: float = 0.0
var _best_score: float = 0.0
var _is_darkness_overtaken: bool = false


func get_mode_id() -> StringName:
	return &"race_the_sun"


func enter(ctx: SimContext) -> void:
	_ctx = ctx
	reset_run()


func reset_run() -> void:
	_terminator_z = initial_lead_m
	_distance_m = 0.0
	_score = 0.0
	_is_darkness_overtaken = false


func update(dt: float) -> void:
	if _ctx == null or _ctx.flight_model == null or _is_darkness_overtaken:
		return

	var state: FlightState = _ctx.flight_model.get_flight_state()
	# Aircraft progresses along -Z
	_terminator_z -= terminator_speed_mps * dt
	var margin_m: float = _terminator_z - state.transform.origin.z

	_distance_m = maxf(_distance_m, -state.transform.origin.z)
	var speed_mult: float = clampf(state.airspeed_mps / 20.0, 0.5, 3.0)
	var prox_mult: float = 1.75 if state.altitude_agl_m <= proximity_bonus_agl_m else 1.0
	_score += state.airspeed_mps * speed_mult * prox_mult * dt

	if margin_m <= 0.0:
		_is_darkness_overtaken = true
		_best_score = maxf(_best_score, _score)
		SimEventBus.run_finished.emit(get_mode_id(), get_hud_state())


func exit() -> void:
	_ctx = null


func get_hud_state() -> Dictionary:
	var margin_m: float = 0.0
	if _ctx != null and _ctx.flight_model != null:
		margin_m = maxf(0.0, _terminator_z - _ctx.flight_model.get_flight_state().transform.origin.z)
	return {
		"mode": "RACE THE SUN",
		"score": int(_score),
		"best_score": int(_best_score),
		"distance_m": int(_distance_m),
		"sun_margin_m": snappedf(margin_m, 0.1),
		"overtaken": _is_darkness_overtaken,
	}
