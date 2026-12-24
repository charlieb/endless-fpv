class_name MainMenu
extends Control
## Main menu: Play, Settings, Exit.

const SIM_SCENE_PATH: String = "res://src/app/SimMain.tscn"
const SETTINGS_SCENE_PATH: String = "res://src/ui/SettingsMenu.tscn"

const COLOR_TITLE := Color(0.55, 0.90, 1.0)
const COLOR_SUBTITLE := Color(0.70, 0.85, 0.95, 0.7)


func _ready() -> void:
	_build_ui()


func _build_ui() -> void:
	set_anchors_preset(Control.PRESET_FULL_RECT)

	var bg := ColorRect.new()
	bg.color = Color(0.05, 0.07, 0.10, 1.0)
	bg.set_anchors_preset(Control.PRESET_FULL_RECT)
	add_child(bg)

	var center := CenterContainer.new()
	center.set_anchors_preset(Control.PRESET_FULL_RECT)
	add_child(center)

	var vbox := VBoxContainer.new()
	vbox.add_theme_constant_override("separation", 14)
	center.add_child(vbox)

	var title := Label.new()
	title.text = "GODOT FPV FIXED-WING"
	title.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	title.add_theme_font_size_override("font_size", 46)
	title.add_theme_color_override("font_color", COLOR_TITLE)
	vbox.add_child(title)

	var subtitle := Label.new()
	subtitle.text = "Flight Simulator"
	subtitle.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	subtitle.add_theme_font_size_override("font_size", 20)
	subtitle.add_theme_color_override("font_color", COLOR_SUBTITLE)
	vbox.add_child(subtitle)

	var gap := Control.new()
	gap.custom_minimum_size = Vector2(0.0, 22.0)
	vbox.add_child(gap)

	vbox.add_child(_make_button("Play", _on_play_pressed))
	vbox.add_child(_make_button("Settings", _on_settings_pressed))
	vbox.add_child(_make_button("Exit", _on_exit_pressed))


func _make_button(text: String, on_pressed: Callable) -> Button:
	var btn := Button.new()
	btn.text = text
	btn.custom_minimum_size = Vector2(340.0, 54.0)
	btn.add_theme_font_size_override("font_size", 22)
	btn.pressed.connect(on_pressed)
	return btn


func _on_play_pressed() -> void:
	get_tree().change_scene_to_file(SIM_SCENE_PATH)


func _on_settings_pressed() -> void:
	get_tree().change_scene_to_file(SETTINGS_SCENE_PATH)


func _on_exit_pressed() -> void:
	get_tree().quit()
