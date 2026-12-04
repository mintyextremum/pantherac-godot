@tool
extends EditorPlugin
## Enabling the plugin registers the "PantherAC" autoload; disabling it
## removes the autoload again.

const AUTOLOAD := "PantherAC"


func _enable_plugin() -> void:
	var dir: String = (get_script() as Script).resource_path.get_base_dir()
	add_autoload_singleton(AUTOLOAD, dir.path_join("panther_ac.gd"))


func _disable_plugin() -> void:
	remove_autoload_singleton(AUTOLOAD)
