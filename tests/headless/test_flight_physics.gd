class_name TestFlightPhysics
extends RefCounted
## Headless verification for 6-DOF FixedWingFlightModel (inertia, stall, wind, collision/crash),
## ProceduralRidgeTerrain Jolt StaticBody3D collider, and ThreePosFlightAssist baseline.


func run() -> int:
	var passed: bool = true
	var dt: float = 1.0 / 120.0

	# 1. Fixed-wing cruise lift & forward motion
	var params := FixedWingParams.new()
	var model := FixedWingFlightModel.new(params)
	model.reset(Transform3D(Basis.IDENTITY, Vector3(0.0, 100.0, 0.0)), Vector3(0.0, 0.0, -25.0))

	var cmd := ControlCommand.new()
	cmd.throttle = 0.65
	var env := EnvironmentSample.new()
	env.ground_height_m = 0.0

	for _i in range(120):
		model.step(cmd, env, dt)

	var state: FlightState = model.get_flight_state()
	if state.transform.origin.z >= -15.0:
		push_error("FAIL: Aircraft did not advance along -Z during 1s cruise: z=%.2f" % state.transform.origin.z)
		passed = false
	if state.altitude_agl_m < 85.0:
		push_error("FAIL: Aircraft lost excessive altitude in 1s cruise: %.2f" % state.altitude_agl_m)
		passed = false

	# 2. Rotational inertia_diagonal scaling & torque output
	var light_params := FixedWingParams.new()
	light_params.inertia_diagonal = Vector3(0.045, 0.065, 0.040)
	var heavy_params := FixedWingParams.new()
	heavy_params.inertia_diagonal = Vector3(0.045, 0.065, 0.240)

	var light_wing := FixedWingFlightModel.new(light_params)
	var heavy_wing := FixedWingFlightModel.new(heavy_params)
	light_wing.reset(Transform3D(Basis.IDENTITY, Vector3(0.0, 80.0, 0.0)), Vector3(0.0, 0.0, -25.0))
	heavy_wing.reset(Transform3D(Basis.IDENTITY, Vector3(0.0, 80.0, 0.0)), Vector3(0.0, 0.0, -25.0))

	var roll_cmd := ControlCommand.new()
	roll_cmd.throttle = 0.60
	roll_cmd.roll = 1.0

	var light_out: FlightOutput = light_wing.step(roll_cmd, env, dt)
	var heavy_out: FlightOutput = heavy_wing.step(roll_cmd, env, dt)

	if absf(light_out.next_angular_velocity.z) <= absf(heavy_out.next_angular_velocity.z):
		push_error("FAIL: Lower roll inertia did not produce faster roll acceleration than heavy roll inertia.")
		passed = false
	if is_zero_approx(light_out.total_torque_nm.length()):
		push_error("FAIL: FlightOutput.total_torque_nm remained zero during full-stick roll acceleration.")
		passed = false

	# 3. Wind velocity: true airspeed vs groundspeed distinction
	var wind_model := FixedWingFlightModel.new(FixedWingParams.new())
	wind_model.reset(Transform3D(Basis.IDENTITY, Vector3(0.0, 90.0, 0.0)), Vector3(0.0, 0.0, -20.0))
	var headwind_env := EnvironmentSample.new()
	headwind_env.wind_velocity_mps = Vector3(0.0, 0.0, 8.0) # 8 m/s headwind blowing toward +Z
	wind_model.step(cmd, headwind_env, dt)
	var wind_pkt: TelemetryPacket = wind_model.get_telemetry()
	if wind_pkt.airspeed_mps < wind_pkt.groundspeed_mps + 6.0:
		push_error("FAIL: True airspeed (%.2f) did not exceed groundspeed (%.2f) in headwind." % [
			wind_pkt.airspeed_mps, wind_pkt.groundspeed_mps
		])
		passed = false

	# 4. High AoA stall detection & nose-down pitch recovery moment
	var stall_model := FixedWingFlightModel.new(FixedWingParams.new())
	var high_pitch_basis := Basis(Vector3.RIGHT, deg_to_rad(32.0))
	stall_model.reset(Transform3D(high_pitch_basis, Vector3(0.0, 120.0, 0.0)), Vector3(0.0, 0.0, -18.0))
	var neutral_cmd := ControlCommand.new()
	neutral_cmd.throttle = 0.0
	var stall_out: FlightOutput = stall_model.step(neutral_cmd, env, dt)
	if not stall_out.is_stalled:
		push_error("FAIL: 32 deg AoA did not trigger is_stalled.")
		passed = false
	if stall_out.next_angular_velocity.x >= 0.0:
		push_error("FAIL: Stalled wing did not generate nose-down restoring pitch rate (wx=%.3f)." % stall_out.next_angular_velocity.x)
		passed = false

	# 5. Gentle belly touch (skid & climb-away) vs steep-attitude/wall crash & reset recovery
	var graze_model := FixedWingFlightModel.new(FixedWingParams.new())
	graze_model.reset(Transform3D(Basis.IDENTITY, Vector3(0.0, 0.01, 0.0)), Vector3(0.0, -2.0, -20.0))
	var graze_out: FlightOutput = graze_model.step(neutral_cmd, env, dt)
	if not graze_out.ground_contact or graze_out.is_crashed:
		push_error("FAIL: Gentle -2 m/s belly touch should set ground_contact=true and is_crashed=false.")
		passed = false

	# Verify a grounded/skidding wing can throttle up and lift off cleanly without getting stuck or stall-locked
	var liftoff_cmd := ControlCommand.new()
	liftoff_cmd.throttle = 0.85
	liftoff_cmd.pitch = 0.45
	for _i in range(60):
		graze_model.step(liftoff_cmd, env, dt)
	if graze_model.get_flight_state().altitude_agl_m < 0.5 or graze_model.get_telemetry().is_crashed:
		push_error("FAIL: Belly-grazing wing got stuck on ground instead of climbing away cleanly.")
		passed = false

	# Verify steep nose-down / inverted ground impact triggers crash even at shallow vertical speed
	var inverted_hit := FixedWingFlightModel.new(FixedWingParams.new())
	inverted_hit.reset(Transform3D(Basis(Vector3.FORWARD, deg_to_rad(130.0)), Vector3(0.0, 0.01, 0.0)), Vector3(0.0, -3.0, -22.0))
	var inv_out: FlightOutput = inverted_hit.step(cmd, env, dt)
	if not inv_out.is_crashed:
		push_error("FAIL: Inverted 22 m/s ground strike did not register as crash.")
		passed = false

	var crash_model := FixedWingFlightModel.new(FixedWingParams.new())
	crash_model.reset(Transform3D(Basis.IDENTITY, Vector3(0.0, 5.0, 0.0)), Vector3(0.0, 0.0, -28.0))
	var wall_hit_env := EnvironmentSample.new()
	wall_hit_env.swept_hit_detected = true
	wall_hit_env.swept_hit_position = Vector3(0.0, 5.0, -0.2)
	wall_hit_env.swept_hit_normal = Vector3(0.0, 0.0, 1.0) # Wall facing +Z opposing -Z flight
	var crash_out: FlightOutput = crash_model.step(cmd, wall_hit_env, dt)
	if not crash_out.is_crashed or crash_out.impact_speed_mps < 25.0:
		push_error("FAIL: 28 m/s wall collision did not register crash impact.")
		passed = false
	crash_model.reset(Transform3D(Basis.IDENTITY, Vector3(0.0, 50.0, 0.0)), Vector3(0.0, 0.0, -24.0))
	if crash_model.get_telemetry().is_crashed:
		push_error("FAIL: FixedWingFlightModel.reset() did not clear crashed state.")
		passed = false

	# 6. ProceduralRidgeTerrain Jolt StaticBody3D trimesh, seamless -Z chunk recycling, & deterministic 3D obstacles
	var runner: Node = HeadlessTestRunner.current_runner
	if runner != null:
		var world_root := Node3D.new()
		runner.add_child(world_root)

		var t_cfg := TerrainConfig.new()
		t_cfg.terrain_size_m = Vector2(800.0, 1200.0) # 4 chunks x 300m
		t_cfg.subdivisions = 48
		t_cfg.active_chunk_count = 4
		t_cfg.obstacles_per_chunk = 10
		t_cfg.spawn_safe_zone_z_m = 100.0
		t_cfg.world_seed = 4242

		var terrain := ProceduralRidgeTerrain.new()
		world_root.add_child(terrain)
		terrain.load_world(t_cfg)

		var body: StaticBody3D = terrain.get_static_body()
		if body == null or body.get_child_count() == 0:
			push_error("FAIL: ProceduralRidgeTerrain did not attach StaticBody3D collider.")
			passed = false

		var sampled_nrm: Vector3 = terrain.sample_normal(Vector3(60.0, 0.0, -40.0))
		if sampled_nrm.y <= 0.2 or not is_equal_approx(sampled_nrm.length(), 1.0):
			push_error("FAIL: ProceduralRidgeTerrain.sample_normal() returned invalid normal: %s" % str(sampled_nrm))
			passed = false

		# Verify Jolt 3D raycast hits front-facing (+Y) trimesh from above at origin
		var space_state: PhysicsDirectSpaceState3D = world_root.get_world_3d().direct_space_state
		if space_state != null:
			var ray := PhysicsRayQueryParameters3D.create(Vector3(0.0, 150.0, 0.0), Vector3(0.0, -20.0, 0.0))
			ray.hit_back_faces = false
			var hit: Dictionary = space_state.intersect_ray(ray)
			if hit.is_empty():
				push_error("FAIL: Jolt downward raycast (hit_back_faces=false) missed ProceduralRidgeTerrain collider.")
				passed = false
			elif (hit["normal"] as Vector3).y <= 0.5:
				push_error("FAIL: Terrain collider hit normal not pointing upward: %s" % str(hit["normal"]))
				passed = false

		# Verify obstacles in forward chunks (cz = 1, 2) respect spawn safe zone and collide in Jolt
		var cz1_obs: Array[Dictionary] = terrain.get_chunk_obstacles(1)
		var cz2_obs: Array[Dictionary] = terrain.get_chunk_obstacles(2)
		var combined_obs: Array[Dictionary] = []
		combined_obs.append_array(cz1_obs)
		combined_obs.append_array(cz2_obs)
		if combined_obs.is_empty():
			push_error("FAIL: ProceduralRidgeTerrain did not generate deterministic 3D obstacles in forward chunks.")
			passed = false
		else:
			for obs in combined_obs:
				var obs_pos: Vector3 = obs["position"]
				if obs_pos.z > -t_cfg.spawn_safe_zone_z_m:
					push_error("FAIL: Obstacle spawned inside spawn safe zone (z=%.2f)." % obs_pos.z)
					passed = false
			if space_state != null:
				var first_obs: Dictionary = combined_obs[0]
				var target_pt: Vector3 = first_obs["lintel_pos"] if first_obs["type"] == &"arch" else first_obs["position"]
				var obs_ray := PhysicsRayQueryParameters3D.create(target_pt + Vector3(0.0, 0.0, 25.0), target_pt - Vector3(0.0, 0.0, 25.0))
				var obs_hit: Dictionary = space_state.intersect_ray(obs_ray)
				if obs_hit.is_empty():
					push_error("FAIL: Jolt raycast missed 3D obstacle collider (%s at %s)." % [first_obs["type"], str(target_pt)])
					passed = false

		# Verify seamless -Z chunk recycling when viewer advances far north (-1500m)
		terrain.update_streaming(Vector3(0.0, 55.0, -1500.0))
		if terrain.get_recycled_chunk_count() <= 0:
			push_error("FAIL: ProceduralRidgeTerrain did not recycle chunks when advancing to z=-1500m.")
			passed = false
		if space_state != null:
			var far_ray := PhysicsRayQueryParameters3D.create(Vector3(0.0, 180.0, -1500.0), Vector3(0.0, -20.0, -1500.0))
			far_ray.hit_back_faces = false
			var far_hit: Dictionary = space_state.intersect_ray(far_ray)
			if far_hit.is_empty():
				push_error("FAIL: Jolt raycast missed newly streamed terrain chunk at z=-1500m.")
				passed = false

		# Verify deterministic obstacle reproduction after streaming back to cz=1
		terrain.update_streaming(Vector3(0.0, 55.0, 0.0))
		var cz1_obs_rebuilt: Array[Dictionary] = terrain.get_chunk_obstacles(1)
		if cz1_obs_rebuilt.size() != cz1_obs.size():
			push_error("FAIL: Recycled chunk obstacle count differed from initial deterministic build.")
			passed = false
		elif not cz1_obs.is_empty() and not (cz1_obs_rebuilt[0]["position"] as Vector3).is_equal_approx(cz1_obs[0]["position"]):
			push_error("FAIL: Recycled chunk obstacle position was not deterministic.")
			passed = false

		terrain.unload_world()
		if terrain.get_static_body() != null:
			push_error("FAIL: ProceduralRidgeTerrain.unload_world() did not clear StaticBody3D.")
			passed = false

		# 6b. Generative Swiss GlacialValleyTerrain U-trough profile, streaming, & seed variety
		var gv_cfg := GlacialValleyConfig.new()
		gv_cfg.terrain_size_m = Vector2(2400.0, 1800.0)
		gv_cfg.subdivisions_x = 48
		gv_cfg.chunk_subdivisions_z = 16
		gv_cfg.active_chunk_count = 3
		gv_cfg.randomize_seed_on_load = false
		gv_cfg.world_seed = 77777

		var glacial := GlacialValleyTerrain.new()
		world_root.add_child(glacial)
		glacial.load_world(gv_cfg)

		var spine_x: float = glacial.sample_corridor_center_x(-600.0)
		var valley_floor_h: float = glacial.sample_height(Vector3(spine_x, 0.0, -600.0))
		var left_peak_h: float = glacial.sample_height(Vector3(spine_x - 780.0, 0.0, -600.0))
		var right_peak_h: float = glacial.sample_height(Vector3(spine_x + 780.0, 0.0, -600.0))
		if valley_floor_h > 25.0 or left_peak_h < 160.0 or right_peak_h < 160.0:
			push_error("FAIL: GlacialValleyTerrain did not form U-shaped valley + towering Alpine flanks (floor=%.1f, L=%.1f, R=%.1f)." % [
				valley_floor_h, left_peak_h, right_peak_h
			])
			passed = false

		if glacial.get_active_scenery_count() <= 0:
			push_error("FAIL: GlacialValleyTerrain did not populate 3D alpine scenery.")
			passed = false

		glacial.update_streaming(Vector3(0.0, 60.0, -1800.0))
		if glacial.get_recycled_chunk_count() <= 0:
			push_error("FAIL: GlacialValleyTerrain did not recycle chunks along -Z.")
			passed = false

		# Verify generative mode picks new seed on reload
		gv_cfg.randomize_seed_on_load = true
		glacial.load_world(gv_cfg)
		if glacial.get_active_seed() <= 0:
			push_error("FAIL: GlacialValleyTerrain generative seed invalid.")
			passed = false

		glacial.unload_world()
		if glacial.get_static_body() != null:
			push_error("FAIL: GlacialValleyTerrain.unload_world() did not clear StaticBody3D.")
			passed = false

		# 6c. Full-scale SkySurfMountainTerrain (watertight graded manifold, >1,000m summit-to-lake drop, lake level)
		var ss_cfg := SkySurfConfig.new()
		ss_cfg.inner_corridor_size_m = Vector2(960.0, 1440.0)
		ss_cfg.active_chunk_count = 3
		ss_cfg.vista_size_m = Vector2(8000.0, 10000.0)
		ss_cfg.manifold_subdivisions_x = 80
		ss_cfg.manifold_subdivisions_z = 96
		ss_cfg.randomize_seed_on_load = false
		ss_cfg.world_seed = 90210

		var skysurf := SkySurfMountainTerrain.new()
		world_root.add_child(skysurf)
		skysurf.load_world(ss_cfg)

		var launch_tf: Transform3D = skysurf.get_spawn_transform(Transform3D.IDENTITY)
		var summit_h: float = skysurf.sample_height(Vector3(launch_tf.origin.x, 0.0, 0.0))
		var lake_z: float = skysurf.get_lake_center_z()
		var lake_x: float = skysurf.sample_corridor_center_x(lake_z)
		var lake_h: float = skysurf.sample_height(Vector3(lake_x, 0.0, lake_z))

		if summit_h - lake_h < 1000.0:
			push_error("FAIL: SkySurfMountainTerrain vertical drop too small (summit=%.1f, lake=%.1f)." % [summit_h, lake_h])
			passed = false
		if not is_equal_approx(lake_h, skysurf.get_lake_level_m()):
			push_error("FAIL: SkySurfMountainTerrain lake surface not flat at lake_level_m (got %.2f vs %.2f)." % [
				lake_h, skysurf.get_lake_level_m()
			])
			passed = false
		if absf((launch_tf.origin.y - summit_h) - ss_cfg.launch_agl_m) > 0.5:
			push_error("FAIL: SkySurfMountainTerrain launch_agl_m mismatch.")
			passed = false

		# Verify Idea A (convex freestanding summit), Idea B (hanging meadow bench), & Idea C (dogleg + buttress horn)
		var summit_flank_l: float = skysurf.sample_height(Vector3(-340.0, 0.0, -160.0))
		var summit_flank_r: float = skysurf.sample_height(Vector3(340.0, 0.0, -160.0))
		if summit_flank_l >= summit_h or summit_flank_r >= summit_h:
			push_error("FAIL: Summit is walled-in instead of a convex freestanding pyramid (summit=%.1f, L=%.1f, R=%.1f)." % [
				summit_h, summit_flank_l, summit_flank_r
			])
			passed = false

		var meadow_xz: Vector2 = skysurf.get_meadow_center_xz()
		var buttress_xz: Vector2 = skysurf.get_buttress_center_xz()
		var meadow_h: float = skysurf.sample_height(Vector3(meadow_xz.x, 0.0, meadow_xz.y))
		var buttress_h: float = skysurf.sample_height(Vector3(buttress_xz.x, 0.0, buttress_xz.y))
		if signf(meadow_xz.x) == signf(buttress_xz.x):
			push_error("FAIL: Dogleg meadow and buttress horn were not placed on opposite sides of center.")
			passed = false
		if meadow_h < 320.0 or meadow_h > 780.0:
			push_error("FAIL: Hanging Alp Meadow altitude outside expected plateau band: %.1f m." % meadow_h)
			passed = false
		if buttress_h < meadow_h + 400.0:
			push_error("FAIL: Central-offset Buttress Horn did not tower above Hanging Meadow (horn=%.1f, meadow=%.1f)." % [
				buttress_h, meadow_h
			])
			passed = false

		skysurf.update_streaming(Vector3(lake_x, lake_h + 30.0, lake_z))
		if skysurf.get_recycled_chunk_count() <= 0:
			push_error("FAIL: SkySurfMountainTerrain did not recycle surf chunks down to the lake.")
			passed = false

		skysurf.unload_world()
		if skysurf.get_static_body() != null:
			push_error("FAIL: SkySurfMountainTerrain.unload_world() did not clear StaticBody3D.")
			passed = false

		runner.remove_child(world_root)
		world_root.free()

	# 7. Baseline 3-position assist leveling in Pos 1 (ANGLE)
	var assist := ThreePosFlightAssist.new(AssistParams.new())
	assist.set_position(1)
	var banked_state := FlightState.new()
	banked_state.transform = Transform3D(Basis(Vector3.FORWARD, deg_to_rad(40.0)), Vector3(0.0, 50.0, 0.0))
	var leveled_cmd: ControlCommand = assist.evaluate(ControlCommand.new(), banked_state, null, dt)
	if is_zero_approx(leveled_cmd.roll):
		push_error("FAIL: Pos 1 Angle mode did not command corrective roll for 40 deg bank.")
		passed = false

	return 0 if passed else 1
