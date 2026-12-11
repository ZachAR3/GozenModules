extends Node

# Real Vulkan GPU compute shader compilation & pixel-verification test for GoZen Dev Shaders.

var _passed : int = 0
var _failed : int = 0


func _assert(cond : bool, label : String) -> void:
	if cond:
		_passed += 1
		print("  [PASS] " + label)
	else:
		_failed += 1
		printerr("  [FAIL] " + label)


func _ready() -> void:
	var repo_dir : String = (get_script() as Resource).resource_path.get_base_dir().get_base_dir()
	var Compiler = load(repo_dir.path_join("GozenDev/module/Scripts/DevShaderCompiler.gd"))
	var rd : RenderingDevice = RenderingServer.create_local_rendering_device()
	if rd == null:
		print("GPU shader render check: SKIPPED (no local RenderingDevice available)")
		get_tree().quit(0)
		return

	print("--- GoZen Dev GPU Shader Render ---")

	# 1. All 7 starter presets compile to real SPIR-V bytecode
	var all_spirv : bool = true
	for spec : Array in Compiler.PRESETS:
		var r : Dictionary = Compiler.compile_to_shader_file(str(spec[2]), str(spec[1]), 30.0)
		var sf : RDShaderFile = r.get("shader_file") as RDShaderFile
		if !bool(r.get("ok", false)) || sf == null || sf.get_spirv().bytecode_compute.is_empty():
			all_spirv = false
			printerr("  Preset failed SPIR-V: %s -> %s" % [str(spec[0]), str(r.get("error", ""))])
	_assert(all_spirv, "All %d shader presets compile to real Vulkan SPIR-V bytecode" % Compiler.PRESETS.size())

	# 2. .gdshader with vec4 source_color, float, bool, highp, hint_screen_texture, and texture() renders exact pixels
	var gd_src : String = """shader_type canvas_item;
uniform sampler2D screen_tex : hint_screen_texture;
uniform vec4 tint : source_color = vec4(1.0, 0.5, 0.0, 1.0);
uniform highp float mix_amt : hint_range(0.0, 1.0, 0.01) = 0.5;
uniform bool swap_rb = true;

void fragment() {
	// texture(TEXTURE, UV) inside comment must be ignored
	vec4 s = texture(screen_tex, SCREEN_UV);
	vec3 rgb = swap_rb ? vec3(s.b, s.g, s.r) : s.rgb;
	COLOR = vec4(mix(rgb, tint.rgb, mix_amt), s.a);
}"""
	var src_col := Color(0.2, 0.4, 0.8, 1.0)
	var out_img : Image = _dispatch_shader(rd, Compiler, gd_src, "gdshader", _solid_img(src_col))
	var px : Color = out_img.get_pixel(8, 8) if out_img != null else Color.BLACK
	# Expected: swap_rb -> (0.8, 0.4, 0.2), mix with (1.0, 0.5, 0.0) by 0.5 -> (0.9, 0.45, 0.1)
	_assert(out_img != null && absf(px.r - 0.9) < 0.02 && absf(px.g - 0.45) < 0.02 && absf(px.b - 0.1) < 0.02 && absf(px.a - 1.0) < 0.02,
			"Transpiled .gdshader renders exact GPU pixels with GoZen std140 UBO (got %.2f, %.2f, %.2f)" % [px.r, px.g, px.b])

	# 3. discard; in .gdshader outputs transparent pixels on left half and preserves right half
	var discard_src : String = """shader_type canvas_item;
void fragment() {
	if (UV.x < 0.5) {
		discard;
	}
	COLOR = texture(TEXTURE, UV);
}"""
	var disc_img : Image = _dispatch_shader(rd, Compiler, discard_src, "gdshader", _solid_img(Color(0.6, 0.3, 0.9, 1.0)))
	_assert(disc_img != null && disc_img.get_pixel(2, 8).a < 0.02 && disc_img.get_pixel(12, 8).a > 0.98,
			"Transpiled .gdshader discard; clears alpha cleanly on GPU")

	# 4. Native GoZen GLSL compute shader renders exact pixels
	var glsl_src : String = """#[compute]
#version 450
layout(local_size_x = 8, local_size_y = 8, local_size_z = 1) in;
layout(set = 0, binding = 0) uniform sampler2D source_image;
layout(rgba8, set = 0, binding = 1) uniform writeonly image2D output_image;
layout(set = 0, binding = 2, std140) uniform Params {
	float scale; // range(0.0, 2.0) default(0.5)
	int pass_index;
	int frame_nr;
} params;
void main() {
	ivec2 id = ivec2(gl_GlobalInvocationID.xy);
	ivec2 sz = imageSize(output_image);
	if (id.x >= sz.x || id.y >= sz.y) return;
	vec4 c = textureLod(source_image, (vec2(id) + 0.5) / vec2(sz), 0.0);
	imageStore(output_image, id, vec4(c.rgb * params.scale, c.a));
}"""
	var glsl_img : Image = _dispatch_shader(rd, Compiler, glsl_src, "glsl", _solid_img(Color(0.8, 0.6, 0.4, 1.0)))
	var gpx : Color = glsl_img.get_pixel(8, 8) if glsl_img != null else Color.BLACK
	_assert(glsl_img != null && absf(gpx.r - 0.4) < 0.02 && absf(gpx.g - 0.3) < 0.02 && absf(gpx.b - 0.2) < 0.02,
			"Native GoZen GLSL compute shader renders exact GPU pixels (got %.2f, %.2f, %.2f)" % [gpx.r, gpx.g, gpx.b])

	# 5. Stacked 2-shader chain (invert -> scale 0.5) vs Orig bypass (scale 0.5 directly on source)
	var inv_src : String = """shader_type canvas_item;
void fragment() {
	vec4 c = texture(TEXTURE, UV);
	COLOR = vec4(1.0 - c.rgb, c.a);
}"""
	var step1 : Image = _dispatch_shader(rd, Compiler, inv_src, "gdshader", _solid_img(Color(0.2, 0.4, 0.8, 1.0)))
	var stacked : Image = _dispatch_shader(rd, Compiler, glsl_src, "glsl", step1)
	var orig_only : Image = _dispatch_shader(rd, Compiler, glsl_src, "glsl", _solid_img(Color(0.2, 0.4, 0.8, 1.0)))
	var spx : Color = stacked.get_pixel(8, 8) if stacked != null else Color.BLACK
	var opx : Color = orig_only.get_pixel(8, 8) if orig_only != null else Color.BLACK
	_assert(absf(spx.r - 0.4) < 0.02 && absf(spx.b - 0.1) < 0.02 && absf(opx.r - 0.1) < 0.02 && absf(opx.b - 0.4) < 0.02,
			"Stacked shader chain and Orig-source bypass produce distinct exact GPU outputs")

	rd.free()
	print("GPU Shader Render Result: %d passed | %d failed" % [_passed, _failed])
	get_tree().quit(0 if _failed == 0 else 1)


func _solid_img(c : Color) -> Image:
	var img := Image.create(16, 16, false, Image.FORMAT_RGBA8)
	img.fill(c)
	return img


func _dispatch_shader(rd : RenderingDevice, Compiler : GDScript, source : String, fmt : String, input_img : Image) -> Image:
	if input_img == null:
		return null
	var comp : Dictionary = Compiler.compile_to_shader_file(source, fmt, 30.0)
	if !bool(comp.get("ok", false)) || !(comp.get("shader_file") is RDShaderFile):
		return null
	var sf : RDShaderFile = comp["shader_file"] as RDShaderFile
	var eff : Effect = Compiler.build_effect("gpu_test", "GPU Test", "", "devshader://gpu_test", comp["params"] as Array[Dictionary], 1)
	var ec := EffectCache.new()
	var ubo_bytes : PackedByteArray = ec.get_buffer_data(eff, 15, Vector2i(16, 16), 0)

	var shader_rid : RID = rd.shader_create_from_spirv(sf.get_spirv())
	var pipeline_rid : RID = rd.compute_pipeline_create(shader_rid)

	var tf_in := RDTextureFormat.new()
	tf_in.width = 16
	tf_in.height = 16
	tf_in.format = RenderingDevice.DATA_FORMAT_R8G8B8A8_UNORM
	tf_in.usage_bits = RenderingDevice.TEXTURE_USAGE_SAMPLING_BIT | RenderingDevice.TEXTURE_USAGE_CAN_UPDATE_BIT
	var tex_in : RID = rd.texture_create(tf_in, RDTextureView.new(), [input_img.get_data()])

	var tf_out := RDTextureFormat.new()
	tf_out.width = 16
	tf_out.height = 16
	tf_out.format = RenderingDevice.DATA_FORMAT_R8G8B8A8_UNORM
	tf_out.usage_bits = RenderingDevice.TEXTURE_USAGE_STORAGE_BIT | RenderingDevice.TEXTURE_USAGE_CAN_COPY_FROM_BIT
	var tex_out : RID = rd.texture_create(tf_out, RDTextureView.new())

	var sampler_rid : RID = rd.sampler_create(RDSamplerState.new())
	var buf_rid : RID = rd.uniform_buffer_create(ubo_bytes.size(), ubo_bytes)

	var u0 := RDUniform.new()
	u0.uniform_type = RenderingDevice.UNIFORM_TYPE_SAMPLER_WITH_TEXTURE
	u0.binding = 0
	u0.add_id(sampler_rid)
	u0.add_id(tex_in)

	var u1 := RDUniform.new()
	u1.uniform_type = RenderingDevice.UNIFORM_TYPE_IMAGE
	u1.binding = 1
	u1.add_id(tex_out)

	var u2 := RDUniform.new()
	u2.uniform_type = RenderingDevice.UNIFORM_TYPE_UNIFORM_BUFFER
	u2.binding = 2
	u2.add_id(buf_rid)

	var uset : RID = rd.uniform_set_create([u0, u1, u2], shader_rid, 0)
	var cl : int = rd.compute_list_begin()
	rd.compute_list_bind_compute_pipeline(cl, pipeline_rid)
	rd.compute_list_bind_uniform_set(cl, uset, 0)
	rd.compute_list_dispatch(cl, 2, 2, 1)
	rd.compute_list_end()
	rd.submit()
	rd.sync()

	var out_bytes : PackedByteArray = rd.texture_get_data(tex_out, 0)
	var out_img : Image = Image.create_from_data(16, 16, false, Image.FORMAT_RGBA8, out_bytes)

	for rid : RID in [uset, buf_rid, sampler_rid, tex_out, tex_in, pipeline_rid, shader_rid]:
		if rid.is_valid():
			rd.free_rid(rid)
	return out_img
