extends SceneTree

# Run from this directory:
#   godot --headless --script export_module.gd
# Outputs: gozen_dev.gzmodule

const MODULE_FOLDER : String = "gozen_dev"
const OUTPUT_FILE : String = "gozen_dev.gzmodule"


func _init() -> void:
	var root_dir : String = OS.get_executable_path()
	var script_dir : String = get_script().resource_path.get_base_dir()
	if script_dir.begins_with("res://"):
		script_dir = ProjectSettings.globalize_path(script_dir)
	var src_dir : String = script_dir.path_join("module")
	var out_path : String = script_dir.path_join(OUTPUT_FILE)

	if !DirAccess.dir_exists_absolute(src_dir):
		printerr("Missing module/ directory at: " + src_dir)
		quit(1)
		return

	var packer := PCKPacker.new()
	var err : Error = packer.pck_start(out_path)
	if err != OK:
		printerr("Failed to start PCK: " + error_string(err))
		quit(1)
		return

	var count : int = _pack_dir(packer, src_dir, "res://modules/" + MODULE_FOLDER)
	err = packer.flush()
	if err != OK:
		printerr("Failed to flush PCK: " + error_string(err))
		quit(1)
		return

	print("Packed %d files -> %s" % [count, out_path])
	quit(0)


func _pack_dir(packer : PCKPacker, fs_dir : String, virtual_dir : String) -> int:
	var count : int = 0
	var dir : DirAccess = DirAccess.open(fs_dir)
	if dir == null:
		return 0

	dir.list_dir_begin()
	var entry : String = dir.get_next()
	while !entry.is_empty():
		if !entry.begins_with("."):
			var full_fs : String = fs_dir.path_join(entry)
			var full_virt : String = virtual_dir.path_join(entry)
			if dir.current_is_dir():
				count += _pack_dir(packer, full_fs, full_virt)
			else:
				var err : Error = packer.add_file(full_virt, full_fs)
				if err != OK:
					printerr("Failed to add %s: %s" % [full_fs, error_string(err)])
				else:
					count += 1
		entry = dir.get_next()
	dir.list_dir_end()
	return count
