extends SceneTree

# Run from this directory:
#   godot --headless --script export_all.gd
# Outputs:
#   build/gosprite.gzmodule
#   build/gozen_audio.gzmodule
#   build/gozen_dev.gzmodule
#   build/gozen_key.gzmodule


# Constants

const MODULES : Array[Dictionary] = [
	{ "dir": "GoSprite", "folder": "gosprite", "out": "gosprite.gzmodule" },
	{ "dir": "GozenAudio", "folder": "gozen_audio", "out": "gozen_audio.gzmodule" },
	{ "dir": "GozenDev", "folder": "gozen_dev", "out": "gozen_dev.gzmodule" },
	{ "dir": "GozenKey", "folder": "gozen_key", "out": "gozen_key.gzmodule" },
]


# Godot functions

func _init() -> void:
	var root_dir : String = get_script().resource_path.get_base_dir()
	if root_dir.begins_with("res://"):
		root_dir = ProjectSettings.globalize_path(root_dir)

	var build_dir : String = root_dir.path_join("build")
	DirAccess.make_dir_recursive_absolute(build_dir)

	var ok_count : int = 0
	for mod : Dictionary in MODULES:
		var src_dir : String = root_dir.path_join(str(mod["dir"])).path_join("module")
		var out_path : String = build_dir.path_join(str(mod["out"]))
		if _pack_module(src_dir, str(mod["folder"]), out_path):
			ok_count += 1

	quit(0 if ok_count == MODULES.size() else 1)


# Internal functions

func _pack_module(src_dir : String, folder : String, out_path : String) -> bool:
	if !DirAccess.dir_exists_absolute(src_dir):
		printerr("Missing module directory: " + src_dir)
		return false

	var packer := PCKPacker.new()
	var err : Error = packer.pck_start(out_path)
	if err != OK:
		printerr("Failed to start PCK (%s): %s" % [out_path, error_string(err)])
		return false

	var count : int = _pack_dir(packer, src_dir, "res://modules/" + folder)
	err = packer.flush()
	if err != OK:
		printerr("Failed to flush PCK (%s): %s" % [out_path, error_string(err)])
		return false

	print("Packed %2d files -> %s" % [count, out_path])
	return true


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
				if packer.add_file(full_virt, full_fs) == OK:
					count += 1
		entry = dir.get_next()
	dir.list_dir_end()
	return count
