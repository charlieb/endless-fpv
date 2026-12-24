class_name FreeFlightMode
extends IGameMode
## Open free-flight mode supporting instant reset and live parameter tuning.

var _ctx: SimContext
var _elapsed_s: float = 0.0


func get_mode_id() -> StringName:
	return &"free_flight"


func enter(ctx: SimContext) -> void:
	_ctx = ctx
	_elapsed_s = 0.0
	if not SimEventBus.aircraft_reset.is_connected(_on_aircraft_reset):
		SimEventBus.aircraft_reset.connect(_on_aircraft_reset)


func update(dt: float) -> void:
	_elapsed_s += dt


func exit() -> void:
	if SimEventBus.aircraft_reset.is_connected(_on_aircraft_reset):
		SimEventBus.aircraft_reset.disconnect(_on_aircraft_reset)
	_ctx = null


func get_hud_state() -> Dictionary:
	return {
		"mode": "FREE FLIGHT",
		"elapsed_s": snappedf(_elapsed_s, 0.1),
	}


func _on_aircraft_reset(_spawn_transform: Transform3D) -> void:
	_elapsed_s = 0.0
