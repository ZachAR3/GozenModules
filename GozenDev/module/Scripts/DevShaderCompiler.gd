class_name DevShaderCompiler
extends RefCounted

# Transpiles Godot canvas_item .gdshader (or raw GoZen GLSL compute) into RDShaderFile
# and extracts uniform declarations into keyframeable GoZen EffectParams.

const PRESETS : Array[Array] = [
	["CRT Scanlines (.gdshader)", "gdshader", """shader_type canvas_item;

uniform float intensity : hint_range(0.0, 1.0, 0.01) = 0.45;
uniform float scanline_count : hint_range(40.0, 720.0, 1.0) = 240.0;
uniform float aberration : hint_range(0.0, 0.02, 0.0005) = 0.003;
uniform float vignette : hint_range(0.0, 1.0, 0.01) = 0.35;

void fragment() {
	vec2 uv = UV;
	float r = texture(TEXTURE, uv + vec2(aberration, 0.0)).r;
	float g = texture(TEXTURE, uv).g;
	float b = texture(TEXTURE, uv - vec2(aberration, 0.0)).b;
	float a = texture(TEXTURE, uv).a;
	vec3 col = vec3(r, g, b);

	float scan = sin(uv.y * scanline_count * PI) * 0.5 + 0.5;
	col *= mix(1.0, 0.65 + 0.35 * scan, intensity);

	vec2 d = uv - 0.5;
	col *= 1.0 - dot(d, d) * vignette * 1.8;
	COLOR = vec4(col, a);
}"""],
	["Chromatic Glitch (.gdshader)", "gdshader", """shader_type canvas_item;

uniform float strength : hint_range(0.0, 0.08, 0.001) = 0.015;
uniform float speed : hint_range(0.0, 30.0, 0.5) = 8.0;
uniform float slices : hint_range(2.0, 64.0, 1.0) = 18.0;

float hash11(float p) {
	return fract(sin(p * 127.1) * 43758.5453);
}

void fragment() {
	float band = floor(UV.y * slices);
	float t = floor(TIME * speed);
	float rnd = hash11(band + t * 13.7);
	float shift = (rnd > 0.72) ? (hash11(band * 3.1 + t) - 0.5) * 2.0 * strength : 0.0;

	vec2 uv_r = clamp(UV + vec2(shift, 0.0), vec2(0.0), vec2(1.0));
	vec2 uv_b = clamp(UV - vec2(shift, 0.0), vec2(0.0), vec2(1.0));
	vec4 base = texture(TEXTURE, UV);
	COLOR = vec4(texture(TEXTURE, uv_r).r, base.g, texture(TEXTURE, uv_b).b, base.a);
}"""],
	["Pixelate & Posterize (.gdshader)", "gdshader", """shader_type canvas_item;

uniform float pixel_size : hint_range(1.0, 48.0, 1.0) = 8.0;
uniform int levels : hint_range(2, 32, 1) = 8;
uniform bool grayscale = false;

void fragment() {
	vec2 step_uv = TEXTURE_PIXEL_SIZE * max(1.0, pixel_size);
	vec2 uv = floor(UV / step_uv) * step_uv + step_uv * 0.5;
	vec4 c = texture(TEXTURE, clamp(uv, vec2(0.0), vec2(1.0)));
	float lv = max(2.0, float(levels));
	c.rgb = floor(c.rgb * lv + 0.5) / lv;
	if (grayscale) {
		float luma = dot(c.rgb, vec3(0.299, 0.587, 0.114));
		c.rgb = vec3(luma);
	}
	COLOR = c;
}"""],
	["Color Tint & Grade (.gdshader)", "gdshader", """shader_type canvas_item;

uniform vec4 tint : source_color = vec4(0.35, 0.75, 1.0, 1.0);
uniform float mix_amount : hint_range(0.0, 1.0, 0.01) = 0.35;
uniform float contrast : hint_range(0.2, 2.5, 0.01) = 1.1;
uniform float saturation : hint_range(0.0, 2.5, 0.01) = 1.15;

void fragment() {
	vec4 c = texture(TEXTURE, UV);
	vec3 rgb = (c.rgb - 0.5) * contrast + 0.5;
	float luma = dot(rgb, vec3(0.299, 0.587, 0.114));
	rgb = mix(vec3(luma), rgb, saturation);
	rgb = mix(rgb, rgb * tint.rgb * 1.4, mix_amount);
	COLOR = vec4(clamp(rgb, 0.0, 1.0), c.a);
}"""],
	["Vignette Pulse (.gdshader)", "gdshader", """shader_type canvas_item;

uniform vec4 color : source_color = vec4(0.05, 0.0, 0.12, 1.0);
uniform float radius : hint_range(0.1, 1.2, 0.01) = 0.55;
uniform float softness : hint_range(0.05, 1.0, 0.01) = 0.45;
uniform float pulse_speed : hint_range(0.0, 10.0, 0.1) = 2.0;

void fragment() {
	vec4 src = texture(TEXTURE, UV);
	float pulse = 1.0 + 0.08 * sin(TIME * pulse_speed * TAU);
	float dist = length(UV - 0.5);
	float v = smoothstep(radius * pulse, radius * pulse + softness, dist);
	COLOR = vec4(mix(src.rgb, color.rgb, v * color.a), src.a);
}"""],
	["Blank .gdshader", "gdshader", """shader_type canvas_item;

uniform float amount : hint_range(0.0, 1.0, 0.01) = 0.5;

void fragment() {
	vec4 src = texture(TEXTURE, UV);
	COLOR = vec4(mix(src.rgb, 1.0 - src.rgb, amount), src.a);
}"""],
	["Blank GoZen Compute (.glsl)", "glsl", """#[compute]
#version 450

layout(local_size_x = 8, local_size_y = 8, local_size_z = 1) in;

layout(set = 0, binding = 0) uniform sampler2D source_image;
layout(rgba8, set = 0, binding = 1) uniform writeonly image2D output_image;

layout(set = 0, binding = 2, std140) uniform Params {
	float amount; // range(0.0, 1.0, 0.01) default(0.5)
	int pass_index;
	int frame_nr;
} params;

void main() {
	ivec2 id = ivec2(gl_GlobalInvocationID.xy);
	ivec2 out_size = imageSize(output_image);
	if (id.x >= out_size.x || id.y >= out_size.y) {
		return;
	}
	vec2 uv = (vec2(id) + 0.5) / vec2(out_size);
	vec4 src = textureLod(source_image, uv, 0.0);
	imageStore(output_image, id, vec4(mix(src.rgb, 1.0 - src.rgb, params.amount), src.a));
}"""],
]

const SUPPORTED_TYPES : PackedStringArray = ["float", "int", "bool", "vec2", "ivec2", "vec3", "vec4"]


static func detect_format(source : String) -> String:
	if source.contains("#[compute]") || source.contains("gl_GlobalInvocationID") || source.contains("layout(local_size_x"):
		return "glsl"
	return "gdshader"


static func compile_to_shader_file(source : String, fmt : String = "", fps : float = 30.0) -> Dictionary:
	if source.strip_edges().is_empty():
		return { "ok": false, "error": "Shader source is empty." }
	var use_fmt : String = fmt if !fmt.is_empty() else detect_format(source)
	var params : Array[Dictionary] = []
	var glsl_full : String = ""

	if use_fmt == "gdshader":
		var tr : Dictionary = transpile_gdshader(source, fps)
		if !bool(tr.get("ok", false)):
			return tr
		glsl_full = str(tr["glsl"])
		params = tr["params"] as Array[Dictionary]
	else:
		glsl_full = source
		var block_err : String = _check_glsl_params_block(source)
		if !block_err.is_empty():
			return { "ok": false, "error": block_err }
		params = parse_glsl_params(source)
		for p : Dictionary in params:
			if str(p["glsl_type"]) == "ivec2":
				return { "ok": false, "error": "ivec2 fields in the Params block are not supported (GoZen uploads them as floats). Use vec2 for '%s'." % str(p["id"]) }

	var rd_code : String = _strip_compute_tag(glsl_full)
	var rd : RenderingDevice = RenderingServer.get_rendering_device()
	var local_rd : RenderingDevice = null
	if rd == null:
		local_rd = RenderingServer.create_local_rendering_device()
		rd = local_rd
	if rd == null:
		return {
			"ok": true,
			"headless": true,
			"format": use_fmt,
			"glsl": glsl_full,
			"params": params,
			"shader_file": null,
		}

	var src := RDShaderSource.new()
	src.language = RenderingDevice.SHADER_LANGUAGE_GLSL
	src.source_compute = rd_code
	var spirv : RDShaderSPIRV = rd.shader_compile_spirv_from_source(src)
	if local_rd != null:
		local_rd.free()

	var err_msg : String = spirv.compile_error_compute.strip_edges() if spirv != null else "Failed to compile compute shader."
	if spirv == null || !err_msg.is_empty():
		return {
			"ok": false,
			"format": use_fmt,
			"glsl": glsl_full,
			"params": params,
			"error": err_msg,
		}

	var shader_file := RDShaderFile.new()
	shader_file.set_bytecode(spirv)
	return {
		"ok": true,
		"headless": false,
		"format": use_fmt,
		"glsl": glsl_full,
		"params": params,
		"shader_file": shader_file,
	}


static func transpile_gdshader(source : String, fps : float = 30.0) -> Dictionary:
	var params : Array[Dictionary] = []
	var body_lines : PackedStringArray = []
	var screen_aliases : PackedStringArray = []
	var uni_re := RegEx.new()
	uni_re.compile("^\\s*uniform\\s+(?:(?:lowp|mediump|highp)\\s+)?([a-zA-Z0-9_]+)\\s+([a-zA-Z0-9_]+)(.*)$")

	for clean_line : String in _strip_comments(source).split("\n"):
		var trimmed : String = clean_line.strip_edges()
		if trimmed.begins_with("shader_type ") || trimmed.begins_with("render_mode "):
			continue
		var m : RegExMatch = uni_re.search(clean_line)
		if m != null:
			var gtype : String = m.get_string(1)
			var gname : String = m.get_string(2)
			var gtail : String = m.get_string(3)
			if gtype == "sampler2D":
				if gtail.contains("hint_screen_texture") || gname == "SCREEN_TEXTURE":
					screen_aliases.append("#define %s source_image" % gname)
					continue
				return { "ok": false, "error": "Unsupported extra sampler2D uniform '%s'. Use TEXTURE (or hint_screen_texture) to sample the clip." % gname }
			var spec : Dictionary = _parse_gdshader_uniform(gtype, gname, gtail)
			if !spec.is_empty():
				params.append(spec)
			continue
		body_lines.append(clean_line)

	var body : String = "\n".join(body_lines)
	body = _rewrite_texture_calls(body)

	var discard_re := RegEx.new()
	discard_re.compile("(?<![A-Za-z0-9_])discard\\s*;")
	body = discard_re.sub(body, "{ COLOR = vec4(0.0); return; }", true)

	var frag_re := RegEx.new()
	frag_re.compile("void\\s+fragment\\s*\\(\\s*\\)")
	if frag_re.search(body) == null:
		return { "ok": false, "error": "Missing 'void fragment()' function in .gdshader source." }
	body = frag_re.sub(body, "void _gz_fragment(vec2 UV, vec2 TEXTURE_PIXEL_SIZE, vec4 FRAGCOORD, inout vec4 COLOR)", false)

	var ubo_lines : PackedStringArray = []
	var def_lines : PackedStringArray = []
	var refs : Dictionary = {} # uniform name -> GLSL expression that reads it from the Params block
	for alias : String in screen_aliases:
		def_lines.append(alias)
	for p : Dictionary in params:
		var pname : String = str(p["id"])
		var ptype : String = str(p["glsl_type"])
		var is_col : bool = bool(p.get("is_color", false))
		var decl_re := RegEx.create_from_string("(?<![A-Za-z0-9_])(float|int|uint|bool|[iu]?vec[234]|mat[234])\\s+%s(?![A-Za-z0-9_])" % pname)
		if decl_re.search(body) != null:
			return { "ok": false, "error": "Uniform '%s' is also declared as a local variable or function parameter. Rename one of them." % pname }
		# GoZen uploads Vector2i params and interpolated int keyframes as floats,
		# so ivec2 and int are stored as float types and cast back.
		var ubo_type : String = ptype
		var ref : String = "params." + pname
		match ptype:
			"bool":
				ubo_type = "int"
				ref = "(params.%s != 0)" % pname
			"int":
				ubo_type = "float"
				ref = "int(params.%s)" % pname
				for key : String in ["default_value", "min_value", "max_value"]:
					if p.get(key) != null:
						p[key] = float(p[key])
				p["step"] = maxf(1.0, float(p.get("step", 0.0)))
			"ivec2":
				ubo_type = "vec2"
				ref = "ivec2(params.%s)" % pname
			"vec3":
				if is_col:
					ubo_type = "vec4"
					ref = "params.%s.rgb" % pname
		ubo_lines.append("\t%s %s;" % [ubo_type, pname])
		refs[pname] = "(%s)" % ref
	body = _replace_uniform_refs(body, refs)
	ubo_lines.append("\tint pass_index;")
	ubo_lines.append("\tint frame_nr;")

	var safe_fps : float = maxf(1.0, fps)
	var glsl : String = """#[compute]
#version 450

layout(local_size_x = 8, local_size_y = 8, local_size_z = 1) in;

layout(set = 0, binding = 0) uniform sampler2D source_image;
layout(rgba8, set = 0, binding = 1) uniform writeonly image2D output_image;

layout(set = 0, binding = 2, std140) uniform Params {
%s
} params;

const float PI = 3.14159265359;
const float TAU = 6.28318530718;
const float E = 2.71828182846;

#define TEXTURE source_image
#define SCREEN_UV UV
#define SCREEN_PIXEL_SIZE TEXTURE_PIXEL_SIZE
#define TIME (float(params.frame_nr) / %.4f)
%s

%s

void main() {
	ivec2 _gz_id = ivec2(gl_GlobalInvocationID.xy);
	ivec2 _gz_size = imageSize(output_image);
	if (_gz_id.x >= _gz_size.x || _gz_id.y >= _gz_size.y) {
		return;
	}
	vec2 _gz_uv = (vec2(_gz_id) + 0.5) / vec2(_gz_size);
	vec2 _gz_ps = 1.0 / vec2(_gz_size);
	vec4 _gz_fc = vec4(vec2(_gz_id) + 0.5, 0.0, 1.0);
	vec4 _gz_col = textureLod(source_image, _gz_uv, 0.0);
	_gz_fragment(_gz_uv, _gz_ps, _gz_fc, _gz_col);
	imageStore(output_image, _gz_id, _gz_col);
}
""" % ["\n".join(ubo_lines), safe_fps, "\n".join(def_lines), body]

	return { "ok": true, "glsl": glsl, "params": params }


static func parse_glsl_params(source : String) -> Array[Dictionary]:
	var params : Array[Dictionary] = []
	var block_re := RegEx.new()
	block_re.compile("uniform\\s+Params\\s*\\{([\\s\\S]*?)\\}")
	var bm : RegExMatch = block_re.search(source)
	if bm == null:
		return params

	var field_re := RegEx.new()
	field_re.compile("^\\s*(float|int|bool|vec2|ivec2|vec3|vec4)\\s+([a-zA-Z0-9_]+)\\s*;(.*)$")
	for raw_line : String in bm.get_string(1).split("\n"):
		var m : RegExMatch = field_re.search(raw_line)
		if m == null:
			continue
		var glsl_type : String = m.get_string(1)
		var pname : String = m.get_string(2)
		if pname == "pass_index" || pname == "frame_nr":
			continue
		var comment : String = m.get_string(3)
		params.append(_parse_glsl_comment_hints(glsl_type, pname, comment))
	return params


# Every Params line must be one supported field, and GoZen packs pass_index and frame_nr last,
# so anything else would shift the uploaded values.
static func _check_glsl_params_block(source : String) -> String:
	var bm : RegExMatch = RegEx.create_from_string("uniform\\s+Params\\s*\\{([\\s\\S]*?)\\}").search(source)
	if bm == null:
		return ""
	var field_re := RegEx.create_from_string("^(float|int|bool|vec2|ivec2|vec3|vec4)\\s+([a-zA-Z0-9_]+)\\s*;$")
	var names : PackedStringArray = []
	for raw_line : String in bm.get_string(1).split("\n"):
		var line : String = raw_line.split("//")[0].strip_edges()
		if line.is_empty():
			continue
		var m : RegExMatch = field_re.search(line)
		if m == null:
			return "Unsupported Params field '%s'. Use one float, int, bool, vec2, vec3 or vec4 per line." % line
		names.append(m.get_string(2))
	if (names.has("pass_index") || names.has("frame_nr")) && (names.size() < 2 || names[-2] != "pass_index" || names[-1] != "frame_nr"):
		return "pass_index and frame_nr must be the last two Params fields, in that order."
	return ""


static func build_effect(effect_id : String, nickname : String, tooltip : String, shader_path : String, param_specs : Array[Dictionary], passes : int = 1) -> Effect:
	var eff := Effect.new()
	eff.id = effect_id
	eff.nickname = nickname if !nickname.is_empty() else "Custom Shader"
	eff.tooltip = tooltip
	eff.shader_path = shader_path
	eff.shader_passes = clampi(passes, 1, 8)
	var built : Array[EffectParam] = []
	for spec : Dictionary in param_specs:
		var ep := EffectParam.new()
		ep.id = str(spec["id"])
		ep.nickname = str(spec.get("nickname", str(spec["id"]).capitalize()))
		ep.tooltip = str(spec.get("tooltip", ""))
		ep.default_value = spec["default_value"]
		ep.min_value = spec.get("min_value", null)
		ep.max_value = spec.get("max_value", null)
		ep.step = float(spec.get("step", 0.0))
		ep.keyframeable = bool(spec.get("keyframeable", true))
		ep.has_slider = ep.min_value != null && ep.max_value != null && (typeof(ep.default_value) == TYPE_FLOAT || typeof(ep.default_value) == TYPE_INT)
		built.append(ep)
	eff.params = built
	eff.set_default_keyframe()
	return eff


static func _parse_gdshader_uniform(glsl_type : String, pname : String, tail : String) -> Dictionary:
	if !SUPPORTED_TYPES.has(glsl_type):
		return {}
	var clean_tail : String = tail.split("//")[0].strip_edges().trim_suffix(";").strip_edges()
	var is_color : bool = clean_tail.contains("source_color") || clean_tail.contains("hint_color")
	var min_val : Variant = null
	var max_val : Variant = null
	var step_val : float = 0.0

	var range_re := RegEx.new()
	range_re.compile("hint_range\\s*\\(([^\\)]+)\\)")
	var rm : RegExMatch = range_re.search(clean_tail)
	if rm != null:
		var parts : PackedStringArray = rm.get_string(1).split(",")
		if parts.size() >= 2:
			if glsl_type == "int":
				min_val = int(float(parts[0].strip_edges()))
				max_val = int(float(parts[1].strip_edges()))
			else:
				min_val = float(parts[0].strip_edges())
				max_val = float(parts[1].strip_edges())
		if parts.size() >= 3:
			step_val = float(parts[2].strip_edges())

	var eq_idx : int = clean_tail.find("=")
	var def_str : String = clean_tail.substr(eq_idx + 1).strip_edges() if eq_idx != -1 else ""
	var def_val : Variant = _parse_default_value(glsl_type, def_str, is_color)
	if min_val == null && max_val == null:
		if glsl_type == "float":
			var fv : float = float(def_val)
			min_val = minf(0.0, fv * 2.0)
			max_val = maxf(1.0, absf(fv) * 2.0 if absf(fv) > 0.5 else 1.0)
		elif glsl_type == "int":
			var iv : int = int(def_val)
			min_val = mini(0, iv)
			max_val = maxi(10, iv * 2)

	return {
		"id": pname,
		"nickname": pname.replace("_", " ").capitalize(),
		"glsl_type": glsl_type,
		"is_color": is_color,
		"default_value": def_val,
		"min_value": min_val,
		"max_value": max_val,
		"step": step_val,
	}


static func _parse_glsl_comment_hints(glsl_type : String, pname : String, comment : String) -> Dictionary:
	# Only vec4 can be a color here: the user's own Params block fixes the layout, and a Color is packed as 16 bytes.
	var is_color : bool = glsl_type == "vec4" && comment.to_lower().contains("color")
	var min_val : Variant = null
	var max_val : Variant = null
	var step_val : float = 0.0
	var def_str : String = ""

	var range_re := RegEx.new()
	range_re.compile("range\\s*\\(([^\\)]+)\\)")
	var rm : RegExMatch = range_re.search(comment)
	if rm != null:
		var parts : PackedStringArray = rm.get_string(1).split(",")
		if parts.size() >= 2:
			min_val = int(float(parts[0].strip_edges())) if glsl_type == "int" else float(parts[0].strip_edges())
			max_val = int(float(parts[1].strip_edges())) if glsl_type == "int" else float(parts[1].strip_edges())
		if parts.size() >= 3:
			step_val = float(parts[2].strip_edges())

	var def_re := RegEx.new()
	def_re.compile("default\\s*\\(([^\\)]+)\\)")
	var dm : RegExMatch = def_re.search(comment)
	if dm != null:
		def_str = dm.get_string(1).strip_edges()

	var def_val : Variant = _parse_default_value(glsl_type, def_str, is_color)
	if min_val == null && max_val == null:
		if glsl_type == "float":
			min_val = 0.0
			max_val = maxf(1.0, absf(float(def_val)) * 2.0)
		elif glsl_type == "int":
			min_val = 0
			max_val = maxi(10, int(def_val) * 2)

	return {
		"id": pname,
		"nickname": pname.replace("_", " ").capitalize(),
		"glsl_type": glsl_type,
		"is_color": is_color,
		"default_value": def_val,
		"min_value": min_val,
		"max_value": max_val,
		"step": step_val,
		# The user's own block declares ints as int, and interpolated keyframes would arrive as floats.
		"keyframeable": glsl_type != "int",
	}


static func _parse_default_value(glsl_type : String, expr : String, is_color : bool) -> Variant:
	var scan : String = expr
	var lp : int = scan.find("(")
	var rp : int = scan.rfind(")")
	if lp != -1 && rp > lp:
		scan = scan.substr(lp + 1, rp - lp - 1)
	var nums : Array[float] = []
	var num_re := RegEx.new()
	num_re.compile("(?<![A-Za-z0-9_])-?(?:\\d+\\.?\\d*|\\.\\d+)(?:[eE][-+]?\\d+)?")
	for m : RegExMatch in num_re.search_all(scan):
		nums.append(float(m.get_string()))

	match glsl_type:
		"bool":
			return expr.to_lower() == "true" || (!nums.is_empty() && nums[0] != 0.0)
		"int":
			return int(nums[0]) if !nums.is_empty() else 0
		"float":
			return nums[0] if !nums.is_empty() else 0.0
		"vec2", "ivec2":
			var x : float = nums[0] if nums.size() >= 1 else 0.0
			var y : float = nums[1] if nums.size() >= 2 else x
			return Vector2i(int(x), int(y)) if glsl_type == "ivec2" else Vector2(x, y)
		"vec3":
			var x : float = nums[0] if nums.size() >= 1 else 0.0
			var y : float = nums[1] if nums.size() >= 2 else x
			var z : float = nums[2] if nums.size() >= 3 else x
			return Color(x, y, z, 1.0) if is_color else Vector3(x, y, z)
		"vec4":
			var r : float = nums[0] if nums.size() >= 1 else 1.0
			var g : float = nums[1] if nums.size() >= 2 else r
			var b : float = nums[2] if nums.size() >= 3 else r
			# vec4(x) sets all four components, alpha included.
			var a : float = nums[3] if nums.size() >= 4 else (r if nums.size() == 1 else 1.0)
			return Color(r, g, b, a) if is_color else Vector4(r, g, b, a)
	return 0.0


static func _rewrite_texture_calls(code : String) -> String:
	# Compute shaders require explicit LOD: rewrite texture(sampler, uv) -> textureLod(sampler, uv, 0.0).
	var out : String = ""
	var i : int = 0
	var n : int = code.length()
	while i < n:
		if code.substr(i, 2) == "//":
			var nl : int = code.find("\n", i)
			var end_i : int = n if nl == -1 else nl
			out += code.substr(i, end_i - i)
			i = end_i
			continue
		if code.substr(i, 2) == "/*":
			var cl : int = code.find("*/", i + 2)
			var end_i : int = n if cl == -1 else cl + 2
			out += code.substr(i, end_i - i)
			i = end_i
			continue
		if code.substr(i, 8) == "texture(" && (i == 0 || !_is_ident_char(code[i - 1])):
			var depth : int = 1
			var j : int = i + 8
			var comma_count : int = 0
			while j < n && depth > 0:
				if code.substr(j, 2) == "//":
					var cnl : int = code.find("\n", j)
					j = n if cnl == -1 else cnl + 1
					continue
				if code.substr(j, 2) == "/*":
					var ccl : int = code.find("*/", j + 2)
					j = n if ccl == -1 else ccl + 2
					continue
				var ch : String = code[j]
				if ch == "(":
					depth += 1
				elif ch == ")":
					depth -= 1
					if depth == 0:
						break
				elif ch == "," && depth == 1:
					comma_count += 1
				j += 1
			var inner : String = code.substr(i + 8, j - (i + 8))
			if comma_count == 1:
				out += "textureLod(" + _rewrite_texture_calls(inner) + ", 0.0)"
			else:
				out += "textureLod(" + _rewrite_texture_calls(inner) + ")"
			i = j + 1
		else:
			out += code[i]
			i += 1
	return out


# Replaces uniform names with their Params expression, skipping comments and member
# accesses such as col.r, so a uniform named like a swizzle still compiles.
static func _replace_uniform_refs(code : String, refs : Dictionary) -> String:
	var out : String = ""
	var i : int = 0
	var n : int = code.length()
	while i < n:
		if code.substr(i, 2) == "//" || code.substr(i, 2) == "/*":
			var is_line : bool = code.substr(i, 2) == "//"
			var end_i : int = code.find("\n" if is_line else "*/", i + 2)
			end_i = n if end_i == -1 else (end_i if is_line else end_i + 2)
			out += code.substr(i, end_i - i)
			i = end_i
			continue
		if !_is_ident_char(code[i]):
			out += code[i]
			i += 1
			continue
		var j : int = i
		while j < n && _is_ident_char(code[j]):
			j += 1
		var word : String = code.substr(i, j - i)
		var k : int = i - 1
		while k >= 0 && code[k] in [" ", "\t", "\n", "\r"]:
			k -= 1
		var is_member : bool = k >= 0 && code[k] == "."
		out += str(refs[word]) if refs.has(word) && !is_member else word
		i = j
	return out


static func _is_ident_char(ch : String) -> bool:
	return (ch >= "a" && ch <= "z") || (ch >= "A" && ch <= "Z") || (ch >= "0" && ch <= "9") || ch == "_"


static func _strip_comments(code : String) -> String:
	var out : String = ""
	var i : int = 0
	var n : int = code.length()
	while i < n:
		if code.substr(i, 2) == "//":
			var nl : int = code.find("\n", i + 2)
			i = n if nl == -1 else nl
			continue
		if code.substr(i, 2) == "/*":
			var cl : int = code.find("*/", i + 2)
			var end_i : int = n if cl == -1 else cl + 2
			# Preserve newlines so line indices stay aligned with the original source.
			var newlines : int = code.substr(i, end_i - i).count("\n")
			if newlines > 0:
				out += "\n".repeat(newlines)
			else:
				out += " "
			i = end_i
			continue
		out += code[i]
		i += 1
	return out


static func _strip_compute_tag(glsl : String) -> String:
	var out : PackedStringArray = []
	for line : String in glsl.split("\n"):
		if line.strip_edges() == "#[compute]":
			continue
		out.append(line)
	return "\n".join(out)
