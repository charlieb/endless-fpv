class_name ArchipelagoStructureBuilder
extends RefCounted
## Milestone 3 Procedural Turn-of-the-Century (1900s) Nordic Architecture Builder (Rule C — pure CPU arrays):
## 1. WFC Lofoten Rorbu Cove Outposts (stilted crimson/ochre fishing cabins, cod-drying racks, wooden piers & moored sjark boats)
## 2. WFC Cliff-Top Lighthouse & Keeper Compounds (stone parapet walls, paved courtyard, keeper halls, grand lighthouse & fog-bell tower)
## 3. WFC Hilltop Stave Chapels & Mountain Hermitages (dry-stone churchyard, lychgate, hermit cell & tiered stave chapel / belfry spire)

const ZONE_SHORE: int = 1
const ZONE_WATER: int = 2
const ZONE_COMPOUND_EDGE: int = 1
const ZONE_COMPOUND_CORE: int = 2
const ZONE_SANCTUARY_EDGE: int = 1
const ZONE_SANCTUARY_CENTER: int = 2

const COVE_GRID_W: int = 5
const COVE_GRID_H: int = 4
const COVE_CELL_M: float = 10.4

const COMPOUND_GRID_W: int = 4
const COMPOUND_GRID_H: int = 4
const COMPOUND_CELL_M: float = 7.8

const CHAPEL_GRID_W: int = 3
const CHAPEL_GRID_H: int = 3
const CHAPEL_CELL_M: float = 7.2

# Untinted 1900s Nordic architectural palette (alpha = 0.0 -> untinted in stylized_prop.gdshader; alpha = 0.5 -> warm candle/oil-lamp emission)
const COL_RORBU_CRIMSON := Color(0.72, 0.16, 0.13, 0.0)
const COL_RORBU_OCHRE := Color(0.82, 0.58, 0.18, 0.0)
const COL_WHITE_WALL := Color(0.93, 0.94, 0.95, 0.0)
const COL_SLATE_ROOF := Color(0.16, 0.19, 0.24, 0.0)
const COL_RED_TILE_ROOF := Color(0.64, 0.18, 0.12, 0.0)
const COL_TIMBER_PIER := Color(0.42, 0.31, 0.21, 0.0)
const COL_DARK_PILING := Color(0.22, 0.16, 0.11, 0.0)
const COL_TARRED_STAVE := Color(0.17, 0.12, 0.09, 0.0)
const COL_TURF_MOSS_ROOF := Color(0.23, 0.41, 0.18, 0.0)
const COL_BRONZE_BELL := Color(0.66, 0.52, 0.22, 0.0)
const COL_STONE_MASONRY := Color(0.32, 0.35, 0.40, 0.0)
const COL_STONE_PAVING := Color(0.44, 0.46, 0.50, 0.0)
const COL_BOAT_HULL := Color(0.18, 0.38, 0.56, 0.0)
const COL_WARM_WINDOW := Color(1.0, 0.78, 0.30, 0.5)

var _cove_solver: WfcStructureSolver
var _compound_solver: WfcStructureSolver
var _chapel_solver: WfcStructureSolver


func _init() -> void:
	_cove_solver = _create_rorbu_cove_ruleset()
	_compound_solver = _create_cliff_compound_ruleset()
	_chapel_solver = _create_hilltop_chapel_ruleset()


func build_rorbu_cove_geometry(feat: Dictionary, build_collision: bool) -> Dictionary:
	var sea: float = float(feat["sea_level_m"])
	var bench_y: float = float(feat["pad_elevation_m"])
	var seaward_u: Vector2 = feat["axis_u"] # Points from shore (+gz) out into cove water
	var right_v := Vector2(-seaward_u.y, seaward_u.x)
	var seed_val: int = int(feat["salt"])

	# Rows gz = 0..1 sit on coastal bench; rows gz = 2..3 step out into shallow turquoise cove water
	var zones := PackedInt32Array()
	zones.resize(COVE_GRID_W * COVE_GRID_H)
	for gz in range(COVE_GRID_H):
		var z_bit: int = ZONE_SHORE if gz <= 1 else ZONE_WATER
		for gx in range(COVE_GRID_W):
			zones[gz * COVE_GRID_W + gx] = z_bit

	# Pin at least 1 waterfront pier nexus at (2, 1) -> (2, 2) so cabins always connect out to over-water piers
	var pinned := {
		1 * COVE_GRID_W + 2: &"SHORE_PIER_HEAD",
		2 * COVE_GRID_W + 2: &"PIER_WALKWAY",
	}
	var borders: Array[StringName] = [&"LAND", &"SIDE", &"SEA", &"SIDE"]
	var tiles: Array[StringName] = _cove_solver.solve(
		COVE_GRID_W, COVE_GRID_H, zones, borders, pinned, seed_val
	)

	var vertices := PackedVector3Array()
	var colors := PackedColorArray()
	var indices := PackedInt32Array()
	var deck_y: float = bench_y + 0.35

	for gz in range(COVE_GRID_H):
		var local_s: float = (float(gz) - float(COVE_GRID_H - 1) * 0.5) * COVE_CELL_M
		for gx in range(COVE_GRID_W):
			var local_w: float = (float(gx) - float(COVE_GRID_W - 1) * 0.5) * COVE_CELL_M
			var cell_origin: Vector2 = seaward_u * local_s + right_v * local_w
			var tid: StringName = tiles[gz * COVE_GRID_W + gx]
			var cell_hash: float = _quick_hash(gx, gz, seed_val)
			_emit_cove_module(
				vertices, colors, indices, tid, cell_origin, seaward_u, right_v, sea, deck_y, cell_hash
			)

	# Guarantee 2..4 anchored Nordic sjark fishing boats bobbing in the sheltered cove harbor just off the piers!
	var harbor_boat_count: int = 2 + (absi(seed_val) % 3)
	var hull_palette: Array[Color] = [
		COL_BOAT_HULL,
		Color(0.68, 0.18, 0.15, 0.0), # Classic crimson trawler hull
		Color(0.14, 0.46, 0.48, 0.0), # Nordic fjord-teal hull
		Color(0.88, 0.90, 0.92, 0.0), # White coastal cutter hull
	]
	for b_idx in range(harbor_boat_count):
		var h1: float = _quick_hash(b_idx * 7 + 3, 19, seed_val)
		var h2: float = _quick_hash(b_idx * 11 + 5, 31, seed_val)
		var h3: float = _quick_hash(b_idx * 13 + 9, 47, seed_val)
		var s_out: float = float(COVE_GRID_H) * COVE_CELL_M * 0.5 + lerpf(12.0, 44.0, h1)
		var lat_slot: float = (float(b_idx) - float(harbor_boat_count - 1) * 0.5) * 18.5 + (h2 - 0.5) * 8.0
		var boat_origin: Vector2 = seaward_u * s_out + right_v * lat_slot
		var yaw_ang: float = (h3 - 0.5) * 1.35
		var boat_fwd: Vector2 = (-seaward_u).rotated(yaw_ang) # Pointed bows generally face into the sheltered bay/wind
		var boat_len: float = lerpf(11.0, 15.2, h2)
		var hull_col: Color = hull_palette[(b_idx + absi(seed_val)) % hull_palette.size()]
		_append_nordic_fishing_boat(
			vertices, colors, indices, boat_origin, boat_fwd, sea, boat_len, hull_col
		)

	return _finalize_arrays(vertices, colors, indices, build_collision)


func build_cliff_compound_geometry(feat: Dictionary, build_collision: bool) -> Dictionary:
	var pad_y: float = float(feat["pad_elevation_m"])
	var seaward_u: Vector2 = feat["axis_u"]
	var right_v := Vector2(-seaward_u.y, seaward_u.x)
	var seed_val: int = int(feat["salt"])

	var zones := PackedInt32Array()
	zones.resize(COMPOUND_GRID_W * COMPOUND_GRID_H)
	for gz in range(COMPOUND_GRID_H):
		for gx in range(COMPOUND_GRID_W):
			var is_edge: bool = (gx == 0 or gx == COMPOUND_GRID_W - 1 or gz == 0 or gz == COMPOUND_GRID_H - 1)
			zones[gz * COMPOUND_GRID_W + gx] = ZONE_COMPOUND_EDGE if is_edge else ZONE_COMPOUND_CORE

	# Pin exactly one Grand Lighthouse Tower on the seaward-facing core cell so every compound has a hero spire
	var lighthouse_cell: int = 2 * COMPOUND_GRID_W + (1 if (seed_val & 1) == 0 else 2)
	var pinned := {
		lighthouse_cell: &"GRAND_LIGHTHOUSE",
	}
	var borders: Array[StringName] = [&"OUTSIDE", &"OUTSIDE", &"OUTSIDE", &"OUTSIDE"]
	var tiles: Array[StringName] = _compound_solver.solve(
		COMPOUND_GRID_W, COMPOUND_GRID_H, zones, borders, pinned, seed_val
	)

	var vertices := PackedVector3Array()
	var colors := PackedColorArray()
	var indices := PackedInt32Array()

	# No gray concrete slab: each building & low perimeter seawall roots its own footprint directly into the grassy cliff crown!
	for gz in range(COMPOUND_GRID_H):
		var local_s: float = (float(gz) - float(COMPOUND_GRID_H - 1) * 0.5) * COMPOUND_CELL_M
		for gx in range(COMPOUND_GRID_W):
			var local_w: float = (float(gx) - float(COMPOUND_GRID_W - 1) * 0.5) * COMPOUND_CELL_M
			var cell_origin: Vector2 = seaward_u * local_s + right_v * local_w
			var tid: StringName = tiles[gz * COMPOUND_GRID_W + gx]
			var cell_hash: float = _quick_hash(gx, gz, seed_val)
			_emit_compound_module(
				vertices, colors, indices, tid, cell_origin, seaward_u, right_v, pad_y, cell_hash
			)

	return _finalize_arrays(vertices, colors, indices, build_collision)


func build_hilltop_chapel_geometry(feat: Dictionary, build_collision: bool) -> Dictionary:
	var pad_y: float = float(feat["pad_elevation_m"])
	var vista_u: Vector2 = feat["axis_u"] # Points toward the downhill panoramic fjord vista
	var right_v := Vector2(-vista_u.y, vista_u.x)
	var seed_val: int = int(feat["salt"])
	var is_stave_kirke: bool = bool(feat.get("is_stave_kirke", true))

	var zones := PackedInt32Array()
	zones.resize(CHAPEL_GRID_W * CHAPEL_GRID_H)
	for gz in range(CHAPEL_GRID_H):
		for gx in range(CHAPEL_GRID_W):
			var is_center: bool = (gx == 1 and gz == 1)
			zones[gz * CHAPEL_GRID_W + gx] = ZONE_SANCTUARY_CENTER if is_center else ZONE_SANCTUARY_EDGE

	var hero_id: StringName = &"STAVE_CHAPEL" if is_stave_kirke else &"STONE_HERMITAGE_CHAPEL"
	# Pin the chapel at center (1,1) and a rustic timber lychgate entrance at the vista brow (1,2)
	var pinned := {
		4: hero_id,
		7: &"LYCHGATE_S",
	}
	var borders: Array[StringName] = [&"MOOR", &"MOOR", &"MOOR", &"MOOR"]
	var tiles: Array[StringName] = _chapel_solver.solve(
		CHAPEL_GRID_W, CHAPEL_GRID_H, zones, borders, pinned, seed_val
	)

	var vertices := PackedVector3Array()
	var colors := PackedColorArray()
	var indices := PackedInt32Array()

	# No concrete base or paving slab: chapel, hermit cell, cross & low dry-stone wall sit directly in the natural hilltop grass!
	for gz in range(CHAPEL_GRID_H):
		var local_s: float = (float(gz) - 1.0) * CHAPEL_CELL_M
		for gx in range(CHAPEL_GRID_W):
			var local_w: float = (float(gx) - 1.0) * CHAPEL_CELL_M
			var cell_origin: Vector2 = vista_u * local_s + right_v * local_w
			var tid: StringName = tiles[gz * CHAPEL_GRID_W + gx]
			var cell_hash: float = _quick_hash(gx, gz, seed_val)
			_emit_chapel_module(
				vertices, colors, indices, tid, cell_origin, vista_u, right_v, pad_y, cell_hash
			)

	return _finalize_arrays(vertices, colors, indices, build_collision)


func _create_rorbu_cove_ruleset() -> WfcStructureSolver:
	var s := WfcStructureSolver.new()
	# Sockets: LAND (shore back), SIDE (shore edge), DECK (wooden boardwalk), PIER (over-water pier), SEA (open cove water)
	s.add_tile(&"RORBU_CRIMSON", 2.8, &"LAND", &"DECK", &"DECK", &"DECK", ZONE_SHORE)
	s.add_tile(&"RORBU_CRIMSON_EDGE_W", 1.6, &"LAND", &"DECK", &"DECK", &"SIDE", ZONE_SHORE)
	s.add_tile(&"RORBU_CRIMSON_EDGE_E", 1.6, &"LAND", &"SIDE", &"DECK", &"DECK", ZONE_SHORE)
	s.add_tile(&"BRYGGE_OCHRE", 1.9, &"DECK", &"DECK", &"DECK", &"DECK", ZONE_SHORE)
	s.add_tile(&"DRYING_RACK_DECK", 1.7, &"LAND", &"DECK", &"DECK", &"DECK", ZONE_SHORE)
	s.add_tile(&"SHORE_BOARDWALK", 2.2, &"DECK", &"DECK", &"SEA", &"DECK", ZONE_SHORE)
	s.add_tile(&"SHORE_PIER_HEAD", 2.4, &"DECK", &"DECK", &"PIER", &"DECK", ZONE_SHORE)
	s.add_tile(&"SHORE_MARGIN_W", 1.5, &"LAND", &"DECK", &"SEA", &"SIDE", ZONE_SHORE)
	s.add_tile(&"SHORE_MARGIN_E", 1.5, &"LAND", &"SIDE", &"SEA", &"DECK", ZONE_SHORE)

	# Seaward cove water row modules
	s.add_tile(&"PIER_WALKWAY", 2.4, &"PIER", &"SEA", &"PIER", &"SEA", ZONE_WATER)
	s.add_tile(&"PIER_BRANCH_EW", 1.4, &"PIER", &"PIER", &"SEA", &"PIER", ZONE_WATER)
	s.add_tile(&"STILT_BOATHOUSE_W", 1.8, &"SEA", &"PIER", &"SEA", &"SIDE", ZONE_WATER)
	s.add_tile(&"STILT_BOATHOUSE_E", 1.8, &"SEA", &"SIDE", &"SEA", &"PIER", ZONE_WATER)
	s.add_tile(&"STILT_BOATHOUSE_MID", 1.9, &"PIER", &"SEA", &"SEA", &"SEA", ZONE_WATER)
	s.add_tile(&"PIER_MOORING_BOAT", 2.5, &"PIER", &"SEA", &"SEA", &"SEA", ZONE_WATER)
	s.add_tile(&"OPEN_WATER", 3.5, &"SEA", &"SEA", &"SEA", &"SEA", ZONE_WATER)
	s.add_tile(&"OPEN_WATER_W", 2.2, &"SEA", &"SEA", &"SEA", &"SIDE", ZONE_WATER)
	s.add_tile(&"OPEN_WATER_E", 2.2, &"SEA", &"SIDE", &"SEA", &"SEA", ZONE_WATER)

	s.finalize_ruleset()
	return s


func _create_cliff_compound_ruleset() -> WfcStructureSolver:
	var s := WfcStructureSolver.new()
	# Perimeter parapet & gate modules on ZONE_COMPOUND_EDGE, courtyard/lighthouse/keeper halls on ZONE_COMPOUND_CORE
	s.add_tile(&"PARAPET_EDGE_N", 2.0, &"OUTSIDE", &"WALL_HZ", &"COURT", &"WALL_HZ", ZONE_COMPOUND_EDGE)
	s.add_tile(&"PARAPET_EDGE_S", 2.0, &"COURT", &"WALL_HZ", &"OUTSIDE", &"WALL_HZ", ZONE_COMPOUND_EDGE)
	s.add_tile(&"PARAPET_EDGE_E", 2.0, &"WALL_VT", &"OUTSIDE", &"WALL_VT", &"COURT", ZONE_COMPOUND_EDGE)
	s.add_tile(&"PARAPET_EDGE_W", 2.0, &"WALL_VT", &"COURT", &"WALL_VT", &"OUTSIDE", ZONE_COMPOUND_EDGE)
	s.add_tile(&"BASTION_NW", 2.0, &"OUTSIDE", &"WALL_HZ", &"WALL_VT", &"OUTSIDE", ZONE_COMPOUND_EDGE)
	s.add_tile(&"BASTION_NE", 2.0, &"OUTSIDE", &"OUTSIDE", &"WALL_VT", &"WALL_HZ", ZONE_COMPOUND_EDGE)
	s.add_tile(&"BASTION_SW", 2.0, &"WALL_VT", &"WALL_HZ", &"OUTSIDE", &"OUTSIDE", ZONE_COMPOUND_EDGE)
	s.add_tile(&"BASTION_SE", 2.0, &"WALL_VT", &"OUTSIDE", &"OUTSIDE", &"WALL_HZ", ZONE_COMPOUND_EDGE)

	s.add_tile(&"GRAND_LIGHTHOUSE", 1.0, &"COURT", &"COURT", &"COURT", &"COURT", ZONE_COMPOUND_CORE)
	s.add_tile(&"KEEPER_COTTAGE", 2.6, &"COURT", &"COURT", &"COURT", &"COURT", ZONE_COMPOUND_CORE)
	s.add_tile(&"FOG_BELL_TOWER", 1.4, &"COURT", &"COURT", &"COURT", &"COURT", ZONE_COMPOUND_CORE)
	s.add_tile(&"PAVED_COURTYARD", 2.0, &"COURT", &"COURT", &"COURT", &"COURT", ZONE_COMPOUND_CORE)

	s.finalize_ruleset()
	return s


func _create_hilltop_chapel_ruleset() -> WfcStructureSolver:
	var s := WfcStructureSolver.new()
	# 3x3 rustic churchyard / hermitage cloister perimeter & central sanctuary
	s.add_tile(&"DYKE_N", 2.0, &"MOOR", &"DYKE_H", &"YARD", &"DYKE_H", ZONE_SANCTUARY_EDGE)
	s.add_tile(&"HERMIT_CELL_N", 1.8, &"MOOR", &"DYKE_H", &"YARD", &"DYKE_H", ZONE_SANCTUARY_EDGE)
	s.add_tile(&"LYCHGATE_S", 2.0, &"YARD", &"DYKE_H", &"MOOR", &"DYKE_H", ZONE_SANCTUARY_EDGE)
	s.add_tile(&"DYKE_E", 2.0, &"DYKE_V", &"MOOR", &"DYKE_V", &"YARD", ZONE_SANCTUARY_EDGE)
	s.add_tile(&"WAYSIDE_CROSS_E", 1.7, &"DYKE_V", &"MOOR", &"DYKE_V", &"YARD", ZONE_SANCTUARY_EDGE)
	s.add_tile(&"DYKE_W", 2.0, &"DYKE_V", &"YARD", &"DYKE_V", &"MOOR", ZONE_SANCTUARY_EDGE)
	s.add_tile(&"HERMIT_CELL_W", 1.5, &"DYKE_V", &"YARD", &"DYKE_V", &"MOOR", ZONE_SANCTUARY_EDGE)
	s.add_tile(&"CAIRN_CORNER_NW", 2.0, &"MOOR", &"DYKE_H", &"DYKE_V", &"MOOR", ZONE_SANCTUARY_EDGE)
	s.add_tile(&"CAIRN_CORNER_NE", 2.0, &"MOOR", &"MOOR", &"DYKE_V", &"DYKE_H", ZONE_SANCTUARY_EDGE)
	s.add_tile(&"CAIRN_CORNER_SW", 2.0, &"DYKE_V", &"DYKE_H", &"MOOR", &"MOOR", ZONE_SANCTUARY_EDGE)
	s.add_tile(&"CAIRN_CORNER_SE", 2.0, &"DYKE_V", &"MOOR", &"MOOR", &"DYKE_H", ZONE_SANCTUARY_EDGE)

	s.add_tile(&"STAVE_CHAPEL", 1.0, &"YARD", &"YARD", &"YARD", &"YARD", ZONE_SANCTUARY_CENTER)
	s.add_tile(&"STONE_HERMITAGE_CHAPEL", 1.0, &"YARD", &"YARD", &"YARD", &"YARD", ZONE_SANCTUARY_CENTER)

	s.finalize_ruleset()
	return s


func _emit_cove_module(
	vertices: PackedVector3Array,
	colors: PackedColorArray,
	indices: PackedInt32Array,
	tid: StringName,
	origin: Vector2,
	dir_u: Vector2,
	dir_v: Vector2,
	sea: float,
	deck_y: float,
	h_rand: float
) -> void:
	if tid.begins_with("OPEN_WATER") or tid.begins_with("SHORE_MARGIN"):
		return

	var piling_bot: float = sea - 5.5

	# Timber pier / boardwalk deck + 4 corner pilings
	_append_oriented_box(
		vertices, colors, indices,
		origin, dir_u, dir_v,
		deck_y - 0.32, deck_y,
		COVE_CELL_M * 0.96, COVE_CELL_M * 0.96,
		COL_TIMBER_PIER
	)
	for ps in [-1.0, 1.0]:
		for pw in [-1.0, 1.0]:
			var post_p: Vector2 = origin + dir_u * (ps * COVE_CELL_M * 0.38) + dir_v * (pw * COVE_CELL_M * 0.38)
			_append_oriented_box(
				vertices, colors, indices,
				post_p, dir_u, dir_v,
				piling_bot, deck_y,
				0.48, 0.48,
				COL_DARK_PILING
			)

	if tid.begins_with("RORBU_CRIMSON"):
		var rot_90: bool = h_rand > 0.5
		var b_u: Vector2 = dir_v if rot_90 else dir_u
		var b_v: Vector2 = -dir_u if rot_90 else dir_v
		_append_gabled_house(
			vertices, colors, indices,
			origin, b_u, b_v,
			deck_y, 5.2, 3.4,
			8.4, 6.6,
			COL_RORBU_CRIMSON, COL_SLATE_ROOF
		)
	elif tid == &"BRYGGE_OCHRE":
		# Tall 2-story golden-ochre coastal warehouse loft
		_append_gabled_house(
			vertices, colors, indices,
			origin, dir_u, dir_v,
			deck_y, 8.2, 4.0,
			8.8, 7.2,
			COL_RORBU_OCHRE, COL_SLATE_ROOF
		)
	elif tid == &"DRYING_RACK_DECK":
		# Traditional Lofoten A-frame timber cod-drying rack (hjell)
		for side_w in [-2.8, 2.8]:
			var leg_p: Vector2 = origin + dir_v * side_w
			_append_oriented_box(vertices, colors, indices, leg_p, dir_u, dir_v, deck_y, deck_y + 4.4, 7.4, 0.48, COL_TIMBER_PIER)
		_append_oriented_box(vertices, colors, indices, origin, dir_u, dir_v, deck_y + 4.1, deck_y + 4.7, 7.8, 6.4, COL_DARK_PILING)
	elif tid.begins_with("STILT_BOATHOUSE"):
		var wall_col: Color = COL_RORBU_CRIMSON if h_rand < 0.62 else COL_RORBU_OCHRE
		_append_gabled_house(
			vertices, colors, indices,
			origin, dir_u, dir_v,
			deck_y, 4.8, 3.2,
			8.6, 6.8,
			wall_col, COL_SLATE_ROOF
		)
	elif tid == &"PIER_MOORING_BOAT":
		# Lantern bollard on pier + moored Nordic sjark fishing cutter right alongside at sea level!
		var lamp_p: Vector2 = origin - dir_u * 2.2
		_append_oriented_box(vertices, colors, indices, lamp_p, dir_u, dir_v, deck_y, deck_y + 3.0, 0.40, 0.40, COL_DARK_PILING)
		_append_oriented_box(vertices, colors, indices, lamp_p, dir_u, dir_v, deck_y + 3.0, deck_y + 3.7, 0.65, 0.65, COL_WARM_WINDOW)

		var boat_side: float = 1.0 if h_rand > 0.5 else -1.0
		var boat_p: Vector2 = origin + dir_v * (boat_side * (COVE_CELL_M * 0.74))
		var pier_hull_col: Color = COL_BOAT_HULL if h_rand < 0.6 else Color(0.68, 0.18, 0.15, 0.0)
		_append_nordic_fishing_boat(vertices, colors, indices, boat_p, -dir_u, sea, 12.2, pier_hull_col)


func _emit_compound_module(
	vertices: PackedVector3Array,
	colors: PackedColorArray,
	indices: PackedInt32Array,
	tid: StringName,
	origin: Vector2,
	dir_u: Vector2,
	dir_v: Vector2,
	floor_y: float,
	h_rand: float
) -> void:
	# Natural grassy headland forms the courtyard ground; individual structures & low seawalls root -3.2m straight into the turf!
	var half_c: float = COMPOUND_CELL_M * 0.46
	var sink_y: float = floor_y - 3.2
	if tid == &"PARAPET_EDGE_N":
		if h_rand > 0.30:
			_append_oriented_box(vertices, colors, indices, origin - dir_u * (half_c - 0.4), dir_u, dir_v, sink_y, floor_y + 1.05, 0.75, COMPOUND_CELL_M * 0.88, COL_STONE_MASONRY)
	elif tid == &"PARAPET_EDGE_S":
		if h_rand > 0.30:
			_append_oriented_box(vertices, colors, indices, origin + dir_u * (half_c - 0.4), dir_u, dir_v, sink_y, floor_y + 1.05, 0.75, COMPOUND_CELL_M * 0.88, COL_STONE_MASONRY)
	elif tid == &"PARAPET_EDGE_E":
		if h_rand > 0.30:
			_append_oriented_box(vertices, colors, indices, origin + dir_v * (half_c - 0.4), dir_u, dir_v, sink_y, floor_y + 1.05, COMPOUND_CELL_M * 0.88, 0.75, COL_STONE_MASONRY)
	elif tid == &"PARAPET_EDGE_W":
		if h_rand > 0.30:
			_append_oriented_box(vertices, colors, indices, origin - dir_v * (half_c - 0.4), dir_u, dir_v, sink_y, floor_y + 1.05, COMPOUND_CELL_M * 0.88, 0.75, COL_STONE_MASONRY)
	elif tid.begins_with("BASTION_"):
		if h_rand > 0.35:
			_append_octagonal_frustum(vertices, colors, indices, origin, sink_y, floor_y + 1.8, 1.45, 1.15, COL_STONE_MASONRY)
	elif tid == &"KEEPER_COTTAGE":
		var rot_90: bool = h_rand > 0.5
		var b_u: Vector2 = dir_v if rot_90 else dir_u
		var b_v: Vector2 = -dir_u if rot_90 else dir_v
		_append_gabled_house(
			vertices, colors, indices,
			origin, b_u, b_v,
			floor_y, 4.2, 2.7,
			6.4, 5.0,
			COL_WHITE_WALL, COL_RED_TILE_ROOF,
			3.2
		)
	elif tid == &"FOG_BELL_TOWER":
		_append_oriented_box(vertices, colors, indices, origin, dir_u, dir_v, sink_y, floor_y + 1.8, 2.8, 2.8, COL_STONE_MASONRY)
		for px_s in [-1.05, 1.05]:
			for pz_s in [-1.05, 1.05]:
				var post_p: Vector2 = origin + dir_u * px_s + dir_v * pz_s
				_append_oriented_box(vertices, colors, indices, post_p, dir_u, dir_v, floor_y + 1.8, floor_y + 6.8, 0.36, 0.36, COL_TARRED_STAVE)
		_append_octagonal_frustum(vertices, colors, indices, origin, floor_y + 4.9, floor_y + 6.2, 0.85, 0.42, COL_BRONZE_BELL)
		_append_octagonal_frustum(vertices, colors, indices, origin, floor_y + 6.7, floor_y + 9.0, 2.2, 0.08, COL_SLATE_ROOF)
	elif tid == &"GRAND_LIGHTHOUSE":
		_append_octagonal_frustum(vertices, colors, indices, origin, floor_y - 4.5, floor_y + 5.2, 3.3, 2.9, COL_STONE_MASONRY)
		_append_octagonal_frustum(vertices, colors, indices, origin, floor_y + 5.2, floor_y + 13.0, 2.8, 2.35, COL_WHITE_WALL)
		_append_octagonal_frustum(vertices, colors, indices, origin, floor_y + 13.0, floor_y + 19.5, 2.35, 1.98, COL_RORBU_CRIMSON)
		_append_octagonal_frustum(vertices, colors, indices, origin, floor_y + 19.5, floor_y + 24.0, 1.98, 1.75, COL_WHITE_WALL)
		_append_octagonal_frustum(vertices, colors, indices, origin, floor_y + 24.0, floor_y + 25.0, 2.35, 2.35, COL_SLATE_ROOF)
		_append_octagonal_frustum(vertices, colors, indices, origin, floor_y + 25.0, floor_y + 28.2, 1.62, 1.62, COL_WARM_WINDOW)
		_append_octagonal_frustum(vertices, colors, indices, origin, floor_y + 28.2, floor_y + 30.8, 1.90, 0.10, COL_RED_TILE_ROOF)


func _emit_chapel_module(
	vertices: PackedVector3Array,
	colors: PackedColorArray,
	indices: PackedInt32Array,
	tid: StringName,
	origin: Vector2,
	dir_u: Vector2,
	dir_v: Vector2,
	floor_y: float,
	_h_rand: float
) -> void:
	var half_c: float = CHAPEL_CELL_M * 0.46
	var sink_y: float = floor_y - 2.8
	# Pure natural moorland grass floor (zero paving slabs, zero stone perimeter box!) —
	# the church, tiny turf-roofed hermit hut, wayside cross & timber lychgate sit directly in the grass!
	if tid == &"HERMIT_CELL_N":
		_append_gabled_house(
			vertices, colors, indices,
			origin + dir_u * 0.6, dir_v, -dir_u,
			floor_y, 2.5, 1.6,
			4.8, 3.6,
			COL_TIMBER_PIER, COL_TURF_MOSS_ROOF,
			2.8
		)
	elif tid == &"WAYSIDE_CROSS_E":
		_append_oriented_box(vertices, colors, indices, origin, dir_u, dir_v, sink_y, floor_y + 0.75, 1.25, 1.25, COL_STONE_MASONRY)
		_append_oriented_box(vertices, colors, indices, origin, dir_u, dir_v, floor_y + 0.75, floor_y + 4.0, 0.42, 0.42, COL_STONE_PAVING)
		_append_oriented_box(vertices, colors, indices, origin, dir_u, dir_v, floor_y + 2.75, floor_y + 3.2, 0.44, 1.75, COL_STONE_PAVING)
	elif tid == &"HERMIT_CELL_W":
		_append_gabled_house(
			vertices, colors, indices,
			origin + dir_v * 0.6, dir_u, dir_v,
			floor_y, 2.4, 1.5,
			4.6, 3.5,
			COL_TIMBER_PIER, COL_TURF_MOSS_ROOF,
			2.8
		)
	elif tid == &"LYCHGATE_S":
		for side_s in [-1.0, 1.0]:
			var post_p: Vector2 = origin + dir_u * (half_c - 0.35) + dir_v * (side_s * 1.25)
			_append_oriented_box(vertices, colors, indices, post_p, dir_u, dir_v, sink_y, floor_y + 2.5, 0.38, 0.38, COL_TARRED_STAVE)
		_append_gabled_house(
			vertices, colors, indices,
			origin + dir_u * (half_c - 0.35), dir_v, -dir_u,
			floor_y + 2.3, 0.35, 1.35,
			3.4, 2.2,
			COL_TARRED_STAVE, COL_SLATE_ROOF
		)
	elif tid == &"STAVE_CHAPEL":
		_append_gabled_house(
			vertices, colors, indices,
			origin, dir_u, dir_v,
			floor_y, 3.8, 2.8,
			8.8, 6.8,
			COL_TARRED_STAVE, COL_DARK_PILING,
			3.0
		)
		_append_gabled_house(
			vertices, colors, indices,
			origin, dir_u, dir_v,
			floor_y + 3.4, 3.4, 3.0,
			5.8, 4.2,
			COL_TARRED_STAVE, COL_SLATE_ROOF
		)
		_append_octagonal_frustum(vertices, colors, indices, origin, floor_y + 8.2, floor_y + 11.4, 1.35, 1.18, COL_TARRED_STAVE)
		_append_octagonal_frustum(vertices, colors, indices, origin, floor_y + 11.4, floor_y + 12.6, 1.05, 1.05, COL_WARM_WINDOW)
		_append_octagonal_frustum(vertices, colors, indices, origin, floor_y + 12.6, floor_y + 17.6, 1.28, 0.08, COL_SLATE_ROOF)
		_append_oriented_box(vertices, colors, indices, origin, dir_u, dir_v, floor_y + 17.4, floor_y + 19.2, 0.18, 0.18, COL_BRONZE_BELL)
		_append_oriented_box(vertices, colors, indices, origin, dir_u, dir_v, floor_y + 18.2, floor_y + 18.42, 0.18, 1.15, COL_BRONZE_BELL)
	elif tid == &"STONE_HERMITAGE_CHAPEL":
		_append_gabled_house(
			vertices, colors, indices,
			origin, dir_u, dir_v,
			floor_y, 4.4, 3.2,
			8.6, 6.0,
			COL_WHITE_WALL, COL_SLATE_ROOF,
			3.0
		)
		_append_gabled_house(
			vertices, colors, indices,
			origin - dir_u * 4.8, dir_u, dir_v,
			floor_y, 3.1, 2.0,
			2.8, 4.2,
			COL_STONE_MASONRY, COL_SLATE_ROOF,
			3.0
		)
		var belfry_p: Vector2 = origin + dir_u * 3.8
		_append_oriented_box(vertices, colors, indices, belfry_p, dir_u, dir_v, floor_y + 6.8, floor_y + 10.6, 1.1, 2.2, COL_WHITE_WALL)
		_append_octagonal_frustum(vertices, colors, indices, belfry_p, floor_y + 8.2, floor_y + 9.4, 0.55, 0.35, COL_BRONZE_BELL)
		_append_octagonal_frustum(vertices, colors, indices, belfry_p, floor_y + 10.6, floor_y + 13.8, 1.25, 0.08, COL_SLATE_ROOF)
		_append_oriented_box(vertices, colors, indices, belfry_p, dir_u, dir_v, floor_y + 13.6, floor_y + 15.1, 0.16, 0.16, COL_BRONZE_BELL)
		_append_oriented_box(vertices, colors, indices, belfry_p, dir_u, dir_v, floor_y + 14.3, y_floor_off(floor_y, 14.5), 0.16, 0.95, COL_BRONZE_BELL)


func y_floor_off(y_base: float, dy: float) -> float:
	return y_base + dy


func _append_gabled_house(
	vertices: PackedVector3Array,
	colors: PackedColorArray,
	indices: PackedInt32Array,
	center_xz: Vector2,
	dir_u: Vector2,
	dir_v: Vector2,
	y_floor: float,
	wall_h: float,
	roof_rise: float,
	len_u: float,
	width_v: float,
	wall_col: Color,
	roof_col: Color,
	foundation_sink_m: float = 0.0
) -> void:
	var y_eave: float = y_floor + wall_h
	var y_ridge: float = y_eave + roof_rise
	_append_oriented_box(vertices, colors, indices, center_xz, dir_u, dir_v, y_floor - foundation_sink_m, y_eave, len_u, width_v, wall_col)

	# Warm glowing side & gable window bands slightly proud of the timber walls
	_append_oriented_box(
		vertices, colors, indices,
		center_xz, dir_u, dir_v,
		y_floor + wall_h * 0.36, y_floor + wall_h * 0.68,
		len_u * 0.62, width_v + 0.16,
		COL_WARM_WINDOW
	)

	# Steep Nordic pitched gable roof with overhanging eaves
	var rl: float = len_u * 0.5 + 0.42
	var rw: float = width_v * 0.5 + 0.45
	var base: int = vertices.size()

	var p_nw: Vector2 = center_xz - dir_u * rl - dir_v * rw
	var p_ne: Vector2 = center_xz - dir_u * rl + dir_v * rw
	var p_sw: Vector2 = center_xz + dir_u * rl - dir_v * rw
	var p_se: Vector2 = center_xz + dir_u * rl + dir_v * rw
	var p_rn: Vector2 = center_xz - dir_u * rl
	var p_rs: Vector2 = center_xz + dir_u * rl

	vertices.append(Vector3(p_nw.x, y_eave - 0.1, p_nw.y)) # 0
	vertices.append(Vector3(p_ne.x, y_eave - 0.1, p_ne.y)) # 1
	vertices.append(Vector3(p_sw.x, y_eave - 0.1, p_sw.y)) # 2
	vertices.append(Vector3(p_se.x, y_eave - 0.1, p_se.y)) # 3
	vertices.append(Vector3(p_rn.x, y_ridge, p_rn.y))      # 4
	vertices.append(Vector3(p_rs.x, y_ridge, p_rs.y))      # 5

	for _i in range(6):
		colors.append(roof_col)

	var n_west := Vector3(-dir_v.x, 0.85, -dir_v.y)
	var n_east := Vector3(dir_v.x, 0.85, dir_v.y)
	var n_north := Vector3(-dir_u.x, 0.1, -dir_u.y)
	var n_south := Vector3(dir_u.x, 0.1, dir_u.y)

	_emit_tri(vertices, indices, base + 0, base + 2, base + 5, n_west)
	_emit_tri(vertices, indices, base + 0, base + 5, base + 4, n_west)
	_emit_tri(vertices, indices, base + 1, base + 4, base + 5, n_east)
	_emit_tri(vertices, indices, base + 1, base + 5, base + 3, n_east)

	# Gable end triangles painted in cabin wall color
	var g_base: int = vertices.size()
	vertices.append(Vector3(p_nw.x, y_eave - 0.1, p_nw.y))
	vertices.append(Vector3(p_ne.x, y_eave - 0.1, p_ne.y))
	vertices.append(Vector3(p_rn.x, y_ridge, p_rn.y))
	vertices.append(Vector3(p_sw.x, y_eave - 0.1, p_sw.y))
	vertices.append(Vector3(p_se.x, y_eave - 0.1, p_se.y))
	vertices.append(Vector3(p_rs.x, y_ridge, p_rs.y))
	for _i in range(6):
		colors.append(wall_col)
	_emit_tri(vertices, indices, g_base + 0, g_base + 1, g_base + 2, n_north)
	_emit_tri(vertices, indices, g_base + 3, g_base + 5, g_base + 4, n_south)


func _append_oriented_box(
	vertices: PackedVector3Array,
	colors: PackedColorArray,
	indices: PackedInt32Array,
	center_xz: Vector2,
	dir_u: Vector2,
	dir_v: Vector2,
	y_bot: float,
	y_top: float,
	len_u: float,
	width_v: float,
	col: Color
) -> void:
	var hu: float = len_u * 0.5
	var hv: float = width_v * 0.5
	var c0: Vector2 = center_xz - dir_u * hu - dir_v * hv
	var c1: Vector2 = center_xz - dir_u * hu + dir_v * hv
	var c2: Vector2 = center_xz + dir_u * hu + dir_v * hv
	var c3: Vector2 = center_xz + dir_u * hu - dir_v * hv

	var base: int = vertices.size()
	for pt in [c0, c1, c2, c3]:
		vertices.append(Vector3(pt.x, y_bot, pt.y))
		colors.append(col.darkened(0.10))
	for pt in [c0, c1, c2, c3]:
		vertices.append(Vector3(pt.x, y_top, pt.y))
		colors.append(col)

	var side_normals: Array[Vector3] = [
		Vector3(-dir_u.x, 0.0, -dir_u.y),
		Vector3(dir_v.x, 0.0, dir_v.y),
		Vector3(dir_u.x, 0.0, dir_u.y),
		Vector3(-dir_v.x, 0.0, -dir_v.y),
	]
	for s_i in range(4):
		var n_i: int = (s_i + 1) % 4
		var b0: int = base + s_i
		var b1: int = base + n_i
		var t0: int = base + 4 + s_i
		var t1: int = base + 4 + n_i
		_emit_tri(vertices, indices, b0, t0, t1, side_normals[s_i])
		_emit_tri(vertices, indices, b0, t1, b1, side_normals[s_i])

	_emit_tri(vertices, indices, base + 4, base + 5, base + 6, Vector3.UP)
	_emit_tri(vertices, indices, base + 4, base + 6, base + 7, Vector3.UP)
	_emit_tri(vertices, indices, base + 0, base + 2, base + 1, Vector3.DOWN)
	_emit_tri(vertices, indices, base + 0, base + 3, base + 2, Vector3.DOWN)


func _append_nordic_fishing_boat(
	vertices: PackedVector3Array,
	colors: PackedColorArray,
	indices: PackedInt32Array,
	center_xz: Vector2,
	fwd_u: Vector2,
	sea: float,
	length_m: float,
	hull_col: Color
) -> void:
	var right_v := Vector2(-fwd_u.y, fwd_u.x)
	var half_l: float = length_m * 0.5
	var half_beam: float = length_m * 0.19
	var keel_y: float = sea - 0.85
	var deck_y: float = sea + 1.35
	var prow_y: float = sea + 2.15

	# 1. Tapered pointed-bow hull (5-point planform: pointed bow prow, port/starboard mid-shoulders, port/starboard stern transom)
	var bow_top: Vector2 = center_xz + fwd_u * (half_l * 1.08)
	var bow_keel: Vector2 = center_xz + fwd_u * (half_l * 0.82)
	var sh_l: Vector2 = center_xz + fwd_u * (half_l * 0.25) - right_v * half_beam
	var sh_r: Vector2 = center_xz + fwd_u * (half_l * 0.25) + right_v * half_beam
	var st_l: Vector2 = center_xz - fwd_u * half_l - right_v * (half_beam * 0.86)
	var st_r: Vector2 = center_xz - fwd_u * half_l + right_v * (half_beam * 0.86)

	var h_base: int = vertices.size()
	# Bottom keel pentagon (0..4)
	vertices.append(Vector3(bow_keel.x, keel_y, bow_keel.y))
	vertices.append(Vector3(sh_r.x * 0.92 + center_xz.x * 0.08, keel_y, sh_r.y * 0.92 + center_xz.y * 0.08))
	vertices.append(Vector3(st_r.x * 0.92 + center_xz.x * 0.08, keel_y, st_r.y * 0.92 + center_xz.y * 0.08))
	vertices.append(Vector3(st_l.x * 0.92 + center_xz.x * 0.08, keel_y, st_l.y * 0.92 + center_xz.y * 0.08))
	vertices.append(Vector3(sh_l.x * 0.92 + center_xz.x * 0.08, keel_y, sh_l.y * 0.92 + center_xz.y * 0.08))
	# Top sheer gunwale pentagon (5..9) with flared bow prow
	vertices.append(Vector3(bow_top.x, prow_y, bow_top.y))
	vertices.append(Vector3(sh_r.x, deck_y + 0.25, sh_r.y))
	vertices.append(Vector3(st_r.x, deck_y, st_r.y))
	vertices.append(Vector3(st_l.x, deck_y, st_l.y))
	vertices.append(Vector3(sh_l.x, deck_y + 0.25, sh_l.y))

	for i in range(10):
		colors.append(hull_col.darkened(0.18) if i < 5 else hull_col)

	var hull_out_dirs: Array[Vector3] = [
		Vector3((fwd_u + right_v).x, 0.2, (fwd_u + right_v).y),
		Vector3(right_v.x, 0.1, right_v.y),
		Vector3(-fwd_u.x, 0.1, -fwd_u.y),
		Vector3(-right_v.x, 0.1, -right_v.y),
		Vector3((fwd_u - right_v).x, 0.2, (fwd_u - right_v).y),
	]
	for s_i in range(5):
		var n_i: int = (s_i + 1) % 5
		_emit_tri(vertices, indices, h_base + s_i, h_base + 5 + s_i, h_base + 5 + n_i, hull_out_dirs[s_i])
		_emit_tri(vertices, indices, h_base + s_i, h_base + 5 + n_i, h_base + n_i, hull_out_dirs[s_i])

	# Timber working deck lid
	var d_base: int = vertices.size()
	for pt_v in [
		Vector3(bow_top.x, prow_y - 0.1, bow_top.y),
		Vector3(sh_r.x, deck_y + 0.15, sh_r.y),
		Vector3(st_r.x, deck_y - 0.05, st_r.y),
		Vector3(st_l.x, deck_y - 0.05, st_l.y),
		Vector3(sh_l.x, deck_y + 0.15, sh_l.y),
	]:
		vertices.append(pt_v)
		colors.append(COL_TIMBER_PIER)
	_emit_tri(vertices, indices, d_base + 0, d_base + 1, d_base + 4, Vector3.UP)
	_emit_tri(vertices, indices, d_base + 4, d_base + 1, d_base + 2, Vector3.UP)
	_emit_tri(vertices, indices, d_base + 4, d_base + 2, d_base + 3, Vector3.UP)

	# 2. Forward white wheelhouse cabin + warm glowing wheelhouse bridge windows + orange roof lifebuoy/cap
	var cab_center: Vector2 = center_xz + fwd_u * (length_m * 0.10)
	var cab_len: float = length_m * 0.28
	var cab_w: float = half_beam * 1.38
	var cab_top: float = deck_y + 2.35
	_append_oriented_box(vertices, colors, indices, cab_center, fwd_u, right_v, deck_y, cab_top, cab_len, cab_w, COL_WHITE_WALL)
	_append_oriented_box(vertices, colors, indices, cab_center + fwd_u * 0.15, fwd_u, right_v, deck_y + 1.15, deck_y + 1.95, cab_len + 0.18, cab_w + 0.18, COL_WARM_WINDOW)
	_append_oriented_box(vertices, colors, indices, cab_center, fwd_u, right_v, cab_top, cab_top + 0.24, cab_len + 0.35, cab_w + 0.35, COL_RORBU_OCHRE)

	# 3. Mast + aft net-hauling derrick boom + masthead anchor light
	var mast_pos: Vector2 = center_xz - fwd_u * (length_m * 0.08)
	var mast_top: float = deck_y + length_m * 0.56
	_append_oriented_box(vertices, colors, indices, mast_pos, fwd_u, right_v, deck_y, mast_top, 0.32, 0.32, COL_DARK_PILING)
	_append_oriented_box(vertices, colors, indices, mast_pos, fwd_u, right_v, mast_top, mast_top + 0.5, 0.46, 0.46, COL_WARM_WINDOW)
	_append_sloped_beam(
		vertices, colors, indices,
		fwd_u, right_v,
		-length_m * 0.08, deck_y + 1.4,
		-length_m * 0.40, deck_y + length_m * 0.32,
		0.26, 0.26,
		COL_TIMBER_PIER
	)


func _append_sloped_beam(
	vertices: PackedVector3Array,
	colors: PackedColorArray,
	indices: PackedInt32Array,
	dir_u: Vector2,
	dir_v: Vector2,
	s0: float,
	y0: float,
	s1: float,
	y1: float,
	thick_y: float,
	width_v: float,
	col: Color,
	lat_offset_v: float = 0.0
) -> void:
	var hv: float = width_v * 0.5
	var lat_shift: Vector2 = dir_v * lat_offset_v
	var p0_l: Vector2 = dir_u * s0 + lat_shift - dir_v * hv
	var p0_r: Vector2 = dir_u * s0 + lat_shift + dir_v * hv
	var p1_r: Vector2 = dir_u * s1 + lat_shift + dir_v * hv
	var p1_l: Vector2 = dir_u * s1 + lat_shift - dir_v * hv

	var base: int = vertices.size()
	vertices.append(Vector3(p0_l.x, y0 - thick_y, p0_l.y))
	vertices.append(Vector3(p0_r.x, y0 - thick_y, p0_r.y))
	vertices.append(Vector3(p1_r.x, y1 - thick_y, p1_r.y))
	vertices.append(Vector3(p1_l.x, y1 - thick_y, p1_l.y))
	vertices.append(Vector3(p0_l.x, y0, p0_l.y))
	vertices.append(Vector3(p0_r.x, y0, p0_r.y))
	vertices.append(Vector3(p1_r.x, y1, p1_r.y))
	vertices.append(Vector3(p1_l.x, y1, p1_l.y))
	for i in range(8):
		colors.append(col if i >= 4 else col.darkened(0.14))

	var n_l := Vector3(-dir_v.x, 0.0, -dir_v.y)
	var n_r := Vector3(dir_v.x, 0.0, dir_v.y)
	_emit_tri(vertices, indices, base + 0, base + 4, base + 7, n_l)
	_emit_tri(vertices, indices, base + 0, base + 7, base + 3, n_l)
	_emit_tri(vertices, indices, base + 1, base + 5, base + 6, n_r)
	_emit_tri(vertices, indices, base + 1, base + 6, base + 2, n_r)
	_emit_tri(vertices, indices, base + 4, base + 5, base + 6, Vector3.UP)
	_emit_tri(vertices, indices, base + 4, base + 6, base + 7, Vector3.UP)
	_emit_tri(vertices, indices, base + 0, base + 2, base + 1, Vector3.DOWN)
	_emit_tri(vertices, indices, base + 0, base + 3, base + 2, Vector3.DOWN)


func _append_octagonal_frustum(
	vertices: PackedVector3Array,
	colors: PackedColorArray,
	indices: PackedInt32Array,
	center_xz: Vector2,
	y_bot: float,
	y_top: float,
	r_bot: float,
	r_top: float,
	col: Color
) -> void:
	var sides: int = 8
	var base: int = vertices.size()
	for i in range(sides):
		var ang: float = TAU * float(i) / float(sides)
		vertices.append(Vector3(center_xz.x + cos(ang) * r_bot, y_bot, center_xz.y + sin(ang) * r_bot))
		colors.append(col.darkened(0.08))
	for i in range(sides):
		var ang: float = TAU * float(i) / float(sides)
		vertices.append(Vector3(center_xz.x + cos(ang) * r_top, y_top, center_xz.y + sin(ang) * r_top))
		colors.append(col)

	for i in range(sides):
		var ni: int = (i + 1) % sides
		var mid_a: float = TAU * (float(i) + 0.5) / float(sides)
		var out_d := Vector3(cos(mid_a), 0.25, sin(mid_a))
		_emit_tri(vertices, indices, base + i, base + sides + i, base + sides + ni, out_d)
		_emit_tri(vertices, indices, base + i, base + sides + ni, base + ni, out_d)

	var top_center: int = vertices.size()
	vertices.append(Vector3(center_xz.x, y_top, center_xz.y))
	colors.append(col)
	for i in range(sides):
		var ni: int = (i + 1) % sides
		_emit_tri(vertices, indices, top_center, base + sides + i, base + sides + ni, Vector3.UP)


func _finalize_arrays(
	vertices: PackedVector3Array,
	colors: PackedColorArray,
	indices: PackedInt32Array,
	build_collision: bool
) -> Dictionary:
	var normals := PackedVector3Array()
	normals.resize(vertices.size())
	for i in range(vertices.size()):
		normals[i] = Vector3.ZERO

	var tri_count: int = indices.size() / 3
	for ti in range(tri_count):
		var ia: int = indices[ti * 3]
		var ib: int = indices[ti * 3 + 1]
		var ic: int = indices[ti * 3 + 2]
		var fn: Vector3 = (vertices[ic] - vertices[ia]).cross(vertices[ib] - vertices[ia])
		normals[ia] += fn
		normals[ib] += fn
		normals[ic] += fn

	for i in range(normals.size()):
		var nl: float = normals[i].length()
		normals[i] = (normals[i] / nl) if nl > 1e-6 else Vector3.UP

	var arrays := []
	arrays.resize(Mesh.ARRAY_MAX)
	arrays[Mesh.ARRAY_VERTEX] = vertices
	arrays[Mesh.ARRAY_NORMAL] = normals
	arrays[Mesh.ARRAY_COLOR] = colors
	arrays[Mesh.ARRAY_INDEX] = indices

	var out: Dictionary = {
		"arrays": arrays,
		"use_prop_shader": true,
	}
	if build_collision:
		var faces := PackedVector3Array()
		faces.resize(indices.size())
		for ii in range(indices.size()):
			faces[ii] = vertices[indices[ii]]
		out["collision_faces"] = faces
	return out


func _emit_tri(
	vertices: PackedVector3Array,
	indices: PackedInt32Array,
	ia: int,
	ib: int,
	ic: int,
	desired_outward: Vector3
) -> void:
	var godot_nrm: Vector3 = (vertices[ic] - vertices[ia]).cross(vertices[ib] - vertices[ia])
	if godot_nrm.dot(desired_outward) >= 0.0:
		indices.append(ia)
		indices.append(ib)
		indices.append(ic)
	else:
		indices.append(ia)
		indices.append(ic)
		indices.append(ib)


func _quick_hash(gx: int, gz: int, salt: int) -> float:
	var n: int = (gx * 374761393) ^ (gz * 668265263) ^ (salt * 1442695041)
	n = (n ^ (n >> 13)) * 1274126177
	n = n ^ (n >> 16)
	return float(n & 0x7FFFFF) / float(0x7FFFFF)
