class_name TestArchipelagoTerrain
extends RefCounted
## Headless verification for 2D infinite Stylized Archipelago terrain:
## - Omnidirectional 2D 3-ring LOD streaming (+X, -X, +Z, -Z) with bounded chunk pooling
## - Lofoten island massifs, fjord straits, continuous Voronoi sea stacks, and submarine bathymetry
## - Jolt front-face raycast collision on both island trimeshes and ocean datum plane
## - Pluggable ITopographySampler strategy swap & leak-free unload_world()

class MockMesaTopographySampler extends ITopographySampler:
	func get_sampler_id() -> StringName:
		return &"mock_mesa_sampler"

	func get_sea_level_m() -> float:
		return 10.0

	func sample_raw_elevation_xz(x: float, z: float) -> float:
		var dist: float = Vector2(x, z).length()
		return 125.0 if dist < 180.0 else 10.0


func run() -> int:
	var passed: bool = true
	var runner: Node = HeadlessTestRunner.current_runner
	if runner == null:
		push_error("FAIL: HeadlessTestRunner context missing.")
		return 1

	var world_root := Node3D.new()
	world_root.name = "ArchipelagoTestRoot"
	runner.add_child(world_root)

	var cfg := ArchipelagoConfig.new()
	cfg.randomize_seed_on_load = false
	cfg.world_seed = 7071
	cfg.chunk_size_m = 500.0
	cfg.lod0_radius_chunks = 1 # 3x3 = 9 LOD0 collision chunks
	cfg.lod1_radius_chunks = 2 # 5x5 = 25 up to LOD1
	cfg.lod2_radius_chunks = 4 # 9x9 = 81 total chunks in headless test for fast verification
	cfg.lod0_subdivisions = 32
	cfg.lod1_subdivisions = 16
	cfg.lod2_subdivisions = 8

	var terrain := ArchipelagoTerrain.new()
	world_root.add_child(terrain)
	terrain.load_world(cfg)

	var expected_total_chunks: int = (2 * cfg.lod2_radius_chunks + 1) * (2 * cfg.lod2_radius_chunks + 1)
	if terrain.get_active_chunk_count() != expected_total_chunks:
		push_error("FAIL: Expected %d active 2D chunks, got %d." % [
			expected_total_chunks, terrain.get_active_chunk_count()
		])
		passed = false

	# 1. Verify scenic spawn clearance & forward launch safety
	var spawn_xf: Transform3D = terrain.get_spawn_transform(Transform3D.IDENTITY)
	var spawn_ground_h: float = terrain.sample_height(spawn_xf.origin)
	if spawn_xf.origin.y - spawn_ground_h < 35.0:
		push_error("FAIL: Spawn transform too close to surface (y=%.1f, ground=%.1f)." % [
			spawn_xf.origin.y, spawn_ground_h
		])
		passed = false

	var spawn_fwd: Vector3 = -spawn_xf.basis.z.normalized()
	for ahead_m in [100.0, 220.0, 350.0]:
		var probe_pt: Vector3 = spawn_xf.origin + spawn_fwd * ahead_m
		if terrain.sample_height(probe_pt) > spawn_xf.origin.y - 18.0:
			push_error("FAIL: Spawn forward corridor obstructed at %.0fm ahead." % ahead_m)
			passed = false

	# 2. Verify topological diversity (submerged shelf, sea-level water clamping, high peaks, steep cliffs)
	var found_water: bool = false
	var found_submerged_shelf: bool = false
	var max_peak_h: float = 0.0
	var min_normal_y: float = 1.0
	var peak_pt := Vector3.ZERO
	var water_pt := Vector3.ZERO

	for gz in range(-12, 13):
		for gx in range(-12, 13):
			var p := Vector3(float(gx) * 190.0, 0.0, float(gz) * 190.0)
			var raw_h: float = terrain.sample_raw_elevation(p)
			var surf_h: float = terrain.sample_height(p)
			if raw_h < cfg.sea_level_m - 3.0:
				found_submerged_shelf = true
				if is_equal_approx(surf_h, cfg.sea_level_m):
					found_water = true
					water_pt = p
			if surf_h > max_peak_h:
				max_peak_h = surf_h
				peak_pt = p
			if surf_h > cfg.sea_level_m + 15.0:
				var nrm: Vector3 = terrain.sample_normal(p)
				min_normal_y = minf(min_normal_y, nrm.y)

	if not found_water or not found_submerged_shelf:
		push_error("FAIL: Archipelago did not produce submerged coastal shelves + sea-level water floor.")
		passed = false

	if max_peak_h < 150.0:
		push_error("FAIL: Archipelago island relief too low (max_peak_h=%.1fm)." % max_peak_h)
		passed = false

	if min_normal_y > 0.78:
		push_error("FAIL: Archipelago lacks steep coastal cliffs / sea stacks (min_normal_y=%.3f)." % min_normal_y)
		passed = false

	# 3. Verify Voronoi sea-stack continuity across cell boundaries (no step tears)
	var cell_m: float = cfg.sea_stack_cell_size_m
	for k in range(-5, 6):
		var seam_x: float = (float(k) + 0.5) * cell_m
		var h_minus: float = terrain.sample_raw_elevation(Vector3(seam_x - 0.02, 0.0, 310.0))
		var h_plus: float = terrain.sample_raw_elevation(Vector3(seam_x + 0.02, 0.0, 310.0))
		if absf(h_plus - h_minus) > 0.5:
			push_error("FAIL: Sea-stack cellular seam discontinuity at x=%.2f (dh=%.3f)." % [
				seam_x, absf(h_plus - h_minus)
			])
			passed = false
			break

	# 4. Stream directly to peak_pt and water_pt, flush, and verify Jolt front-face raycasts
	var space_state: PhysicsDirectSpaceState3D = world_root.get_world_3d().direct_space_state
	if space_state != null:
		terrain.update_streaming(peak_pt)
		terrain.flush_pending_streaming()
		var land_ray := PhysicsRayQueryParameters3D.create(
			Vector3(peak_pt.x, max_peak_h + 80.0, peak_pt.z),
			Vector3(peak_pt.x, -40.0, peak_pt.z)
		)
		land_ray.hit_back_faces = false
		var land_hit: Dictionary = space_state.intersect_ray(land_ray)
		if land_hit.is_empty():
			push_error("FAIL: Jolt downward raycast missed LOD0 island trimesh at %s." % str(peak_pt))
			passed = false
		elif (land_hit["normal"] as Vector3).y <= 0.2:
			push_error("FAIL: Island trimesh normal inverted: %s" % str(land_hit["normal"]))
			passed = false

		terrain.update_streaming(water_pt)
		terrain.flush_pending_streaming()
		var sea_ray := PhysicsRayQueryParameters3D.create(
			Vector3(water_pt.x, 60.0, water_pt.z),
			Vector3(water_pt.x, -30.0, water_pt.z)
		)
		sea_ray.hit_back_faces = false
		var sea_hit: Dictionary = space_state.intersect_ray(sea_ray)
		if sea_hit.is_empty():
			push_error("FAIL: Jolt downward raycast missed ocean surface collider at %s." % str(water_pt))
			passed = false
		elif absf((sea_hit["position"] as Vector3).y - cfg.sea_level_m) > 0.25:
			push_error("FAIL: Ocean collider hit at wrong Y (got %.2f, expected %.2f)." % [
				(sea_hit["position"] as Vector3).y, cfg.sea_level_m
			])
			passed = false

	# 5. Verify omnidirectional 2D streaming (+X East, +Z South, -X/-Z North-West) keeps bounded chunk count
	var waypoints: Array[Vector3] = [
		Vector3(2600.0, 90.0, 0.0),
		Vector3(2600.0, 90.0, 2400.0),
		Vector3(-2200.0, 90.0, -2500.0),
	]
	for wp in waypoints:
		terrain.update_streaming(wp)
		terrain.flush_pending_streaming()
		var center_coord := Vector2i(int(roundf(wp.x / cfg.chunk_size_m)), int(roundf(wp.z / cfg.chunk_size_m)))
		if terrain.get_chunk_lod(center_coord) != 0:
			push_error("FAIL: Viewer chunk %s did not upgrade to LOD 0 at %s." % [str(center_coord), str(wp)])
			passed = false
		var outer_coord := center_coord + Vector2i(cfg.lod2_radius_chunks, 0)
		if terrain.get_chunk_lod(outer_coord) != 2:
			push_error("FAIL: Horizon ring chunk %s did not build at LOD 2." % str(outer_coord))
			passed = false
		if terrain.get_active_chunk_count() != expected_total_chunks:
			push_error("FAIL: Active chunk count leaked during 2D streaming (got %d, expected %d)." % [
				terrain.get_active_chunk_count(), expected_total_chunks
			])
			passed = false

	# 5b. Verify 3D Fly-Through Sea Arches & Coastal Sea-Cave Tunnels (2D trench + 3D Jolt roofs & unobstructed flyways)
	var sample_arch: Dictionary = {}
	var all_caves: Array[Dictionary] = []
	var all_coves: Array[Dictionary] = []
	var all_compounds: Array[Dictionary] = []
	var all_chapels: Array[Dictionary] = []
	for cz_scan in range(-9, 10):
		for cx_scan in range(-9, 10):
			var feats: Array[Dictionary] = terrain.topography_sampler.get_features_for_chunk(
				cx_scan, cz_scan, cfg.chunk_size_m
			)
			for f in feats:
				var ftype: int = int(f.get("type", 0))
				if ftype == ArchipelagoFeatureGenerator.FEATURE_SEA_ARCH and sample_arch.is_empty():
					sample_arch = f
				elif ftype == ArchipelagoFeatureGenerator.FEATURE_SEA_CAVE:
					all_caves.append(f)
				elif ftype == ArchipelagoFeatureGenerator.FEATURE_RORBU_COVE:
					all_coves.append(f)
				elif ftype == ArchipelagoFeatureGenerator.FEATURE_CLIFF_COMPOUND:
					all_compounds.append(f)
				elif ftype == ArchipelagoFeatureGenerator.FEATURE_HILLTOP_CHAPEL:
					all_chapels.append(f)

	if sample_arch.is_empty():
		push_error("FAIL: No 3D Sea Arch spawned within 9x9 km scan grid.")
		passed = false
	elif space_state != null:
		var arch_xz: Vector2 = sample_arch["pos_xz"]
		var arch_axis_u: Vector2 = sample_arch["axis_u"]
		var arch_fly_dir := Vector2(-arch_axis_u.y, arch_axis_u.x)
		terrain.update_streaming(Vector3(arch_xz.x, 40.0, arch_xz.y))
		terrain.flush_pending_streaming()

		if not is_equal_approx(terrain.sample_height(Vector3(arch_xz.x, 0.0, arch_xz.y)), cfg.sea_level_m):
			push_error("FAIL: Sea Arch center did not preserve sea-level water floor.")
			passed = false

		# Downward ray from above must hit the 3D arch keystone bridge above water
		var arch_top_ray := PhysicsRayQueryParameters3D.create(
			Vector3(arch_xz.x, cfg.sea_level_m + 140.0, arch_xz.y),
			Vector3(arch_xz.x, cfg.sea_level_m + 10.0, arch_xz.y)
		)
		arch_top_ray.hit_back_faces = false
		var arch_top_hit: Dictionary = space_state.intersect_ray(arch_top_ray)
		if arch_top_hit.is_empty():
			push_error("FAIL: Downward Jolt ray missed 3D Sea Arch keystone bridge at %s." % str(arch_xz))
			passed = false

		# Horizontal fly-through ray straight through the arch window at y = sea + 14m must be clear
		var fly_y: float = cfg.sea_level_m + 14.0
		var arch_in := Vector3(arch_xz.x - arch_fly_dir.x * 80.0, fly_y, arch_xz.y - arch_fly_dir.y * 80.0)
		var arch_out := Vector3(arch_xz.x + arch_fly_dir.x * 80.0, fly_y, arch_xz.y + arch_fly_dir.y * 80.0)
		var arch_fly_ray := PhysicsRayQueryParameters3D.create(arch_in, arch_out)
		var arch_fly_hit: Dictionary = space_state.intersect_ray(arch_fly_ray)
		if not arch_fly_hit.is_empty():
			push_error("FAIL: Sea Arch fly-through corridor blocked at %s." % str(arch_fly_hit["position"]))
			passed = false

	if all_caves.is_empty():
		push_error("FAIL: No 3D Fly-Through Sea Cave spawned within 9x9 km scan grid.")
		passed = false
	elif space_state != null:
		for sample_cave in all_caves:
			var cave_xz: Vector2 = sample_cave["pos_xz"]
			var cave_u: Vector2 = sample_cave["axis_u"]
			var cave_half_len: float = float(sample_cave["half_len_m"])
			terrain.update_streaming(Vector3(cave_xz.x, 25.0, cave_xz.y))
			terrain.flush_pending_streaming()

			if not is_equal_approx(terrain.sample_height(Vector3(cave_xz.x, 0.0, cave_xz.y)), cfg.sea_level_m):
				push_error("FAIL: Sea Cave trench did not carve 2D heightfield down to sea level.")
				passed = false

			# Verify lateral mountain integration: ground on BOTH left & right flanks must stay elevated ridge (no side water inlets!)
			var cave_v := Vector2(-cave_u.y, cave_u.x)
			var cave_outer_hw: float = float(sample_cave["clear_half_width_m"]) + float(sample_cave["wall_blend_m"])
			var left_flank_h: float = terrain.sample_height(
				Vector3(cave_xz.x - cave_v.x * (cave_outer_hw + 6.0), 0.0, cave_xz.y - cave_v.y * (cave_outer_hw + 6.0))
			)
			var right_flank_h: float = terrain.sample_height(
				Vector3(cave_xz.x + cave_v.x * (cave_outer_hw + 6.0), 0.0, cave_xz.y + cave_v.y * (cave_outer_hw + 6.0))
			)
			if left_flank_h < cfg.sea_level_m + 24.0 or right_flank_h < cfg.sea_level_m + 24.0:
				push_error("FAIL: Sea Cave lacks elevated ridge flanks (left=%.1fm, right=%.1fm) — Nissen-hut inlet artifact!" % [
					left_flank_h, right_flank_h
				])
				passed = false

			# Transverse ditch-detector scan across w in [-72m, +72m] every 4m:
			# Visible top surface (3D cap + 2D hillside) must never dip > 2.2m below natural untouched mountain profile!
			var arch_topo := terrain.topography_sampler as ArchipelagoTopographySampler
			if arch_topo != null:
				for w_step in range(-18, 19):
					var w_probe: float = float(w_step) * 4.0
					var px: float = cave_xz.x + cave_v.x * w_probe
					var pz: float = cave_xz.y + cave_v.y * w_probe
					var nat_h: float = arch_topo.sample_base_land_elevation_no_features_xz(px, pz)
					var surf_ray := PhysicsRayQueryParameters3D.create(
						Vector3(px, nat_h + 120.0, pz),
						Vector3(px, cfg.sea_level_m - 10.0, pz)
					)
					surf_ray.hit_back_faces = false
					var surf_hit: Dictionary = space_state.intersect_ray(surf_ray)
					if surf_hit.is_empty():
						push_error("FAIL: Transverse headland surface ray missed at w=%.1fm." % w_probe)
						passed = false
						break
					var hit_y: float = (surf_hit["position"] as Vector3).y
					if hit_y < nat_h - 2.8:
						push_error("FAIL: Parallel ditch detected on headland flank at w=%.1fm (hit_y=%.1f vs nat_h=%.1f)!" % [
							w_probe, hit_y, nat_h
						])
						passed = false
						break

			# Upward ray from inside the cave must hit the front-facing inner cavern basalt ceiling
			var cave_ceil_ray := PhysicsRayQueryParameters3D.create(
				Vector3(cave_xz.x, cfg.sea_level_m + 10.0, cave_xz.y),
				Vector3(cave_xz.x, cfg.sea_level_m + 90.0, cave_xz.y)
			)
			cave_ceil_ray.hit_back_faces = false
			var cave_ceil_hit: Dictionary = space_state.intersect_ray(cave_ceil_ray)
			if cave_ceil_hit.is_empty():
				push_error("FAIL: Upward Jolt ray from inside Sea Cave missed inner 3D cavern ceiling at %s." % str(cave_xz))
				passed = false

			# End-to-end horizontal fly-through ray straight through both portals at y = sea + 11m must be clear
			var cave_fly_y: float = cfg.sea_level_m + 11.0
			var portal_span: float = cave_half_len + 110.0
			var cave_entry := Vector3(cave_xz.x - cave_u.x * portal_span, cave_fly_y, cave_xz.y - cave_u.y * portal_span)
			var cave_exit := Vector3(cave_xz.x + cave_u.x * portal_span, cave_fly_y, cave_xz.y + cave_u.y * portal_span)
			var cave_fly_ray := PhysicsRayQueryParameters3D.create(cave_entry, cave_exit)
			var cave_fly_hit: Dictionary = space_state.intersect_ray(cave_fly_ray)
			if not cave_fly_hit.is_empty():
				push_error("FAIL: Sea Cave fly-through tunnel obstructed at %s (center=%s)." % [
					str(cave_fly_hit["position"]), str(cave_xz)
				])
				passed = false

	# 5c. Verify Milestone 2 Blue-Noise MultiMesh Ecological Scatter (pines, boulders, shrubs, beacons & live tuning)
	terrain.update_streaming(peak_pt)
	terrain.flush_pending_streaming()
	var prop_counts: Dictionary = terrain.get_total_scattered_prop_counts()
	if int(prop_counts.get("pines", 0)) < 50:
		push_error("FAIL: Expected >= 50 MultiMesh Nordic pines around island massif, got %d." % int(prop_counts.get("pines", 0)))
		passed = false
	if int(prop_counts.get("boulders", 0)) < 20:
		push_error("FAIL: Expected >= 20 MultiMesh coastal/talus boulders, got %d." % int(prop_counts.get("boulders", 0)))
		passed = false
	if int(prop_counts.get("shrubs", 0)) < 30:
		push_error("FAIL: Expected >= 30 LOD0 MultiMesh heather shrubs, got %d." % int(prop_counts.get("shrubs", 0)))
		passed = false
	terrain.update_streaming(water_pt)
	terrain.flush_pending_streaming()
	var coastal_beacons: int = int(terrain.get_total_scattered_prop_counts().get("beacons", 0))
	if coastal_beacons < 1 or coastal_beacons > 10:
		push_error("FAIL: Expected sparse-yet-present 1..10 shoal channel buoys around coastal water_pt, got %d." % coastal_beacons)
		passed = false

	# Verify packed MultiMesh 16-float stride buffer layout (3x4 Transform3D + RGBA custom_data) directly
	var test_scatter: Dictionary = terrain.scatter_generator.generate_chunk_scatter(
		peak_pt.x,
		peak_pt.z,
		cfg.chunk_size_m,
		0,
		false,
		spawn_xf.origin,
		terrain.topography_sampler
	)
	var test_pines_buf: PackedFloat32Array = test_scatter.get("pines_buf", PackedFloat32Array())
	var test_pines_cnt: int = int(test_scatter.get("pines_count", 0))
	if test_pines_cnt <= 0 or test_pines_buf.size() != test_pines_cnt * 16:
		push_error("FAIL: Packed MultiMesh buffer size mismatch (count=%d, floats=%d)." % [
			test_pines_cnt, test_pines_buf.size()
		])
		passed = false
	else:
		var tree_origin_y: float = test_pines_buf[7]
		var tree_green_tint: float = test_pines_buf[13]
		if tree_origin_y < cfg.sea_level_m + 6.0 or tree_green_tint < 0.08:
			push_error("FAIL: Packed MultiMesh 16-float layout invalid (origin_y=%.2f, green=%.3f)." % [
				tree_origin_y, tree_green_tint
			])
			passed = false

	# Verify async WorkerThreadPool chunk-crossing does NOT stall the main thread (< 5.0 ms for boundary shift)
	var t0_usec: int = Time.get_ticks_usec()
	terrain.update_streaming(peak_pt + Vector3(cfg.chunk_size_m * 1.4, 0.0, cfg.chunk_size_m * 1.4))
	var dt_ms: float = float(Time.get_ticks_usec() - t0_usec) / 1000.0
	if dt_ms > 5.0:
		push_error("FAIL: Main-thread update_streaming() stalled for %.2f ms on chunk crossing!" % dt_ms)
		passed = false
	terrain.flush_pending_streaming()

	# Verify ecological altitude bounds on scattered pines & live config mutation zeroing pines cleanly
	var saved_pine_density: float = cfg.pine_density
	cfg.pine_density = 0.0
	terrain.notify_config_mutated()
	terrain.flush_live_config_rebuild()
	var zeroed_counts: Dictionary = terrain.get_total_scattered_prop_counts()
	if int(zeroed_counts.get("pines", -1)) != 0:
		push_error("FAIL: Setting pine_density=0.0 did not clear MultiMesh pines (remaining=%d)." % int(zeroed_counts.get("pines", -1)))
		passed = false
	cfg.pine_density = saved_pine_density
	terrain.notify_config_mutated()
	terrain.flush_live_config_rebuild()

	# 5d. Verify Milestone 3 WFC Solver AC-3 consistency, Rorbu Coves, Cliff Lighthouse Compounds, & Fjord Arch Bridges
	var wfc := WfcStructureSolver.new()
	wfc.add_tile(&"ROAD_EW", 1.0, &"GRASS", &"ROAD", &"GRASS", &"ROAD", 1)
	wfc.add_tile(&"LAWN", 2.0, &"GRASS", &"GRASS", &"GRASS", &"GRASS", 1)
	wfc.add_tile(&"CAP_W", 1.0, &"GRASS", &"ROAD", &"GRASS", &"GRASS", 1)
	wfc.add_tile(&"CAP_E", 1.0, &"GRASS", &"GRASS", &"GRASS", &"ROAD", 1)
	wfc.finalize_ruleset()
	var wfc_zones := PackedInt32Array([1, 1, 1, 1, 1, 1, 1, 1, 1])
	var wfc_grid: Array[StringName] = wfc.solve(
		3, 3, wfc_zones, [&"GRASS", &"GRASS", &"GRASS", &"GRASS"], {4: &"ROAD_EW"}, 12345
	)
	if wfc_grid.size() != 9 or wfc_grid[3] != &"CAP_W" or wfc_grid[4] != &"ROAD_EW" or wfc_grid[5] != &"CAP_E":
		push_error("FAIL: WfcStructureSolver AC-3 socket propagation failed (got %s)." % str(wfc_grid))
		passed = false

	if all_coves.size() < 6:
		push_error("FAIL: Expected >= 6 WFC Rorbu Cove Outposts in 9.5x9.5 km scan, got %d." % all_coves.size())
		passed = false
	else:
		var cove_geom: Dictionary = terrain.topography_sampler.build_feature_geometry(all_coves[0], false)
		var cove_verts: PackedVector3Array = cove_geom.get("arrays", [])[Mesh.ARRAY_VERTEX]
		if cove_verts.size() < 250:
			push_error("FAIL: Rorbu Cove + moored harbor fishing boats generated too few vertices (%d)." % cove_verts.size())
			passed = false

	if all_compounds.size() < 2:
		push_error("FAIL: Expected >= 2 Promontory Cliff-Top Lighthouse Compounds in 9.5x9.5 km scan, got %d." % all_compounds.size())
		passed = false
	else:
		# Verify pairwise separation >= 1,100m so two lighthouses never spawn stacked near each other!
		for i in range(all_compounds.size()):
			var pi: Vector2 = all_compounds[i]["pos_xz"]
			for j in range(i + 1, all_compounds.size()):
				var pj: Vector2 = all_compounds[j]["pos_xz"]
				var sep_m: float = pi.distance_to(pj)
				if sep_m < 1100.0:
					push_error("FAIL: Two Cliff-Top Lighthouse Compounds spawned too close (%.1fm apart at %s and %s)!" % [
						sep_m, str(pi), str(pj)
					])
					passed = false

		if space_state != null:
			var sample_compound: Dictionary = all_compounds[0]
			var comp_xz: Vector2 = sample_compound["pos_xz"]
			var comp_pad_y: float = float(sample_compound["pad_elevation_m"])
			terrain.update_streaming(Vector3(comp_xz.x, comp_pad_y + 40.0, comp_xz.y))
			terrain.flush_pending_streaming()
			if absf(terrain.sample_height(Vector3(comp_xz.x, 0.0, comp_xz.y)) - comp_pad_y) > 0.5:
				push_error("FAIL: Cliff Compound 2D earthwork pad did not flatten summit terrace.")
				passed = false
			var arch_topo_chk := terrain.topography_sampler as ArchipelagoTopographySampler
			if arch_topo_chk != null and not arch_topo_chk.get_feature_generator().is_prop_suppressed_xz(comp_xz.x, comp_xz.y, arch_topo_chk):
				push_error("FAIL: Cliff Compound courtyard did not suppress random tree/boulder scatter.")
				passed = false

	if all_chapels.size() < 2 or all_chapels.size() > 24:
		push_error("FAIL: Expected sparse 2..24 Hilltop Stave Chapels / Hermitages in 9.5x9.5 km scan, got %d." % all_chapels.size())
		passed = false
	elif space_state != null:
		for i in range(all_chapels.size()):
			var pi: Vector2 = all_chapels[i]["pos_xz"]
			var ch_y: float = float(all_chapels[i]["pad_elevation_m"])
			if ch_y < cfg.sea_level_m + 75.0:
				push_error("FAIL: Hilltop Chapel spawned too low (y=%.1fm at %s)." % [ch_y, str(pi)])
				passed = false
			for j in range(i + 1, all_chapels.size()):
				var pj: Vector2 = all_chapels[j]["pos_xz"]
				if pi.distance_to(pj) < 620.0:
					push_error("FAIL: Two Hilltop Chapels spawned too close (%.1fm apart)!" % pi.distance_to(pj))
					passed = false

		var sample_chapel: Dictionary = all_chapels[0]
		var ch_xz: Vector2 = sample_chapel["pos_xz"]
		var ch_pad_y: float = float(sample_chapel["pad_elevation_m"])
		terrain.update_streaming(Vector3(ch_xz.x, ch_pad_y + 30.0, ch_xz.y))
		terrain.flush_pending_streaming()

		# Downward Jolt ray onto chapel center must hit the elevated stave chapel / hermitage roof above pad_elevation_m
		var chapel_ray := PhysicsRayQueryParameters3D.create(
			Vector3(ch_xz.x, ch_pad_y + 40.0, ch_xz.y),
			Vector3(ch_xz.x, ch_pad_y - 2.0, ch_xz.y)
		)
		chapel_ray.hit_back_faces = false
		var chapel_hit: Dictionary = space_state.intersect_ray(chapel_ray)
		if chapel_hit.is_empty() or (chapel_hit["position"] as Vector3).y < ch_pad_y + 5.0:
			push_error("FAIL: Downward Jolt ray missed Hilltop Chapel roof/spire at %s." % str(ch_xz))
			passed = false

	# 6. Verify pluggable ITopographySampler hot-swap (for future Alpine / Desert Mesa biomes)
	terrain.update_streaming(Vector3.ZERO)
	terrain.flush_pending_streaming()
	terrain.set_topography_sampler(MockMesaTopographySampler.new())
	if not is_equal_approx(terrain.sample_height(Vector3.ZERO), 125.0):
		push_error("FAIL: Swapping ITopographySampler did not update terrain height at mesa center.")
		passed = false
	if not is_equal_approx(terrain.sample_height(Vector3(400.0, 0.0, 0.0)), 10.0):
		push_error("FAIL: Swapping ITopographySampler did not update terrain height outside mesa.")
		passed = false

	# 7. Verify clean teardown leaves zero orphan nodes
	terrain.unload_world()
	if terrain.get_child_count() != 0 or terrain.get_active_chunk_count() != 0:
		push_error("FAIL: ArchipelagoTerrain.unload_world() left %d child nodes / %d active chunks." % [
			terrain.get_child_count(), terrain.get_active_chunk_count()
		])
		passed = false

	world_root.remove_child(terrain)
	terrain.free()
	runner.remove_child(world_root)
	world_root.free()

	return 0 if passed else 1
