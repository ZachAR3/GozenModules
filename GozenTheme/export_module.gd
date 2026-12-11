extends SceneTree

# Run with: godot --headless --script export_module.gd

const MODULE_FOLDER : String = "gozen_theme"


func _init() -> void:
	var root : String = (get_script() as Resource).resource_path.get_base_dir()
	if root.begins_with("res://"):
		root = ProjectSettings.globalize_path(root)
	var src : String = root.path_join("module")
	if !DirAccess.dir_exists_absolute(src):
		printerr("Missing module/ directory: " + src)
		quit(1)
		return
	var out : String = root.path_join(MODULE_FOLDER + ".gzmodule")
	var packer := PCKPacker.new()
	if packer.pck_start(out) != OK:
		printerr("Failed to start PCK: " + out)
		quit(1)
		return
	var count : int = _pack_dir(packer, src, "res://modules/" + MODULE_FOLDER)
	if packer.flush() != OK:
		printerr("Failed to flush PCK: " + out)
		quit(1)
		return
	print("Packed %d files -> %s" % [count, out])
	quit(0)


func _pack_dir(packer : PCKPacker, fs_dir : String, virt_dir : String) -> int:
	var count : int = 0
	for d : String in DirAccess.get_directories_at(fs_dir):
		if !d.begins_with("."):
			count += _pack_dir(packer, fs_dir.path_join(d), virt_dir.path_join(d))
	for f : String in DirAccess.get_files_at(fs_dir):
		if !f.begins_with(".") && packer.add_file(virt_dir.path_join(f), fs_dir.path_join(f)) == OK:
			count += 1
	return count
