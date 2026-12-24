class_name HeadlessTestRunner
extends Node
## Headless test harness for running unit & contract test scripts in Godot with full project & Autoload context.

static var current_runner: HeadlessTestRunner


func _ready() -> void:
	current_runner = self
	var args := OS.get_cmdline_user_args()
	if args.is_empty():
		push_error("HeadlessTestRunner: No test script specified in user arguments.")
		get_tree().quit(1)
		return

	var script_path := args[0]
	var test_script: GDScript = load(script_path) as GDScript
	if test_script == null:
		push_error("HeadlessTestRunner: Failed to load test script: %s" % script_path)
		get_tree().quit(1)
		return

	var test_instance: Object = test_script.new()
	var exit_code: int = 0

	if test_instance.has_method("run"):
		exit_code = int(test_instance.call("run"))
	elif test_instance.has_method("run_test"):
		exit_code = int(test_instance.call("run_test"))
	elif test_instance.has_method("is_passed"):
		exit_code = 0 if bool(test_instance.call("is_passed")) else 1

	if test_instance is Node:
		test_instance.free()

	get_tree().quit(exit_code)
