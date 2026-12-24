class_name StandardFpvPipeline
extends IRenderingPipeline
## Default crisp digital/HD FPV rendering pipeline implementing IRenderingPipeline.

var _world_env: WorldEnvironment


func get_pipeline_id() -> StringName:
	return &"digital_hd_fpv"


func apply_pipeline(_config: Resource, camera: Camera3D) -> void:
	teardown()
	if camera != null:
		camera.fov = 96.0
		camera.far = 16000.0

	_world_env = WorldEnvironment.new()
	_world_env.name = "FpvWorldEnvironment"
	var env := Environment.new()
	var sky := Sky.new()
	var sky_mat := ProceduralSkyMaterial.new()
	sky_mat.sky_top_color = Color(0.11, 0.30, 0.65)
	sky_mat.sky_horizon_color = Color(0.68, 0.80, 0.92)
	sky_mat.ground_horizon_color = Color(0.56, 0.66, 0.76)
	sky_mat.ground_bottom_color = Color(0.18, 0.22, 0.24)
	sky.sky_material = sky_mat
	env.background_mode = Environment.BG_SKY
	env.sky = sky
	env.ambient_light_source = Environment.AMBIENT_SOURCE_SKY
	env.ambient_light_sky_contribution = 0.85
	env.tonemap_mode = Environment.TONE_MAPPER_ACES

	# High-altitude Alpine aerial perspective separating 1km, 5km, and 14km peaks
	env.fog_enabled = true
	env.fog_light_color = Color(0.70, 0.82, 0.95)
	env.fog_density = 0.000085
	env.fog_aerial_perspective = 0.65
	env.fog_sky_affect = 0.08

	_world_env.environment = env
	add_child(_world_env)


func teardown() -> void:
	if _world_env != null and is_instance_valid(_world_env):
		_world_env.queue_free()
		_world_env = null
