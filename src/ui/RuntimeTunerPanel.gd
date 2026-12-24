class_name RuntimeTunerPanel
extends PanelContainer
## Live runtime parameter tuner introspecting generic Resource presets via interface contracts (` / ~ to toggle).
## Complies with Rule A: never references vehicle-specific parameter classes.

const PRESET_DIR: String = "user://presets"
const DEFAULT_PRESET_FILENAME: String = "custom_wing.tres"
const DEFAULT_PRESET_PATH: String = "user://presets/custom_wing.tres"

var _aircraft_params: Resource
var _assist_params: Resource
var _input_profile: Resource
var _terrain_params: Resource
var _on_terrain_mutated: Callable
var _flight_model: IFlightModel
var _assist_controller: IAssistController
var _input_router: InputCommandRouter
var _fpv_camera: Camera3D
var _default_cam_fov: float = 96.0
var _default_cam_tilt_deg: float = -2.0

var _aircraft_defaults: Dictionary = {}
var _assist_defaults: Dictionary = {}
var _input_defaults: Dictionary = {}
var _terrain_defaults: Dictionary = {}

var _root_vbox: VBoxContainer
var _controls_vbox: VBoxContainer
var _preset_name_edit: LineEdit
var _status_label: Label
var _interactive_control_count: int = 0


func _ready() -> void:
	visible = false
	set_anchors_preset(Control.PRESET_RIGHT_WIDE)
	offset_left = -520.0
	offset_top = 20.0
	offset_right = -20.0
	offset_bottom = -20.0
	custom_minimum_size = Vector2(500.0, 420.0)

	var style := StyleBoxFlat.new()
	style.bg_color = Color(0.06, 0.08, 0.11, 0.88)
	style.border_color = Color(0.24, 0.72, 0.92, 0.75)
	style.set_border_width_all(1)
	style.set_corner_radius_all(6)
	style.set_content_margin_all(12)
	add_theme_stylebox_override("panel", style)

	_root_vbox = VBoxContainer.new()
	_root_vbox.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_root_vbox.size_flags_vertical = Control.SIZE_EXPAND_FILL
	_root_vbox.add_theme_constant_override("separation", 8)
	add_child(_root_vbox)

	var title := Label.new()
	title.text = "RUNTIME PARAMETER TUNER (` to toggle)"
	title.add_theme_color_override("font_color", Color(0.55, 0.90, 1.0))
	_root_vbox.add_child(title)

	# Preset Save / Load / Reset bar
	var preset_row := HBoxContainer.new()
	preset_row.add_theme_constant_override("separation", 6)
	_root_vbox.add_child(preset_row)

	_preset_name_edit = LineEdit.new()
	_preset_name_edit.text = DEFAULT_PRESET_FILENAME
	_preset_name_edit.placeholder_text = "preset_name.tres"
	_preset_name_edit.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	preset_row.add_child(_preset_name_edit)

	var save_btn := Button.new()
	save_btn.text = "Save .tres"
	save_btn.pressed.connect(func() -> void:
		save_aircraft_preset(_resolve_preset_path())
	)
	preset_row.add_child(save_btn)

	var load_btn := Button.new()
	load_btn.text = "Load .tres"
	load_btn.pressed.connect(func() -> void:
		load_aircraft_preset(_resolve_preset_path())
	)
	preset_row.add_child(load_btn)

	var reset_btn := Button.new()
	reset_btn.text = "Reset"
	reset_btn.pressed.connect(reset_to_defaults)
	preset_row.add_child(reset_btn)

	_status_label = Label.new()
	_status_label.text = ""
	_status_label.add_theme_color_override("font_color", Color(0.65, 0.95, 0.72))
	_root_vbox.add_child(_status_label)

	var scroll := ScrollContainer.new()
	scroll.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	scroll.size_flags_vertical = Control.SIZE_EXPAND_FILL
	scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	_root_vbox.add_child(scroll)

	_controls_vbox = VBoxContainer.new()
	_controls_vbox.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_controls_vbox.add_theme_constant_override("separation", 4)
	scroll.add_child(_controls_vbox)

	if _aircraft_params != null or _assist_params != null or _input_profile != null or _terrain_params != null:
		_rebuild_controls()


func bind_params(
	aircraft_params: Resource,
	assist_params: Resource = null,
	flight_model: IFlightModel = null,
	assist_controller: IAssistController = null,
	input_router: InputCommandRouter = null,
	input_profile: Resource = null,
	camera: Camera3D = null,
	terrain_params: Resource = null,
	on_terrain_mutated: Callable = Callable()
) -> void:
	_aircraft_params = aircraft_params
	_assist_params = assist_params
	_flight_model = flight_model
	_assist_controller = assist_controller
	_input_router = input_router
	_terrain_params = terrain_params
	_on_terrain_mutated = on_terrain_mutated
	if camera != null:
		_fpv_camera = camera
		_default_cam_fov = _fpv_camera.fov
		_default_cam_tilt_deg = _fpv_camera.rotation_degrees.x
	if input_profile != null:
		_input_profile = input_profile
	elif _input_router != null:
		_input_profile = _input_router.get_active_profile()

	_aircraft_defaults = _snapshot_resource(_aircraft_params)
	_assist_defaults = _snapshot_resource(_assist_params)
	_input_defaults = _snapshot_resource(_input_profile)
	_terrain_defaults = _snapshot_resource(_terrain_params)

	_rebuild_controls()


func get_control_count() -> int:
	return _interactive_control_count


func save_aircraft_preset(path: String = DEFAULT_PRESET_PATH) -> Error:
	if _aircraft_params == null:
		_set_status("No aircraft preset bound.", true)
		return ERR_INVALID_DATA

	var base_dir: String = path.get_base_dir()
	if not base_dir.is_empty():
		var abs_dir: String = ProjectSettings.globalize_path(base_dir)
		var dir_err: Error = DirAccess.make_dir_recursive_absolute(abs_dir)
		if dir_err != OK and dir_err != ERR_ALREADY_EXISTS:
			_set_status("Failed to create preset dir (%d)." % dir_err, true)
			return dir_err

	var save_err: Error = ResourceSaver.save(_aircraft_params, path)
	if save_err == OK:
		_set_status("Saved preset: %s" % path, false)
	else:
		_set_status("Save failed (%d): %s" % [save_err, path], true)
	return save_err


func load_aircraft_preset(path: String = DEFAULT_PRESET_PATH) -> Resource:
	if not ResourceLoader.exists(path):
		_set_status("Preset not found: %s" % path, true)
		return null

	var loaded: Resource = ResourceLoader.load(path, "", ResourceLoader.CACHE_MODE_REPLACE)
	if loaded == null:
		_set_status("Failed to load preset: %s" % path, true)
		return null

	_aircraft_params = loaded
	if _flight_model != null:
		_flight_model.apply_params(_aircraft_params)
	_rebuild_controls()
	_set_status("Loaded preset: %s" % path, false)
	return loaded


func reset_to_defaults() -> void:
	if _aircraft_params != null and not _aircraft_defaults.is_empty():
		_restore_resource(_aircraft_params, _aircraft_defaults)
		if _flight_model != null:
			_flight_model.apply_params(_aircraft_params)

	if _assist_params != null and not _assist_defaults.is_empty():
		_restore_resource(_assist_params, _assist_defaults)
		if _assist_controller != null:
			_assist_controller.apply_params(_assist_params)

	if _input_profile != null and not _input_defaults.is_empty():
		_restore_resource(_input_profile, _input_defaults)

	if _terrain_params != null and not _terrain_defaults.is_empty():
		_restore_resource(_terrain_params, _terrain_defaults)
		if _on_terrain_mutated.is_valid():
			_on_terrain_mutated.call()

	if _fpv_camera != null:
		_fpv_camera.fov = _default_cam_fov
		_fpv_camera.rotation_degrees.x = _default_cam_tilt_deg

	_rebuild_controls()
	_set_status("Reset parameters to bound defaults.", false)


func _process(_delta: float) -> void:
	if Input.is_action_just_pressed("toggle_tuner"):
		visible = not visible


func _resolve_preset_path() -> String:
	var filename: String = DEFAULT_PRESET_FILENAME
	if _preset_name_edit != null and not _preset_name_edit.text.strip_edges().is_empty():
		filename = _preset_name_edit.text.strip_edges()
	if not filename.ends_with(".tres"):
		filename += ".tres"
	if filename.begins_with("user://") or filename.begins_with("res://"):
		return filename
	return "%s/%s" % [PRESET_DIR, filename]


func _set_status(msg: String, is_error: bool) -> void:
	if _status_label == null:
		return
	_status_label.text = msg
	_status_label.add_theme_color_override(
		"font_color",
		Color(1.0, 0.45, 0.38) if is_error else Color(0.65, 0.95, 0.72)
	)


func _rebuild_controls() -> void:
	if _controls_vbox == null:
		return

	for child in _controls_vbox.get_children():
		_controls_vbox.remove_child(child)
		child.queue_free()

	_interactive_control_count = 0

	if _fpv_camera != null:
		var cam_header := Label.new()
		cam_header.text = "── CAMERA FRAMING ──"
		cam_header.add_theme_color_override("font_color", Color(0.45, 0.85, 1.0))
		_controls_vbox.add_child(cam_header)
		_add_slider("Camera Fov (deg)", _fpv_camera.fov, 70.0, 125.0, 1.0, false, func(v: float) -> void:
			if _fpv_camera != null:
				_fpv_camera.fov = v
		)
		_add_slider("Camera Tilt (deg)", _fpv_camera.rotation_degrees.x, -20.0, 25.0, 0.5, false, func(v: float) -> void:
			if _fpv_camera != null:
				_fpv_camera.rotation_degrees.x = v
		)

	if _aircraft_params != null:
		_build_resource_section("AIRCRAFT PARAMETERS", _aircraft_params, func() -> void:
			if _flight_model != null:
				_flight_model.apply_params(_aircraft_params)
		)

	if _input_profile != null:
		_build_resource_section("INPUT PROFILE", _input_profile, func() -> void:
			pass
		)

	if _assist_params != null:
		_build_resource_section("FLIGHT ASSIST", _assist_params, func() -> void:
			if _assist_controller != null:
				_assist_controller.apply_params(_assist_params)
		)

	if _terrain_params != null:
		_build_resource_section("WORLD & TOPOGRAPHY", _terrain_params, func() -> void:
			if _on_terrain_mutated.is_valid():
				_on_terrain_mutated.call()
		)


func _build_resource_section(section_title: String, res: Resource, on_mutated: Callable) -> void:
	var header := Label.new()
	header.text = "── %s ──" % section_title
	header.add_theme_color_override("font_color", Color(0.45, 0.85, 1.0))
	_controls_vbox.add_child(header)

	for prop in res.get_property_list():
		var usage: int = int(prop.get("usage", 0))
		var prop_name: String = str(prop.get("name", ""))

		if (usage & PROPERTY_USAGE_GROUP) != 0:
			if not prop_name.is_empty():
				var group_lbl := Label.new()
				group_lbl.text = prop_name
				group_lbl.add_theme_color_override("font_color", Color(0.78, 0.86, 0.94))
				_controls_vbox.add_child(group_lbl)
			continue

		if (usage & PROPERTY_USAGE_EDITOR) == 0 or (usage & PROPERTY_USAGE_SCRIPT_VARIABLE) == 0:
			continue

		var prop_type: int = int(prop.get("type", TYPE_NIL))
		var hint: int = int(prop.get("hint", PROPERTY_HINT_NONE))
		var hint_str: String = str(prop.get("hint_string", ""))
		var label_text: String = prop_name.capitalize()

		if prop_type == TYPE_FLOAT or prop_type == TYPE_INT:
			# Skip enum properties (e.g., JoyAxis enum fields) from numeric sliders
			if hint == PROPERTY_HINT_ENUM:
				continue
			var current_val: float = float(res.get(prop_name))
			var bounds: Vector3 = _parse_range_hint(hint, hint_str, current_val, prop_type == TYPE_INT)
			var is_int: bool = prop_type == TYPE_INT
			_add_slider(label_text, current_val, bounds.x, bounds.y, bounds.z, is_int, func(v: float) -> void:
				res.set(prop_name, int(roundf(v)) if is_int else v)
				on_mutated.call()
			)
		elif prop_type == TYPE_BOOL:
			var current_bool: bool = bool(res.get(prop_name))
			_add_checkbox(label_text, current_bool, func(checked: bool) -> void:
				res.set(prop_name, checked)
				on_mutated.call()
			)


func _parse_range_hint(hint: int, hint_str: String, current_val: float, is_int: bool) -> Vector3:
	if hint == PROPERTY_HINT_RANGE and not hint_str.is_empty():
		var parts: PackedStringArray = hint_str.split(",")
		if parts.size() >= 2:
			var min_v: float = float(parts[0])
			var max_v: float = float(parts[1])
			var step_v: float = 1.0 if is_int else maxf((max_v - min_v) * 0.01, 0.001)
			if parts.size() >= 3 and parts[2].is_valid_float():
				step_v = float(parts[2])
			return Vector3(min_v, max_v, step_v)

	# Fallback range when a Resource property omits @export_range
	if is_int:
		var max_i: float = maxf(absf(current_val) * 2.0, 10.0)
		return Vector3(0.0, max_i, 1.0)
	var span: float = maxf(absf(current_val) * 2.0, 1.0)
	var min_fallback: float = 0.0 if current_val >= 0.0 else -span
	var max_fallback: float = maxf(span, current_val + 1.0)
	var step_fallback: float = maxf((max_fallback - min_fallback) * 0.01, 0.01)
	return Vector3(min_fallback, max_fallback, step_fallback)


func _add_slider(
	label_text: String,
	initial: float,
	min_v: float,
	max_v: float,
	step_v: float,
	is_int: bool,
	on_change: Callable
) -> void:
	var row := HBoxContainer.new()
	row.size_flags_horizontal = Control.SIZE_EXPAND_FILL

	var lbl := Label.new()
	lbl.custom_minimum_size = Vector2(235.0, 0.0)
	lbl.text = "%s: %d" % [label_text, int(roundf(initial))] if is_int else "%s: %.3f" % [label_text, initial]

	var slider := HSlider.new()
	slider.min_value = min_v
	slider.max_value = max_v
	slider.step = step_v
	slider.value = clampf(initial, min_v, max_v)
	slider.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	slider.custom_minimum_size = Vector2(180.0, 22.0)
	slider.value_changed.connect(func(val: float) -> void:
		lbl.text = "%s: %d" % [label_text, int(roundf(val))] if is_int else "%s: %.3f" % [label_text, val]
		on_change.call(val)
	)

	row.add_child(lbl)
	row.add_child(slider)
	_controls_vbox.add_child(row)
	_interactive_control_count += 1


func _add_checkbox(label_text: String, initial: bool, on_toggle: Callable) -> void:
	var cb := CheckBox.new()
	cb.text = label_text
	cb.button_pressed = initial
	cb.toggled.connect(func(pressed: bool) -> void:
		on_toggle.call(pressed)
	)
	_controls_vbox.add_child(cb)
	_interactive_control_count += 1


func _snapshot_resource(res: Resource) -> Dictionary:
	var snap: Dictionary = {}
	if res == null:
		return snap
	for prop in res.get_property_list():
		var usage: int = int(prop.get("usage", 0))
		if (usage & PROPERTY_USAGE_EDITOR) == 0 or (usage & PROPERTY_USAGE_SCRIPT_VARIABLE) == 0:
			continue
		var prop_type: int = int(prop.get("type", TYPE_NIL))
		if prop_type == TYPE_FLOAT or prop_type == TYPE_INT or prop_type == TYPE_BOOL:
			var prop_name: String = str(prop.get("name", ""))
			snap[prop_name] = res.get(prop_name)
	return snap


func _restore_resource(res: Resource, snap: Dictionary) -> void:
	for prop_name in snap.keys():
		res.set(prop_name, snap[prop_name])
