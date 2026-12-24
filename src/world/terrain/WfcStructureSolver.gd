class_name WfcStructureSolver
extends RefCounted
## Pure 64-bit bitmask Wave Function Collapse (AC-3 arc-consistency + Shannon minimum-entropy) solver (Rule C).
## Thread-safe / allocation-light for concurrent execution on WorkerThreadPool background tasks.

const DIR_NORTH: int = 0 # -Z (gz - 1)
const DIR_EAST: int = 1  # +X (gx + 1)
const DIR_SOUTH: int = 2 # +Z (gz + 1)
const DIR_WEST: int = 3  # -X (gx - 1)

const OPPOSITE_DIR: Array[int] = [DIR_SOUTH, DIR_WEST, DIR_NORTH, DIR_EAST]
const STEP_DX: Array[int] = [0, 1, 0, -1]
const STEP_DZ: Array[int] = [-1, 0, 1, 0]
const MAX_SOLVE_ATTEMPTS: int = 6


class TileRule extends RefCounted:
	var id: StringName
	var weight: float = 1.0
	var sockets: Array[StringName] = [&"OPEN", &"OPEN", &"OPEN", &"OPEN"] # N, E, S, W
	var allowed_zones_mask: int = 0xFFFF


var _tiles: Array[TileRule] = []
var _id_to_index: Dictionary = {}
var _compat_masks: Array = [] # [tile_idx][dir] -> int bitmask of compatible neighbor tiles
var _socket_to_tile_masks: Array = [
	{}, {}, {}, {}
] # [dir_of_tile_face][socket_name] -> int bitmask of tiles exposing socket on that face


func clear_rules() -> void:
	_tiles.clear()
	_id_to_index.clear()
	_compat_masks.clear()
	_socket_to_tile_masks = [{}, {}, {}, {}]


func add_tile(
	id: StringName,
	weight: float,
	socket_n: StringName,
	socket_e: StringName,
	socket_s: StringName,
	socket_w: StringName,
	allowed_zones_mask: int = 0xFFFF
) -> int:
	var idx: int = _tiles.size()
	if idx >= 62:
		push_error("WfcStructureSolver supports up to 62 tile prototypes per ruleset.")
		return -1
	var rule := TileRule.new()
	rule.id = id
	rule.weight = maxf(weight, 0.001)
	rule.sockets = [socket_n, socket_e, socket_s, socket_w]
	rule.allowed_zones_mask = allowed_zones_mask
	_tiles.append(rule)
	_id_to_index[id] = idx
	return idx


func finalize_ruleset() -> void:
	var n: int = _tiles.size()
	_compat_masks.resize(n)
	_socket_to_tile_masks = [{}, {}, {}, {}]

	for i in range(n):
		var bit: int = 1 << i
		for d in range(4):
			var s_name: StringName = _tiles[i].sockets[d]
			var prev_mask: int = int(_socket_to_tile_masks[d].get(s_name, 0))
			_socket_to_tile_masks[d][s_name] = prev_mask | bit

	for i in range(n):
		var dirs_arr: Array[int] = [0, 0, 0, 0]
		for d in range(4):
			var my_sock: StringName = _tiles[i].sockets[d]
			var opp_d: int = OPPOSITE_DIR[d]
			var compatible: int = 0
			for j in range(n):
				if _tiles[j].sockets[opp_d] == my_sock:
					compatible |= (1 << j)
			dirs_arr[d] = compatible
		_compat_masks[i] = dirs_arr


func get_tile_index(id: StringName) -> int:
	return int(_id_to_index.get(id, -1))


func get_tile_id(idx: int) -> StringName:
	if idx < 0 or idx >= _tiles.size():
		return &""
	return _tiles[idx].id


func solve(
	grid_w: int,
	grid_h: int,
	cell_zones: PackedInt32Array,
	border_sockets: Array[StringName], # [N_border, E_border, S_border, W_border], &"" = unconstrained
	pinned_cells: Dictionary, # int (cell_idx) -> StringName (tile_id)
	seed_val: int
) -> Array[StringName]:
	var total_cells: int = grid_w * grid_h
	var n_tiles: int = _tiles.size()
	if total_cells <= 0 or n_tiles == 0:
		return []

	var all_mask: int = (1 << n_tiles) - 1
	var base_wave := PackedInt64Array()
	base_wave.resize(total_cells)

	# 1. Seed initial wave domains from site topological zones & exterior boundary sockets
	for gz in range(grid_h):
		for gx in range(grid_w):
			var c_idx: int = gz * grid_w + gx
			var zone_bit: int = cell_zones[c_idx] if c_idx < cell_zones.size() else 1
			var domain: int = 0
			for t_i in range(n_tiles):
				if (_tiles[t_i].allowed_zones_mask & zone_bit) != 0:
					domain |= (1 << t_i)
			if domain == 0:
				domain = all_mask

			if gz == 0 and border_sockets.size() > DIR_NORTH and border_sockets[DIR_NORTH] != &"":
				domain &= int(_socket_to_tile_masks[DIR_NORTH].get(border_sockets[DIR_NORTH], all_mask))
			if gx == grid_w - 1 and border_sockets.size() > DIR_EAST and border_sockets[DIR_EAST] != &"":
				domain &= int(_socket_to_tile_masks[DIR_EAST].get(border_sockets[DIR_EAST], all_mask))
			if gz == grid_h - 1 and border_sockets.size() > DIR_SOUTH and border_sockets[DIR_SOUTH] != &"":
				domain &= int(_socket_to_tile_masks[DIR_SOUTH].get(border_sockets[DIR_SOUTH], all_mask))
			if gx == 0 and border_sockets.size() > DIR_WEST and border_sockets[DIR_WEST] != &"":
				domain &= int(_socket_to_tile_masks[DIR_WEST].get(border_sockets[DIR_WEST], all_mask))

			if pinned_cells.has(c_idx):
				var pin_idx: int = get_tile_index(pinned_cells[c_idx])
				if pin_idx >= 0:
					domain = (1 << pin_idx)

			base_wave[c_idx] = domain if domain != 0 else all_mask

	# 2. Run AC-3 + minimum Shannon entropy collapse with fast deterministic retry on rare contradiction
	for attempt in range(MAX_SOLVE_ATTEMPTS):
		var rng := RandomNumberGenerator.new()
		rng.seed = int(seed_val + attempt * 7919)

		var wave := base_wave.duplicate()
		var init_queue: Array[int] = []
		for c_i in range(total_cells):
			init_queue.append(c_i)

		if not _propagate_ac3(wave, grid_w, grid_h, n_tiles, init_queue):
			continue

		var contradiction: bool = false
		while true:
			var next_cell: int = _pick_min_entropy_cell(wave, n_tiles, rng)
			if next_cell == -2:
				contradiction = true
				break
			if next_cell == -1:
				# All cells collapsed cleanly to singletons!
				var solved: Array[StringName] = []
				solved.resize(total_cells)
				for c_i in range(total_cells):
					solved[c_i] = _tiles[_first_bit_index(wave[c_i], n_tiles)].id
				return solved

			var chosen_tile: int = _collapse_weighted(wave[next_cell], n_tiles, rng)
			wave[next_cell] = (1 << chosen_tile)
			if not _propagate_ac3(wave, grid_w, grid_h, n_tiles, [next_cell]):
				contradiction = true
				break

		if not contradiction:
			break

	# Fallback: independent zone-valid weighted pick if heavily over-constrained
	var fallback_rng := RandomNumberGenerator.new()
	fallback_rng.seed = seed_val
	var fallback_out: Array[StringName] = []
	fallback_out.resize(total_cells)
	for c_i in range(total_cells):
		var chosen: int = _collapse_weighted(base_wave[c_i], n_tiles, fallback_rng)
		fallback_out[c_i] = _tiles[chosen].id
	return fallback_out


func _propagate_ac3(
	wave: PackedInt64Array,
	grid_w: int,
	grid_h: int,
	n_tiles: int,
	queue: Array[int]
) -> bool:
	var head: int = 0
	while head < queue.size():
		var u_idx: int = queue[head]
		head += 1
		var u_mask: int = wave[u_idx]
		if u_mask == 0:
			return false

		var ux: int = u_idx % grid_w
		var uz: int = u_idx / grid_w

		for d in range(4):
			var vx: int = ux + STEP_DX[d]
			var vz: int = uz + STEP_DZ[d]
			if vx < 0 or vx >= grid_w or vz < 0 or vz >= grid_h:
				continue

			var allowed_neighbor: int = 0
			for t_i in range(n_tiles):
				if (u_mask & (1 << t_i)) != 0:
					allowed_neighbor |= int(_compat_masks[t_i][d])

			var v_idx: int = vz * grid_w + vx
			var old_v: int = wave[v_idx]
			var new_v: int = old_v & allowed_neighbor
			if new_v == 0:
				return false
			if new_v != old_v:
				wave[v_idx] = new_v
				queue.append(v_idx)

	return true


func _pick_min_entropy_cell(wave: PackedInt64Array, n_tiles: int, rng: RandomNumberGenerator) -> int:
	var best_cell: int = -1
	var best_entropy: float = 1.0e9

	for c_i in range(wave.size()):
		var mask: int = wave[c_i]
		if mask == 0:
			return -2
		# Fast power-of-two check: (mask & (mask - 1)) == 0 means already collapsed to 1 tile
		if (mask & (mask - 1)) == 0:
			continue

		var sum_w: float = 0.0
		var sum_w_log_w: float = 0.0
		for t_i in range(n_tiles):
			if (mask & (1 << t_i)) != 0:
				var w: float = _tiles[t_i].weight
				sum_w += w
				sum_w_log_w += w * log(w)

		var entropy: float = log(maxf(sum_w, 0.0001)) - (sum_w_log_w / maxf(sum_w, 0.0001))
		entropy += rng.randf_range(0.0, 0.002)
		if entropy < best_entropy:
			best_entropy = entropy
			best_cell = c_i

	return best_cell


func _collapse_weighted(mask: int, n_tiles: int, rng: RandomNumberGenerator) -> int:
	var total_w: float = 0.0
	var last_valid: int = 0
	for t_i in range(n_tiles):
		if (mask & (1 << t_i)) != 0:
			total_w += _tiles[t_i].weight
			last_valid = t_i

	var pick: float = rng.randf() * total_w
	var accum: float = 0.0
	for t_i in range(n_tiles):
		if (mask & (1 << t_i)) != 0:
			accum += _tiles[t_i].weight
			if pick <= accum:
				return t_i
	return last_valid


func _first_bit_index(mask: int, n_tiles: int) -> int:
	for t_i in range(n_tiles):
		if (mask & (1 << t_i)) != 0:
			return t_i
	return 0
