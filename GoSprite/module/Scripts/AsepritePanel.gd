extends PanelContainer


const AsepriteRuntime = preload("res://modules/gosprite/Scripts/AsepriteRuntime.gd")


# Internal variables

var _selected_file_id : int = -1

@onready var _import_button : Button = %ImportButton
@onready var _file_selector : OptionButton = %FileSelector
@onready var _properties : Control = %PropertiesWidget


# Godot functions

func _init() -> void:
	# Start runtime hooks on GoZen startup even before this panel is docked
	AsepriteRuntime.ensure_initialized()


func _ready() -> void:
	AsepriteRuntime.ensure_initialized()
	_import_button.pressed.connect(func() -> void:
		if AsepriteRuntime.instance != null: AsepriteRuntime.instance.open_import_dialog())
	_file_selector.item_selected.connect(_on_selector_changed)
	_connect_runtime.call_deferred()


# Internal functions

func _connect_runtime() -> void:
	if AsepriteRuntime.instance == null:
		return
	AsepriteRuntime.instance.file_selected.connect(func(fid : int) -> void:
		_selected_file_id = fid
		_refresh_list())
	AsepriteRuntime.instance.files_changed.connect(_refresh_list)
	_refresh_list()


func _refresh_list() -> void:
	if AsepriteRuntime.instance == null:
		return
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
		if files[i].id == _selected_file_id:
			pick = i

	_file_selector.select(pick)
	_selected_file_id = int(_file_selector.get_item_metadata(pick))
	_properties.call("load_file", _selected_file_id)


# Signal functions

func _on_selector_changed(index : int) -> void:
	var meta : Variant = _file_selector.get_item_metadata(index)
	if meta != null:
		_selected_file_id = int(meta)
		_properties.call("load_file", _selected_file_id)
