extends Resource


enum LoopMode { AUTO = 0, LOOP = 1, HOLD_LAST = 2, CLEAR_AFTER_END = 3 }
enum FilterMode { NEAREST = 0, LINEAR = 1 }
enum ScaleMode { FIT = 0, INTEGER_FIT = 1, FILL = 2, ORIGINAL = 3 }
enum BackgroundMode { TRANSPARENT = 0, SOLID_COLOR = 1 }

const SCALAR_DEFAULTS : Dictionary = {
	"single_frame": false, "single_frame_index": 0, "tag_name": "", "direction": -1,
	"loop_mode": LoopMode.AUTO, "speed": 1.0, "filter_mode": FilterMode.NEAREST,
	"scale_mode": ScaleMode.FIT, "scale_multiplier": 1.0,
	"background_mode": BackgroundMode.TRANSPARENT, "slice_name": "", "include_hidden_layers": false,
}

@export var single_frame : bool = false
@export var single_frame_index : int = 0
@export var tag_name : String = ""
@export var direction : int = -1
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


func to_dict() -> Dictionary:
	var out : Dictionary = { "background_color": background_color.to_html(true), "layer_visibility": {} }
	for k : String in SCALAR_DEFAULTS.keys():
		out[k] = get(k)
	for k : Variant in layer_visibility.keys():
		(out["layer_visibility"] as Dictionary)[str(k)] = bool(layer_visibility[k])
	return out


func from_dict(data : Dictionary) -> void:
	for k : String in SCALAR_DEFAULTS.keys():
		set(k, data.get(k, SCALAR_DEFAULTS[k]))
	single_frame_index = maxi(0, single_frame_index)
	speed = maxf(0.01, speed)
	scale_multiplier = maxf(0.05, scale_multiplier)
	background_color = Color.from_string(str(data.get("background_color", "#000000ff")), Color.BLACK)
	layer_visibility.clear()
	var raw : Variant = data.get("layer_visibility", {})
	if raw is Dictionary:
		for k : Variant in (raw as Dictionary).keys():
			layer_visibility[int(k)] = bool((raw as Dictionary)[k])


func reset() -> void:
	from_dict({})
