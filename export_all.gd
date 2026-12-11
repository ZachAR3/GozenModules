extends SceneTree

# Run from this directory:
#   godot --headless --script export_all.gd
# Outputs build/*.gzmodule for every module.

const MODULES : Array[Array] = [
	["GoSprite", "gosprite"],
	["GozenAudio", "gozen_audio"],
	["GozenDev", "gozen_dev"],
	["GozenKey", "gozen_key"],
	["GozenTheme", "gozen_theme"],
]


func _init() -> void:
	var root_dir : String = (get_script() as Resource).resource_path.get_base_dir()
	if root_dir.begins_with("res://"):
		root_dir = ProjectSettings.globalize_path(root_dir)
	var build_dir : String = root_dir.path_join("build")
	DirAccess.make_dir_recursive_absolute(build_dir)

	var ok : int = 0
	for mod : Array in MODULES:
		var src : String = root_dir.path_join(str(mod[0])).path_join("module")
		var out : String = build_dir.path_join(str(mod[1]) + ".gzmodule")
		if _pack_module(src, str(mod[1]), out):
			ok += 1
	quit(0 if ok == MODULES.size() else 1)


func _pack_module(src_dir : String, folder : String, out_path : String) -> bool:
	if !DirAccess.dir_exists_absolute(src_dir):
		printerr("Missing module directory: " + src_dir)
		return false
	var packer := PCKPacker.new()
	if packer.pck_start(out_path) != OK:
		printerr("Failed to start PCK: " + out_path)
		return false
	var count : int = _pack_dir(packer, src_dir, "res://modules/" + folder)
	if packer.flush() != OK:
		printerr("Failed to flush PCK: " + out_path)
		return false
	print("Packed %2d files -> %s" % [count, out_path])
	return true


func _pack_dir(packer : PCKPacker, fs_dir : String, virt_dir : String) -> int:
	var count : int = 0
	for d : String in DirAccess.get_directories_at(fs_dir):
		if !d.begins_with("."):
			count += _pack_dir(packer, fs_dir.path_join(d), virt_dir.path_join(d))
	for f : String in DirAccess.get_files_at(fs_dir):
		if !f.begins_with(".") && packer.add_file(virt_dir.path_join(f), fs_dir.path_join(f)) == OK:
			count += 1
	return count
