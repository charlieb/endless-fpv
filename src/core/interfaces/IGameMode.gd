class_name IGameMode
extends Node
## Contract for pluggable simulator game modes (FreeFlightMode, RaceTheSunMode).


func get_mode_id() -> StringName:
	return &"base_mode"


func enter(_ctx: SimContext) -> void:
	push_error("IGameMode.enter() must be implemented by subclass.")


func update(_dt: float) -> void:
	push_error("IGameMode.update() must be implemented by subclass.")


func exit() -> void:
	push_error("IGameMode.exit() must be implemented by subclass.")


func get_hud_state() -> Dictionary:
	return {}
