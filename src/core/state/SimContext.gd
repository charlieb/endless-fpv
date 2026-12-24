class_name SimContext
extends RefCounted
## Context object passed to IGameMode.enter() to avoid tight scene-tree coupling.

var flight_model: IFlightModel
var assist_controller: IAssistController
var world_manager: WorldManager
var input_router: InputCommandRouter
var aircraft_node: Node3D
var fpv_camera: Camera3D
var sun_light: DirectionalLight3D
