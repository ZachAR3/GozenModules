class_name DevAlgoRenderer
extends RefCounted


const DevTheme = preload("res://modules/gozen_dev/Scripts/DevTheme.gd")


# Constants

const MODES : PackedStringArray = [
	"Node Graph / Flowchart (Recommended)",
	"Memory & Data Structures",
	"Custom 2D Grid / Tilemap",
]

const GRAPH_LAYOUTS : PackedStringArray = [
	"Flow (Left -> Right)",
	"Hierarchy (Top -> Down)",
	"Circle",
]

const STRUCT_STYLES : PackedStringArray = [
	"Array / Memory Cells (Recommended)",
	"Linked List (Arrows)",
	"Vertical Stack",
]

const GRID_SOLVERS : PackedStringArray = [
	"A* Path (S -> G)",
	"BFS Path (S -> G)",
	"Static / Reveal Grid",
]


# Public API

static func draw(
		canvas : CanvasItem,
		rect : Rect2,
		cfg : Dictionary,
		progress : float,
		bg_opacity : float,
		mono_font : Font,
		ui_font : Font) -> void:
	var pal : Dictionary = DevTheme.get_palette(int(cfg.get("theme", 0)))
	var scale_f : float = clampf(rect.size.y / 1080.0, 0.35, 2.5)
	var mode : int = int(cfg.get("mode", 0))
	var title : String = str(cfg.get("title", "Architecture & Data Diagram"))
	var pad : float = 56.0 * scale_f
	var card := Rect2(rect.position + Vector2(pad, pad), rect.size - Vector2(pad * 2.0, pad * 2.0))
	var body : Rect2 = DevTheme.draw_window_chrome(canvas, card, title, pal, ui_font, bg_opacity, scale_f)

	match mode:
		1:
			_draw_memory_struct(canvas, body, cfg, pal, progress, scale_f, mono_font, ui_font)
		2:
			_draw_custom_grid(canvas, body, cfg, pal, progress, scale_f, mono_font, ui_font)
		_:
			_draw_node_graph(canvas, body, cfg, pal, progress, scale_f, mono_font, ui_font)


# 1. Flexible Node Graph / Flowchart

static func _draw_node_graph(
		canvas : CanvasItem,
		body : Rect2,
		cfg : Dictionary,
		pal : Dictionary,
		progress : float,
		scale_f : float,
		mono_font : Font,
		ui_font : Font) -> void:
	var spec : String = str(cfg.get("graph_spec", "Input -> Physics : delta\nPhysics -> Collision : AABB\nCollision -> Render : draw\nRender -> Input : next frame"))
	var layout_mode : int = int(cfg.get("graph_layout", 0))
	var nodes : Array[String] = []
	var edges : Array[Dictionary] = []

	for raw : String in spec.split("\n", false):
		var line : String = raw.strip_edges()
		if line.is_empty():
			continue
		if !line.contains("->"):
			if !(line in nodes):
				nodes.append(line)
			continue
		var label : String = ""
		if line.contains(":"):
			var lp : PackedStringArray = line.split(":", true, 1)
			line = lp[0].strip_edges()
			label = lp[1].strip_edges() if lp.size() > 1 else ""
		var ep : PackedStringArray = line.split("->", false, 1)
		if ep.size() < 2:
			continue
		var a : String = ep[0].strip_edges()
		var b : String = ep[1].strip_edges()
		if !(a in nodes):
			nodes.append(a)
		if !(b in nodes):
			nodes.append(b)
		edges.append({ "from": a, "to": b, "label": label })

	if nodes.is_empty():
		return

	var node_pos : Dictionary = _layout_nodes(nodes, edges, body, layout_mode, scale_f)
	var active_edge : int = -1
	var active_node : String = nodes[0]

	var custom_path : PackedStringArray = str(cfg.get("active_path", "")).split(",", false)
	if custom_path.size() > 0 && !custom_path[0].strip_edges().is_empty():
		var idx : int = clampi(int(floor(progress * float(custom_path.size()))), 0, custom_path.size() - 1)
		active_node = custom_path[idx].strip_edges()
		if idx > 0:
			var prev_n : String = custom_path[idx - 1].strip_edges()
			for i : int in edges.size():
				if str(edges[i]["from"]) == prev_n && str(edges[i]["to"]) == active_node:
					active_edge = i
					break
	elif !edges.is_empty():
		active_edge = clampi(int(floor(progress * float(edges.size()))), 0, edges.size() - 1)
		active_node = str(edges[active_edge]["to"])

	var node_w : float = clampf(190.0 * scale_f, 110.0 * scale_f, body.size.x / float(maxi(2, mini(nodes.size(), 5))) - 36.0 * scale_f)
	var node_h : float = 68.0 * scale_f
	var fs : int = maxi(12, int(round(22.0 * scale_f)))
	var efs : int = maxi(11, int(round(17.0 * scale_f)))

	# Draw edges
	for i : int in edges.size():
		var e : Dictionary = edges[i]
		var p1 : Vector2 = node_pos[e["from"]] as Vector2
		var p2 : Vector2 = node_pos[e["to"]] as Vector2
		var diff : Vector2 = p2 - p1
		if diff.length() < 1.0:
			continue
		var dir : Vector2 = diff.normalized()
		var offset_a : float = minf(node_w * 0.52, absf(node_h * 0.54 / maxf(0.15, absf(dir.y))))
		var start_p : Vector2 = p1 + dir * offset_a
		var end_p : Vector2 = p2 - dir * offset_a
		var is_act : bool = i == active_edge
		var col : Color = (pal["accent3"] if is_act else pal["muted"]) as Color
		DevTheme.draw_arrow(canvas, start_p, end_p, col, (4.0 if is_act else 2.5) * scale_f, 15.0 * scale_f)
		var lbl : String = str(e["label"])
		if !lbl.is_empty():
			var mid : Vector2 = (start_p + end_p) * 0.5 + Vector2(-dir.y, dir.x) * (20.0 * scale_f)
			canvas.draw_string(mono_font, mid, lbl, HORIZONTAL_ALIGNMENT_LEFT, -1.0, efs, col)

	# Draw nodes
	for n_name : String in nodes:
		var pos : Vector2 = node_pos[n_name] as Vector2
		var is_act : bool = n_name == active_node
		var nrect := Rect2(pos - Vector2(node_w, node_h) * 0.5, Vector2(node_w, node_h))
		var fill : Color = (pal["accent"] if is_act else pal["surface"]) as Color
		var border : Color = (pal["accent3"] if is_act else pal["border"]) as Color
		var txt_col : Color = (pal["bg"] if is_act else pal["text"]) as Color
		DevTheme.draw_rounded_box(canvas, nrect, fill, border, 14.0 * scale_f, (3.0 if is_act else 2.0) * scale_f)
		canvas.draw_string(ui_font, Vector2(nrect.position.x, nrect.position.y + node_h * 0.62), n_name, HORIZONTAL_ALIGNMENT_CENTER, node_w, fs, txt_col)


static func _layout_nodes(nodes : Array[String], edges : Array[Dictionary], body : Rect2, layout_mode : int, scale_f : float) -> Dictionary:
	var pos : Dictionary = {}
	var n : int = nodes.size()
	var margin_x : float = 140.0 * scale_f
	var margin_y : float = 110.0 * scale_f
	var area := Rect2(body.position + Vector2(margin_x, margin_y), body.size - Vector2(margin_x * 2.0, margin_y * 2.0))

	if layout_mode == 2 || n <= 1: # Circle
		var center : Vector2 = body.position + body.size * 0.5
		var rx : float = body.size.x * 0.34
		var ry : float = body.size.y * 0.30
		for i : int in n:
			var ang : float = -PI * 0.5 + TAU * (float(i) / float(maxi(1, n)))
			pos[nodes[i]] = center + Vector2(cos(ang) * rx, sin(ang) * ry)
		return pos

	# Topological-ish layering by shortest distance from first node
	var depth : Dictionary = { nodes[0]: 0 }
	var queue : Array[String] = [nodes[0]]
	while !queue.is_empty():
		var cur : String = queue.pop_front()
		var d : int = int(depth[cur])
		for e : Dictionary in edges:
			if str(e["from"]) == cur:
				var nxt : String = str(e["to"])
				if !depth.has(nxt):
					depth[nxt] = d + 1
					queue.append(nxt)
	for nd : String in nodes:
		if !depth.has(nd):
			depth[nd] = 0

	var layers : Dictionary = {}
	var max_layer : int = 0
	for nd : String in nodes:
		var lv : int = int(depth[nd])
		max_layer = maxi(max_layer, lv)
		if !layers.has(lv):
			layers[lv] = []
		(layers[lv] as Array).append(nd)

	for lv : int in max_layer + 1:
		var group : Array = layers.get(lv, []) as Array
		var u : float = 0.5 if max_layer == 0 else float(lv) / float(max_layer)
		for j : int in group.size():
			var v : float = 0.5 if group.size() <= 1 else float(j) / float(group.size() - 1)
			if layout_mode == 0: # Left -> Right
				pos[group[j]] = Vector2(area.position.x + u * area.size.x, area.position.y + v * area.size.y)
			else: # Top -> Down
				pos[group[j]] = Vector2(area.position.x + v * area.size.x, area.position.y + u * area.size.y)
	return pos


# 2. Flexible Memory & Data Structures Stepper

static func _draw_memory_struct(
		canvas : CanvasItem,
		body : Rect2,
		cfg : Dictionary,
		pal : Dictionary,
		progress : float,
		scale_f : float,
		mono_font : Font,
		ui_font : Font) -> void:
	var raw_spec : String = str(cfg.get("struct_spec", "[10, 24, 38, 52, 64] | hi=0,3 | Compare head & mid\n[10, 24, 38, 52, 64] | ptr=0:L,4:R | Narrow range\n[10, 24, 38, 52, 64] | ok=2 | Found 38 at index 2"))
	var style_idx : int = int(cfg.get("struct_style", 0))
	var steps : Array[Dictionary] = _parse_struct_steps(raw_spec)
	if steps.is_empty():
		return

	var step_idx : int = clampi(int(floor(progress * float(steps.size()))), 0, steps.size() - 1)
	var st : Dictionary = steps[step_idx]
	var items : Array[String] = st["items"] as Array[String]
	var hi_set : Dictionary = st["hi"] as Dictionary
	var swap_set : Dictionary = st["swap"] as Dictionary
	var ok_set : Dictionary = st["ok"] as Dictionary
	var ptrs : Dictionary = st["ptrs"] as Dictionary
	var note : String = str(st["note"])

	var header_fs : int = maxi(13, int(round(24.0 * scale_f)))
	var header_txt : String = "Step %d / %d" % [step_idx + 1, steps.size()]
	if !note.is_empty():
		header_txt += "   -   " + note
	canvas.draw_string(ui_font, Vector2(body.position.x + 48.0 * scale_f, body.position.y + 48.0 * scale_f), header_txt, HORIZONTAL_ALIGNMENT_LEFT, body.size.x - 96.0 * scale_f, header_fs, pal["text"] as Color)

	var n : int = items.size()
	if n == 0:
		return

	var cell_fs : int = maxi(14, int(round(30.0 * scale_f)))
	var idx_fs : int = maxi(11, int(round(18.0 * scale_f)))

	if style_idx == 2: # Vertical Stack
		var cell_w : float = minf(380.0 * scale_f, body.size.x * 0.45)
		var gap : float = 12.0 * scale_f
		var avail_h : float = body.size.y - 140.0 * scale_f
		var cell_h : float = minf(76.0 * scale_f, (avail_h - gap * float(n - 1)) / float(n))
		var total_h : float = float(n) * cell_h + float(n - 1) * gap
		var x : float = body.position.x + (body.size.x - cell_w) * 0.5
		var start_y : float = body.position.y + 84.0 * scale_f + (avail_h - total_h) * 0.5
		for i : int in n:
			var draw_i : int = n - 1 - i # Top of stack at top
			var y : float = start_y + float(i) * (cell_h + gap)
			var col : Color = _cell_color(draw_i, hi_set, swap_set, ok_set, pal)
			var fill : Color = col
			fill.a = 0.22 if col != (pal["surface"] as Color) else 1.0
			DevTheme.draw_rounded_box(canvas, Rect2(x, y, cell_w, cell_h), fill, col if col != (pal["surface"] as Color) else pal["border"] as Color, 10.0 * scale_f, 2.5 * scale_f)
			canvas.draw_string(mono_font, Vector2(x, y + cell_h * 0.64), items[draw_i], HORIZONTAL_ALIGNMENT_CENTER, cell_w, cell_fs, pal["text"] as Color)
			canvas.draw_string(mono_font, Vector2(x - 64.0 * scale_f, y + cell_h * 0.62), "[%d]" % draw_i, HORIZONTAL_ALIGNMENT_RIGHT, 52.0 * scale_f, idx_fs, pal["muted"] as Color)
			if ptrs.has(draw_i):
				canvas.draw_string(mono_font, Vector2(x + cell_w + 18.0 * scale_f, y + cell_h * 0.62), "<- " + str(ptrs[draw_i]), HORIZONTAL_ALIGNMENT_LEFT, -1.0, idx_fs, pal["accent"] as Color)
		return

	# Horizontal Array or Linked List
	var is_linked : bool = style_idx == 1
	var gap_x : float = (58.0 if is_linked else 14.0) * scale_f
	var avail_w : float = body.size.x - 112.0 * scale_f
	var cell_w : float = minf(150.0 * scale_f, (avail_w - gap_x * float(n - 1)) / float(n))
	var cell_h : float = minf(120.0 * scale_f, cell_w * 0.85)
	var total_w : float = float(n) * cell_w + float(n - 1) * gap_x
	var start_x : float = body.position.x + (body.size.x - total_w) * 0.5
	var cy : float = body.position.y + (body.size.y - cell_h) * 0.5 + 10.0 * scale_f

	for i : int in n:
		var x : float = start_x + float(i) * (cell_w + gap_x)
		var col : Color = _cell_color(i, hi_set, swap_set, ok_set, pal)
		var is_default : bool = col == (pal["surface"] as Color)
		var fill : Color = col
		if !is_default:
			fill.a = 0.24
		DevTheme.draw_rounded_box(canvas, Rect2(x, cy, cell_w, cell_h), fill, pal["border"] as Color if is_default else col, 12.0 * scale_f, (2.0 if is_default else 3.0) * scale_f)
		canvas.draw_string(mono_font, Vector2(x, cy + cell_h * 0.62), items[i], HORIZONTAL_ALIGNMENT_CENTER, cell_w, cell_fs, pal["text"] as Color)
		canvas.draw_string(mono_font, Vector2(x, cy + cell_h + 28.0 * scale_f), "[%d]" % i, HORIZONTAL_ALIGNMENT_CENTER, cell_w, idx_fs, pal["muted"] as Color)

		if ptrs.has(i):
			var p_lbl : String = str(ptrs[i])
			var p_top := Vector2(x + cell_w * 0.5, cy - 52.0 * scale_f)
			DevTheme.draw_arrow(canvas, p_top, Vector2(x + cell_w * 0.5, cy - 8.0 * scale_f), pal["accent"] as Color, 3.0 * scale_f, 12.0 * scale_f)
			canvas.draw_string(mono_font, Vector2(x, p_top.y - 10.0 * scale_f), p_lbl, HORIZONTAL_ALIGNMENT_CENTER, cell_w, idx_fs, pal["accent"] as Color)

		if is_linked && i < n - 1:
			var a_from := Vector2(x + cell_w + 4.0 * scale_f, cy + cell_h * 0.5)
			var a_to := Vector2(x + cell_w + gap_x - 4.0 * scale_f, cy + cell_h * 0.5)
			DevTheme.draw_arrow(canvas, a_from, a_to, pal["muted"] as Color, 3.0 * scale_f, 13.0 * scale_f)


static func _cell_color(idx : int, hi_set : Dictionary, swap_set : Dictionary, ok_set : Dictionary, pal : Dictionary) -> Color:
	if swap_set.has(idx):
		return pal["accent2"] as Color
	if hi_set.has(idx):
		return pal["accent4"] as Color
	if ok_set.has(idx):
		return pal["accent3"] as Color
	return pal["surface"] as Color


static func _parse_struct_steps(raw_spec : String) -> Array[Dictionary]:
	var steps : Array[Dictionary] = []
	for raw_line : String in raw_spec.split("\n", false):
		var line : String = raw_line.strip_edges()
		if line.is_empty():
			continue
		var parts : PackedStringArray = line.split("|")
		var items_str : String = parts[0].strip_edges().trim_prefix("[").trim_suffix("]")
		var items : Array[String] = []
		for tok : String in items_str.split(",", false):
			items.append(tok.strip_edges())
		var hi_set : Dictionary = {}
		var swap_set : Dictionary = {}
		var ok_set : Dictionary = {}
		var ptrs : Dictionary = {}
		var note : String = ""

		for p_idx : int in range(1, parts.size()):
			var seg : String = parts[p_idx].strip_edges()
			if seg.begins_with("hi="):
				for s : String in seg.substr(3).split(",", false):
					if s.strip_edges().is_valid_int():
						hi_set[int(s.strip_edges())] = true
			elif seg.begins_with("swap="):
				for s : String in seg.substr(5).split(",", false):
					if s.strip_edges().is_valid_int():
						swap_set[int(s.strip_edges())] = true
			elif seg.begins_with("ok="):
				for s : String in seg.substr(3).split(",", false):
					if s.strip_edges().is_valid_int():
						ok_set[int(s.strip_edges())] = true
			elif seg.begins_with("ptr="):
				for s : String in seg.substr(4).split(",", false):
					var kv : PackedStringArray = s.strip_edges().split(":", false, 1)
					if kv.size() >= 1 && kv[0].is_valid_int():
						ptrs[int(kv[0])] = kv[1] if kv.size() > 1 else "ptr"
			else:
				note = seg
		steps.append({ "items": items, "hi": hi_set, "swap": swap_set, "ok": ok_set, "ptrs": ptrs, "note": note })
	return steps


# 3. Custom 2D Grid / Tilemap

static func _draw_custom_grid(
		canvas : CanvasItem,
		body : Rect2,
		cfg : Dictionary,
		pal : Dictionary,
		progress : float,
		scale_f : float,
		mono_font : Font,
		ui_font : Font) -> void:
	var grid_spec : String = str(cfg.get("grid_spec", "..............\n....#.........\n....#....#....\n.S..#....#..G.\n....#....#....\n....#....#....\n.........#....\n.............."))
	var solver_mode : int = int(cfg.get("grid_solver", 0))
	var lines : PackedStringArray = grid_spec.split("\n", false)
	if lines.is_empty():
		return

	var rows : int = lines.size()
	var cols : int = 1
	for l : String in lines:
		cols = maxi(cols, l.strip_edges().length())

	var walls : Dictionary = {}
	var custom_cells : Dictionary = {}
	var start := Vector2i(-1, -1)
	var goal := Vector2i(-1, -1)

	for y : int in rows:
		var row_str : String = lines[y].strip_edges()
		for x : int in row_str.length():
			var ch : String = row_str[x]
			var p := Vector2i(x, y)
			if ch == "#":
				walls[p] = true
			elif ch == "S":
				start = p
			elif ch == "G":
				goal = p
			elif ch != ".":
				custom_cells[p] = ch

	var visited_set : Dictionary = {}
	var path_set : Dictionary = {}
	var path : Array = []
	var path_count : int = 0
	var header : String = "%dx%d Grid" % [cols, rows]

	if solver_mode != 2 && start.x >= 0 && goal.x >= 0:
		var use_astar : bool = solver_mode == 0
		var res : Dictionary = _solve_grid(cols, rows, start, goal, walls, use_astar)
		var visited_order : Array = res["visited"] as Array
		path = res["path"] as Array
		var vis_count : int = int(round(float(visited_order.size()) * clampf(progress / 0.72, 0.0, 1.0)))
		path_count = int(round(float(path.size()) * clampf((progress - 0.70) / 0.26, 0.0, 1.0)))
		for i : int in vis_count:
			visited_set[visited_order[i]] = true
		for i : int in path_count:
			path_set[path[i]] = true
		header = "%s   |   Explored: %d   |   Path: %d" % ["A* Search" if use_astar else "BFS", vis_count, path.size()]

	var pad_top : float = 68.0 * scale_f
	var pad_side : float = 44.0 * scale_f
	var avail_w : float = body.size.x - pad_side * 2.0
	var avail_h : float = body.size.y - pad_top - 40.0 * scale_f
	var cell : float = minf(avail_w / float(cols), avail_h / float(rows))
	var grid_w : float = cell * float(cols)
	var grid_h : float = cell * float(rows)
	var origin := Vector2(body.position.x + (body.size.x - grid_w) * 0.5, body.position.y + pad_top + (avail_h - grid_h) * 0.5)

	var fs : int = maxi(12, int(round(20.0 * scale_f)))
	canvas.draw_string(mono_font, Vector2(origin.x, body.position.y + 42.0 * scale_f), header, HORIZONTAL_ALIGNMENT_LEFT, grid_w, fs, pal["muted"] as Color)

	var total_cells : int = cols * rows
	var reveal_limit : int = int(round(float(total_cells) * DevTheme.ease_out_cubic(progress))) if solver_mode == 2 else total_cells
	var gap : float = maxf(2.0, cell * 0.08)
	var cell_idx : int = 0

	for y : int in rows:
		for x : int in cols:
			cell_idx += 1
			var p := Vector2i(x, y)
			var crect := Rect2(origin.x + float(x) * cell + gap * 0.5, origin.y + float(y) * cell + gap * 0.5, cell - gap, cell - gap)
			var fill : Color = pal["surface"] as Color
			if cell_idx <= reveal_limit:
				if walls.has(p):
					fill = pal["border"] as Color
				elif p == start:
					fill = pal["accent3"] as Color
				elif p == goal:
					fill = pal["accent2"] as Color
				elif path_set.has(p):
					fill = pal["accent4"] as Color
				elif visited_set.has(p):
					fill = pal["accent"] as Color
					fill.a = 0.45
				elif custom_cells.has(p):
					var ch : String = str(custom_cells[p])
					fill = pal["accent"] as Color if ch == "~" else pal["accent4"] as Color
			DevTheme.draw_rounded_box(canvas, crect, fill, pal["grid"] as Color, 5.0 * scale_f, 1.0)

	if path_count >= 2:
		for i : int in path_count - 1:
			var a_c : Vector2i = path[i] as Vector2i
			var b_c : Vector2i = path[i + 1] as Vector2i
			var pa := Vector2(origin.x + (float(a_c.x) + 0.5) * cell, origin.y + (float(a_c.y) + 0.5) * cell)
			var pb := Vector2(origin.x + (float(b_c.x) + 0.5) * cell, origin.y + (float(b_c.y) + 0.5) * cell)
			canvas.draw_line(pa, pb, pal["accent4"] as Color, 5.0 * scale_f, true)


static func _solve_grid(cols : int, rows : int, start : Vector2i, goal : Vector2i, walls : Dictionary, use_astar : bool) -> Dictionary:
	var open : Array[Vector2i] = [start]
	var came_from : Dictionary = {}
	var g_score : Dictionary = { start: 0 }
	var visited : Array[Vector2i] = []
	var closed : Dictionary = {}
	var dirs : Array[Vector2i] = [Vector2i(1, 0), Vector2i(-1, 0), Vector2i(0, 1), Vector2i(0, -1)]

	while !open.is_empty():
		var best_idx : int = 0
		if use_astar:
			var best_f : int = 1000000
			for i : int in open.size():
				var n : Vector2i = open[i]
				var f : int = int(g_score.get(n, 9999)) + abs(n.x - goal.x) + abs(n.y - goal.y)
				if f < best_f:
					best_f = f
					best_idx = i
		var cur : Vector2i = open[best_idx]
		open.remove_at(best_idx)
		if closed.has(cur):
			continue
		closed[cur] = true
		visited.append(cur)
		if cur == goal:
			break
		for d : Vector2i in dirs:
			var nxt : Vector2i = cur + d
			if nxt.x < 0 || nxt.x >= cols || nxt.y < 0 || nxt.y >= rows || walls.has(nxt) || closed.has(nxt):
				continue
			var tent_g : int = int(g_score[cur]) + 1
			if !g_score.has(nxt) || tent_g < int(g_score[nxt]):
				g_score[nxt] = tent_g
				came_from[nxt] = cur
				open.append(nxt)

	var path : Array[Vector2i] = []
	var step : Vector2i = goal
	if came_from.has(goal) || start == goal:
		while step != start:
			path.push_front(step)
			if !came_from.has(step):
				break
			step = came_from[step] as Vector2i
		path.push_front(start)
	return { "visited": visited, "path": path }
