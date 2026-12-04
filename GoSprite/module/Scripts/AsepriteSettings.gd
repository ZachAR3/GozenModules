extends Resource


# Enums

enum LoopMode { AUTO = 0, LOOP = 1, HOLD_LAST = 2, CLEAR_AFTER_END = 3 }
enum FilterMode { NEAREST = 0, LINEAR = 1 }
enum ScaleMode { FIT = 0, INTEGER_FIT = 1, FILL = 2, ORIGINAL = 3 }
enum BackgroundMode { TRANSPARENT = 0, SOLID_COLOR = 1 }


# Import properties

@export var single_frame : bool = false
@export var single_frame_index : int = 0
@export var tag_name : String = ""
@export var direction : int = -1 # -1 = Auto from tag
@export var loop_mode : int = LoopMode.AUTO
@export var speed : float = 1.0
@export var filter_mode : int = FilterMode.NEAREST
@export var scale_mode : int = ScaleMode.FIT
@export var scale_multiplier : float = 1.0
@export var background_mode : int = BackgroundMode.TRANSPARENT
@export var background_color : Color = Color.BLACK
@export var slice_name : String = ""
@export var include_hidden_layers : bool = false
@export var layer_visibility : Dictionary = {}


# Serialization

func to_dict() -> Dictionary:
	var layers_out : Dictionary = {}
	for key : Variant in layer_visibility.keys():
		layers_out[str(key)] = bool(layer_visibility[key])

	return {
		"single_frame": single_frame,
		"single_frame_index": single_frame_index,
		"tag_name": tag_name,
		"direction": direction,
		"loop_mode": loop_mode,
		"speed": speed,
		"filter_mode": filter_mode,
		"scale_mode": scale_mode,
		"scale_multiplier": scale_multiplier,
		"background_mode": background_mode,
		"background_color": background_color.to_html(true),
		"slice_name": slice_name,
		"include_hidden_layers": include_hidden_layers,
		"layer_visibility": layers_out,
	}


func from_dict(data : Dictionary) -> void:
	single_frame = bool(data.get("single_frame", false))
	single_frame_index = maxi(0, int(data.get("single_frame_index", 0)))
	tag_name = str(data.get("tag_name", ""))
	direction = int(data.get("direction", -1))
	loop_mode = int(data.get("loop_mode", LoopMode.AUTO))
	speed = maxf(0.01, float(data.get("speed", 1.0)))
	filter_mode = int(data.get("filter_mode", FilterMode.NEAREST))
	scale_mode = int(data.get("scale_mode", ScaleMode.FIT))
	scale_multiplier = maxf(0.05, float(data.get("scale_multiplier", 1.0)))
	background_mode = int(data.get("background_mode", BackgroundMode.TRANSPARENT))
	background_color = Color.from_string(str(data.get("background_color", "#000000ff")), Color.BLACK)
	slice_name = str(data.get("slice_name", ""))
	include_hidden_layers = bool(data.get("include_hidden_layers", false))

	layer_visibility.clear()
	var raw_layers : Variant = data.get("layer_visibility", {})
	if raw_layers is Dictionary:
		for key : Variant in (raw_layers as Dictionary).keys():
			layer_visibility[int(key)] = bool((raw_layers as Dictionary)[key])


func reset() -> void:
	from_dict({})
