extends PanelContainer


const AsepriteRuntime = preload("res://modules/gosprite/Scripts/AsepriteRuntime.gd")

var _selected_file_id : int = -1

@onready var _file_selector : OptionButton = %FileSelector
@onready var _properties : Control = %PropertiesWidget


func _init() -> void:
	AsepriteRuntime.ensure_initialized()


func _ready() -> void:
	%ImportButton.pressed.connect(func() -> void:
		if AsepriteRuntime.instance != null: AsepriteRuntime.instance.open_import_dialog())
	_file_selector.item_selected.connect(func(idx : int) -> void:
		var meta : Variant = _file_selector.get_item_metadata(idx)
		if meta != null: _select_file(int(meta)))
	_connect_runtime.call_deferred()


func _connect_runtime() -> void:
	if AsepriteRuntime.instance == null: return
	AsepriteRuntime.instance.file_selected.connect(func(fid : int) -> void:
		_selected_file_id = fid
		_refresh_list())
	AsepriteRuntime.instance.files_changed.connect(_refresh_list)
	_refresh_list()


func _select_file(fid : int) -> void:
	_selected_file_id = fid
	_properties.call("load_file", fid)


func _refresh_list() -> void:
	if AsepriteRuntime.instance == null: return
	var files : Array[FileData] = AsepriteRuntime.instance.get_aseprite_files()
	_file_selector.clear()
	if files.is_empty():
		_file_selector.add_item("No Aseprite files in project", -1)
		_file_selector.disabled = true
		_selected_file_id = -1
		_properties.call("clear_file")
		return
	_file_selector.disabled = false
	var pick : int = 0
	for i : int in files.size():
		_file_selector.add_item(files[i].nickname, i)
		_file_selector.set_item_metadata(i, files[i].id)
		if files[i].id == _selected_file_id: pick = i
	_file_selector.select(pick)
	_select_file(int(_file_selector.get_item_metadata(pick)))
