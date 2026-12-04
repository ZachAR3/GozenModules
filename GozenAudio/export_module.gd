extends SceneTree


# Run with: godot --headless --script export_module.gd
# Packs module/ into gozen_audio.gzmodule with res://modules/gozen_audio/ virtual paths.

const MODULE_FOLDER : String = "gozen_audio"


func _init() -> void:
	var root_dir : String = (get_script() as Resource).resource_path.get_base_dir()
	var source_dir : String = root_dir.path_join("module")
	var output_path : String = root_dir.path_join(MODULE_FOLDER + ".gzmodule")

	var packer := PCKPacker.new()
	if packer.pck_start(output_path) != OK:
		printerr("GoZenAudio: Failed to start PCK at ", output_path)
		quit(1)
		return

	var count : int = _pack_dir(packer, source_dir, "res://modules/" + MODULE_FOLDER)
	if packer.flush(true) != OK:
		printerr("GoZenAudio: Failed to flush PCK")
		quit(1)
		return

	print("GoZenAudio: Packed %d files into '%s'" % [count, output_path])
	quit(0)


func _pack_dir(packer : PCKPacker, disk_dir : String, virtual_dir : String) -> int:
	var dir : DirAccess = DirAccess.open(disk_dir)
	if dir == null:
		return 0

	var packed : int = 0
	dir.list_dir_begin()
	var entry : String = dir.get_next()
	while entry != "":
		if !entry.begins_with("."):
			var disk_path : String = disk_dir.path_join(entry)
			var virtual_path : String = virtual_dir.path_join(entry)
			if dir.current_is_dir():
				packed += _pack_dir(packer, disk_path, virtual_path)
			elif packer.add_file(virtual_path, disk_path) == OK:
				packed += 1
		entry = dir.get_next()
	dir.list_dir_end()
	return packed
