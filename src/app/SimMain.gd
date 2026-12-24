class_name SimMain
extends Node3D
## Top-level simulation orchestrator wiring interfaces without vehicle-specific coupling.

const DEFAULT_AIRCRAFT_PRESET_PATH: String = "res://data/aircraft/default_wing.tres"
const DEFAULT_ASSIST_PRESET_PATH: String = "res://data/assist_profiles/default_assist.tres"
const DEFAULT_SPAWN_TRANSFORM := Transform3D(Basis.IDENTITY, Vector3(0.0, 55.0, 0.0))
const DEFAULT_SPAWN_VELOCITY := Vector3(0.0, 0.0, -24.0)
const DEFAULT_CAMERA_OFFSET := Vector3(0.0, 0.12, -0.35)
const DEFAULT_CAMERA_UPTILT_DEG: float = -2.0
const DEFAULT_SUN_ROTATION_DEG := Vector3(-34.0, 32.0, 0.0)
const MAIN_MENU_SCENE_PATH: String = "res://src/ui/MainMenu.tscn"

@export_file("*.tres") var aircraft_preset_path: String = DEFAULT_AIRCRAFT_PRESET_PATH
@export_file("*.tres") var assist_preset_path: String = DEFAULT_ASSIST_PRESET_PATH
@export var spawn_transform: Transform3D = DEFAULT_SPAWN_TRANSFORM
@export var spawn_velocity: Vector3 = DEFAULT_SPAWN_VELOCITY

var flight_model: IFlightModel
var assist_controller: IAssistController
var lane_evaluator: PredictiveLaneEvaluator
var active_mode: IGameMode

var world_manager: WorldManager
var input_router: InputCommandRouter
var aircraft_rig: Node3D
var fpv_camera: Camera3D
var sun_light: DirectionalLight3D
var fpv_osd: FpvOsd
var tuner_panel: RuntimeTunerPanel

var _aircraft_params: Resource
var _assist_params: Resource
var _terrain_params: Resource
var _active_ctx: SimContext


func _ready() -> void:
	if _aircraft_params == null and not aircraft_preset_path.is_empty():
		_aircraft_params = load(aircraft_preset_path)
	if _assist_params == null and not assist_preset_path.is_empty():
		_assist_params = load(assist_preset_path)
	if _terrain_params == null:
		_terrain_params = ArchipelagoConfig.new()

	_build_scene_nodes()

	if assist_controller == null:
		assist_controller = ThreePosFlightAssist.new()
	if _assist_params != null:
		assist_controller.apply_params(_assist_params)
	assist_controller.set_position(0) # MVP boots directly into clean Acro (Pos 0 pass-through)

	if lane_evaluator == null:
		lane_evaluator = PredictiveLaneEvaluator.new()

	world_manager.swap_terrain(ArchipelagoTerrain.new(), _terrain_params)
	world_manager.swap_rendering_pipeline(StandardFpvPipeline.new(), fpv_camera)
	_sync_spawn_from_terrain()

	var initial_model: IFlightModel = flight_model if flight_model != null else FixedWingFlightModel.new()
	swap_flight_model(initial_model, _aircraft_params)

	if active_mode == null:
		switch_mode(FreeFlightMode.new())

	_render_hud(&"none")
	_print_controls_help()


func _print_controls_help() -> void:
	print("=== Keyboard Controls (Mode 2) ===")
	print("  Left Stick  (WASD)   : W/S = Throttle, A/D = Yaw (Rudder)")
	print("  Right Stick (Arrows) : Up/Down = Pitch (Down=Up, Up=Down), Left/Right = Roll")
	print("  Flight Assist Switch : 1 = Acro (Pos 0), 2 = Stabilized (Pos 1), 3 = Assist+ (Pos 2)")
	print("  Shortcuts            : O = Demo Autopilot, R = Reset, N = New Random World, ` = Tuner, M = Mode")
	print("=== Input Diagnostics ===")
	var joypads: Array[int] = Input.get_connected_joypads()
	if joypads.is_empty():
		print("  Connected joypads: NONE (using keyboard fallback)")
	else:
		for joy_id in joypads:
			print("  Joypad[%d]: name='%s' guid='%s'" % [joy_id, Input.get_joy_name(joy_id), Input.get_joy_guid(joy_id)])
	if input_router != null:
		var prof: InputProfile = input_router.get_active_profile()
		if prof != null:
			print("  Active profile: '%s' (roll=%d pitch=%d thr=%d yaw=%d sw=%d)" % [
				prof.profile_name, prof.roll_axis, prof.pitch_axis, prof.throttle_axis, prof.yaw_axis, prof.assist_switch_axis
			])
	print("==================================")


func _build_scene_nodes() -> void:
	world_manager = WorldManager.new()
	world_manager.name = "WorldManager"
	add_child(world_manager)

	input_router = InputCommandRouter.new()
	input_router.name = "InputCommandRouter"
	add_child(input_router)

	sun_light = DirectionalLight3D.new()
	sun_light.name = "SunLight"
	sun_light.rotation_degrees = DEFAULT_SUN_ROTATION_DEG
	sun_light.shadow_enabled = true
	sun_light.directional_shadow_max_distance = 1400.0
	add_child(sun_light)

	aircraft_rig = Node3D.new()
	aircraft_rig.name = "AircraftRig"
	add_child(aircraft_rig)

	fpv_camera = Camera3D.new()
	fpv_camera.name = "FpvCamera"
	fpv_camera.position = DEFAULT_CAMERA_OFFSET
	fpv_camera.rotation_degrees = Vector3(DEFAULT_CAMERA_UPTILT_DEG, 0.0, 0.0)
	fpv_camera.current = true
	aircraft_rig.add_child(fpv_camera)

	var hud_layer := CanvasLayer.new()
	hud_layer.name = "HudLayer"
	add_child(hud_layer)

	fpv_osd = FpvOsd.new()
	fpv_osd.name = "FpvOsd"
	hud_layer.add_child(fpv_osd)

	tuner_panel = RuntimeTunerPanel.new()
	tuner_panel.name = "RuntimeTunerPanel"
	hud_layer.add_child(tuner_panel)


func _unhandled_key_input(event: InputEvent) -> void:
	if event is InputEventKey:
		var key_ev := event as InputEventKey
		if key_ev.pressed and not key_ev.echo:
			if key_ev.keycode == KEY_N:
				if world_manager != null:
					world_manager.regenerate_world(_terrain_params)
					_sync_spawn_from_terrain()
				reset_aircraft()
			elif key_ev.keycode == KEY_ESCAPE:
				get_tree().change_scene_to_file(MAIN_MENU_SCENE_PATH)


func _sync_spawn_from_terrain() -> void:
	if world_manager != null:
		spawn_transform = world_manager.get_terrain_spawn_transform(DEFAULT_SPAWN_TRANSFORM)
		spawn_velocity = world_manager.get_terrain_spawn_velocity(DEFAULT_SPAWN_VELOCITY)


func _physics_process(dt: float) -> void:
	if flight_model == null:
		return

	var state: FlightState = flight_model.get_flight_state()
	if world_manager != null:
		state.corridor_center_x = world_manager.sample_corridor_center_x(state.transform.origin.z - 220.0)
	input_router.update_flight_state(state)

	var raw_cmd: ControlCommand = input_router.poll_command(dt)
	if raw_cmd.reset_triggered:
		reset_aircraft()
		_render_hud(raw_cmd.source_id)
		return

	var space_state: PhysicsDirectSpaceState3D = get_world_3d().direct_space_state if get_world_3d() != null else null
	var final_cmd: ControlCommand = raw_cmd
	var lookahead := LookaheadReport.new()
	if assist_controller != null:
		assist_controller.set_position(raw_cmd.assist_switch_pos)
		if assist_controller.get_position() > 0 and lane_evaluator != null and _assist_params is AssistParams:
			lookahead = lane_evaluator.evaluate(
				state,
				world_manager.active_terrain,
				space_state,
				_assist_params as AssistParams
			)
		final_cmd = assist_controller.evaluate(raw_cmd, state, lookahead, dt)

	var predicted_pos: Vector3 = state.transform.origin + state.linear_velocity * dt + Vector3(0.0, -0.10, 0.0)
	var env: EnvironmentSample = world_manager.sample_environment(state.transform.origin, predicted_pos, space_state)

	var output: FlightOutput = flight_model.step(final_cmd, env, dt)
	aircraft_rig.global_transform = output.next_transform
	world_manager.update_streaming(output.next_transform.origin)

	if active_mode != null:
		active_mode.update(dt)

	_render_hud(raw_cmd.source_id, lookahead)


func swap_flight_model(new_model: IFlightModel, params: Resource = null) -> void:
	flight_model = new_model
	if params != null:
		_aircraft_params = params
	if flight_model != null and _aircraft_params != null:
		flight_model.apply_params(_aircraft_params)
	if _active_ctx != null:
		_active_ctx.flight_model = flight_model
	_rebind_tuner()
	reset_aircraft()


func apply_aircraft_preset(params: Resource) -> void:
	_aircraft_params = params
	if flight_model != null and _aircraft_params != null:
		flight_model.apply_params(_aircraft_params)
	_rebind_tuner()


func apply_assist_preset(params: Resource) -> void:
	_assist_params = params
	if assist_controller != null and _assist_params != null:
		assist_controller.apply_params(_assist_params)
	_rebind_tuner()


func _rebind_tuner() -> void:
	if tuner_panel == null:
		return
	var terrain_cb := Callable()
	if world_manager != null:
		terrain_cb = world_manager.notify_terrain_config_mutated
	tuner_panel.bind_params(
		_aircraft_params,
		_assist_params,
		flight_model,
		assist_controller,
		input_router,
		null,
		fpv_camera,
		_terrain_params,
		terrain_cb
	)


func reset_aircraft() -> void:
	if flight_model != null:
		flight_model.reset(spawn_transform, spawn_velocity)
	if lane_evaluator != null:
		lane_evaluator.reset()
	if assist_controller != null and assist_controller.has_method("reset_smoothing"):
		assist_controller.call("reset_smoothing")
	if aircraft_rig != null:
		aircraft_rig.global_transform = spawn_transform
	if world_manager != null:
		world_manager.update_streaming(spawn_transform.origin)
	SimEventBus.aircraft_reset.emit(spawn_transform)


func switch_mode(new_mode: IGameMode) -> void:
	if active_mode != null and is_instance_valid(active_mode):
		active_mode.exit()
		remove_child(active_mode)
		active_mode.queue_free()

	active_mode = new_mode
	add_child(active_mode)

	_active_ctx = SimContext.new()
	_active_ctx.flight_model = flight_model
	_active_ctx.assist_controller = assist_controller
	_active_ctx.world_manager = world_manager
	_active_ctx.input_router = input_router
	_active_ctx.aircraft_node = aircraft_rig
	_active_ctx.fpv_camera = fpv_camera
	_active_ctx.sun_light = sun_light
	active_mode.enter(_active_ctx)


func _render_hud(source_id: StringName, lookahead: LookaheadReport = null) -> void:
	if fpv_osd == null or flight_model == null:
		return

	var pkt: TelemetryPacket = flight_model.get_telemetry()
	if assist_controller != null:
		pkt.assist_mode_index = assist_controller.get_position()
		pkt.assist_mode_label = assist_controller.get_position_label()
	if lookahead != null:
		pkt.lane_warning_level = lookahead.urgency
		pkt.active_evasion_lane = lookahead.recommended_lane_id
		pkt.lane_steer_bias = lookahead.recommended_steer_bias
		pkt.lane_min_clearance_m = lookahead.center_min_clearance_m

	var hud_dict: Dictionary = active_mode.get_hud_state() if active_mode != null else {}
	fpv_osd.render_telemetry(pkt, hud_dict, source_id)
