class_name DevAlgoRenderer
extends RefCounted


const DevTheme = preload("res://modules/gozen_dev/Scripts/DevTheme.gd")

const MODES : PackedStringArray = ["Node Graph / Flowchart (Recommended)", "Memory & Data Structures", "Custom 2D Grid / Tilemap"]
const GRAPH_LAYOUTS : PackedStringArray = ["Flow (Left -> Right)", "Hierarchy (Top -> Down)", "Circle"]
const STRUCT_STYLES : PackedStringArray = ["Array / Memory Cells (Recommended)", "Linked List (Arrows)", "Vertical Stack"]
const GRID_SOLVERS : PackedStringArray = ["A* Path (S -> G)", "BFS Path (S -> G)", "Static / Reveal Grid"]


static func draw(canvas : CanvasItem, rect : Rect2, cfg : Dictionary, progress : float, bg_opacity : float, mono_font : Font, ui_font : Font) -> void:
	var pal : Dictionary = DevTheme.get_palette(int(cfg.get("theme", 0)))
	var sf : float = clampf(rect.size.y / 1080.0, 0.35, 2.5)
	var body : Rect2 = DevTheme.draw_card(canvas, rect, str(cfg.get("title", "Architecture & Data Diagram")), pal, ui_font, bg_opacity, sf)
	match int(cfg.get("mode", 0)):
		1: _draw_memory_struct(canvas, body, cfg, pal, progress, sf, mono_font, ui_font)
		2: _draw_custom_grid(canvas, body, cfg, pal, progress, sf, mono_font)
		_: _draw_node_graph(canvas, body, cfg, pal, progress, sf, mono_font, ui_font)


static func _draw_node_graph(canvas : CanvasItem, body : Rect2, cfg : Dictionary, pal : Dictionary, progress : float, sf : float, mono_font : Font, ui_font : Font) -> void:
	var spec : String = str(cfg.get("graph_spec", "Input -> Physics : delta\nPhysics -> Collision : AABB\nCollision -> Render : draw\nRender -> Input : next frame"))
	var nodes : Array[String] = []
	var edges : Array[Dictionary] = []
	for raw : String in spec.split("\n", false):
		var line : String = raw.strip_edges()
		if line.is_empty(): continue
		if !line.contains("->"):
			if !(line in nodes): nodes.append(line)
			continue
		var lp : PackedStringArray = line.split(":", true, 1)
		var ep : PackedStringArray = lp[0].strip_edges().split("->", false, 1)
		if ep.size() < 2: continue
		var a : String = ep[0].strip_edges()
		var b : String = ep[1].strip_edges()
		for n : String in [a, b]:
			if !(n in nodes): nodes.append(n)
		edges.append({ "from": a, "to": b, "label": lp[1].strip_edges() if lp.size() > 1 else "" })
	if nodes.is_empty(): return

	var node_pos : Dictionary = _layout_nodes(nodes, edges, body, int(cfg.get("graph_layout", 0)), sf)
	var active_edge : int = -1
	var active_node : String = nodes[0]
	var custom : PackedStringArray = str(cfg.get("active_path", "")).split(",", false)
	if custom.size() > 0 && !custom[0].strip_edges().is_empty():
		var idx : int = clampi(int(floor(progress * float(custom.size()))), 0, custom.size() - 1)
		active_node = custom[idx].strip_edges()
		if idx > 0:
			var prev_n : String = custom[idx - 1].strip_edges()
			for i : int in edges.size():
				if str(edges[i]["from"]) == prev_n && str(edges[i]["to"]) == active_node:
					active_edge = i
					break
	elif !edges.is_empty():
		active_edge = clampi(int(floor(progress * float(edges.size()))), 0, edges.size() - 1)
		active_node = str(edges[active_edge]["to"])

	var node_w : float = clampf(190.0 * sf, 110.0 * sf, body.size.x / float(maxi(2, mini(nodes.size(), 5))) - 36.0 * sf)
	var node_h : float = 68.0 * sf
	var fs : int = maxi(12, int(round(22.0 * sf)))
	var efs : int = maxi(11, int(round(17.0 * sf)))

	for i : int in edges.size():
		var e : Dictionary = edges[i]
		var p1 : Vector2 = node_pos[e["from"]] as Vector2
		var p2 : Vector2 = node_pos[e["to"]] as Vector2
		if p1.distance_to(p2) < 1.0: continue
		var dir : Vector2 = (p2 - p1).normalized()
		var off : float = minf(node_w * 0.52, absf(node_h * 0.54 / maxf(0.15, absf(dir.y))))
		var act : bool = i == active_edge
		var col : Color = (pal["accent3"] if act else pal["muted"]) as Color
		DevTheme.draw_arrow(canvas, p1 + dir * off, p2 - dir * off, col, (4.0 if act else 2.5) * sf, 15.0 * sf)
		if !str(e["label"]).is_empty():
			canvas.draw_string(mono_font, (p1 + p2) * 0.5 + Vector2(-dir.y, dir.x) * (20.0 * sf), str(e["label"]), HORIZONTAL_ALIGNMENT_LEFT, -1.0, efs, col)

	for name_s : String in nodes:
		var act : bool = name_s == active_node
		var nrect := Rect2((node_pos[name_s] as Vector2) - Vector2(node_w, node_h) * 0.5, Vector2(node_w, node_h))
		DevTheme.draw_rounded_box(canvas, nrect, (pal["accent"] if act else pal["surface"]) as Color, (pal["accent3"] if act else pal["border"]) as Color, 14.0 * sf, (3.0 if act else 2.0) * sf)
		canvas.draw_string(ui_font, Vector2(nrect.position.x, nrect.position.y + node_h * 0.62), name_s, HORIZONTAL_ALIGNMENT_CENTER, node_w, fs, (pal["bg"] if act else pal["text"]) as Color)


static func _layout_nodes(nodes : Array[String], edges : Array[Dictionary], body : Rect2, layout : int, sf : float) -> Dictionary:
	var pos : Dictionary = {}
	var n : int = nodes.size()
	if layout == 2 || n <= 1:
		var c : Vector2 = body.position + body.size * 0.5
		for i : int in n:
			var ang : float = -PI * 0.5 + TAU * float(i) / float(maxi(1, n))
			pos[nodes[i]] = c + Vector2(cos(ang) * body.size.x * 0.34, sin(ang) * body.size.y * 0.30)
		return pos

	var depth : Dictionary = { nodes[0]: 0 }
	var q : Array[String] = [nodes[0]]
	while !q.is_empty():
		var cur : String = q.pop_front()
		for e : Dictionary in edges:
			if str(e["from"]) == cur && !depth.has(str(e["to"])):
				depth[str(e["to"])] = int(depth[cur]) + 1
				q.append(str(e["to"]))
	var layers : Dictionary = {}
	var max_lv : int = 0
	for nd : String in nodes:
		var lv : int = int(depth.get(nd, 0))
		max_lv = maxi(max_lv, lv)
		if !layers.has(lv): layers[lv] = []
		(layers[lv] as Array).append(nd)

	var area := Rect2(body.position + Vector2(140.0, 110.0) * sf, body.size - Vector2(280.0, 220.0) * sf)
	for lv : int in max_lv + 1:
		var grp : Array = layers.get(lv, []) as Array
		var u : float = 0.5 if max_lv == 0 else float(lv) / float(max_lv)
		for j : int in grp.size():
			var v : float = 0.5 if grp.size() <= 1 else float(j) / float(grp.size() - 1)
			pos[grp[j]] = area.position + Vector2(u if layout == 0 else v, v if layout == 0 else u) * area.size
	return pos


static func _draw_memory_struct(canvas : CanvasItem, body : Rect2, cfg : Dictionary, pal : Dictionary, progress : float, sf : float, mono_font : Font, ui_font : Font) -> void:
	var steps : Array[Dictionary] = _parse_struct_steps(str(cfg.get("struct_spec", "[10, 24, 38, 52, 64] | hi=0,3 | Compare head & mid\n[10, 24, 38, 52, 64] | ptr=0:L,4:R | Narrow range\n[10, 24, 38, 52, 64] | ok=2 | Found 38 at index 2")))
	if steps.is_empty(): return
	var step_idx : int = clampi(int(floor(progress * float(steps.size()))), 0, steps.size() - 1)
	var st : Dictionary = steps[step_idx]
	var items : Array[String] = st["items"] as Array[String]
	var ptrs : Dictionary = st["ptrs"] as Dictionary
	var note : String = str(st["note"])
	var hdr : String = "Step %d / %d%s" % [step_idx + 1, steps.size(), ("   -   " + note) if !note.is_empty() else ""]
	canvas.draw_string(ui_font, body.position + Vector2(48.0, 48.0) * sf, hdr, HORIZONTAL_ALIGNMENT_LEFT, body.size.x - 96.0 * sf, maxi(13, int(round(24.0 * sf))), pal["text"] as Color)
	var n : int = items.size()
	if n == 0: return

	var style_idx : int = int(cfg.get("struct_style", 0))
	var cell_fs : int = maxi(14, int(round(30.0 * sf)))
	var idx_fs : int = maxi(11, int(round(18.0 * sf)))

	if style_idx == 2:
		var cw : float = minf(380.0 * sf, body.size.x * 0.45)
		var gap : float = 12.0 * sf
		var avail_h : float = body.size.y - 140.0 * sf
		var ch : float = minf(76.0 * sf, (avail_h - gap * float(n - 1)) / float(n))
		var x : float = body.position.x + (body.size.x - cw) * 0.5
		var sy : float = body.position.y + 84.0 * sf + (avail_h - (float(n) * ch + float(n - 1) * gap)) * 0.5
		for i : int in n:
			var di : int = n - 1 - i
			var y : float = sy + float(i) * (ch + gap)
			_draw_struct_cell(canvas, Rect2(x, y, cw, ch), items[di], di, st, pal, sf, mono_font, cell_fs, 10.0)
			canvas.draw_string(mono_font, Vector2(x - 64.0 * sf, y + ch * 0.62), "[%d]" % di, HORIZONTAL_ALIGNMENT_RIGHT, 52.0 * sf, idx_fs, pal["muted"] as Color)
			if ptrs.has(di): canvas.draw_string(mono_font, Vector2(x + cw + 18.0 * sf, y + ch * 0.62), "<- " + str(ptrs[di]), HORIZONTAL_ALIGNMENT_LEFT, -1.0, idx_fs, pal["accent"] as Color)
		return

	var linked : bool = style_idx == 1
	var gx : float = (58.0 if linked else 14.0) * sf
	var cw : float = minf(150.0 * sf, (body.size.x - 112.0 * sf - gx * float(n - 1)) / float(n))
	var ch : float = minf(120.0 * sf, cw * 0.85)
	var sx : float = body.position.x + (body.size.x - (float(n) * cw + float(n - 1) * gx)) * 0.5
	var cy : float = body.position.y + (body.size.y - ch) * 0.5 + 10.0 * sf
	for i : int in n:
		var x : float = sx + float(i) * (cw + gx)
		_draw_struct_cell(canvas, Rect2(x, cy, cw, ch), items[i], i, st, pal, sf, mono_font, cell_fs, 12.0)
		canvas.draw_string(mono_font, Vector2(x, cy + ch + 28.0 * sf), "[%d]" % i, HORIZONTAL_ALIGNMENT_CENTER, cw, idx_fs, pal["muted"] as Color)
		if ptrs.has(i):
			var pt := Vector2(x + cw * 0.5, cy - 52.0 * sf)
			DevTheme.draw_arrow(canvas, pt, Vector2(pt.x, cy - 8.0 * sf), pal["accent"] as Color, 3.0 * sf, 12.0 * sf)
			canvas.draw_string(mono_font, Vector2(x, pt.y - 10.0 * sf), str(ptrs[i]), HORIZONTAL_ALIGNMENT_CENTER, cw, idx_fs, pal["accent"] as Color)
		if linked && i < n - 1:
			DevTheme.draw_arrow(canvas, Vector2(x + cw + 4.0 * sf, cy + ch * 0.5), Vector2(x + cw + gx - 4.0 * sf, cy + ch * 0.5), pal["muted"] as Color, 3.0 * sf, 13.0 * sf)


static func _draw_struct_cell(canvas : CanvasItem, r : Rect2, text : String, idx : int, st : Dictionary, pal : Dictionary, sf : float, font : Font, fs : int, rad : float) -> void:
	var col : Color = (pal["accent2"] if (st["swap"] as Dictionary).has(idx) else (pal["accent4"] if (st["hi"] as Dictionary).has(idx) else (pal["accent3"] if (st["ok"] as Dictionary).has(idx) else pal["surface"]))) as Color
	var def : bool = col == (pal["surface"] as Color)
	DevTheme.draw_rounded_box(canvas, r, col if def else Color(col, 0.24), pal["border"] as Color if def else col, rad * sf, (2.0 if def else 3.0) * sf)
	canvas.draw_string(font, Vector2(r.position.x, r.position.y + r.size.y * 0.62), text, HORIZONTAL_ALIGNMENT_CENTER, r.size.x, fs, pal["text"] as Color)


static func _parse_struct_steps(raw_spec : String) -> Array[Dictionary]:
	var steps : Array[Dictionary] = []
	for raw : String in raw_spec.split("\n", false):
		var line : String = raw.strip_edges()
		if line.is_empty(): continue
		var parts : PackedStringArray = line.split("|")
		var items : Array[String] = []
		for tok : String in parts[0].strip_edges().trim_prefix("[").trim_suffix("]").split(",", false):
			items.append(tok.strip_edges())
		var st : Dictionary = { "items": items, "hi": {}, "swap": {}, "ok": {}, "ptrs": {}, "note": "" }
		for p_idx : int in range(1, parts.size()):
			var seg : String = parts[p_idx].strip_edges()
			var matched : bool = false
			for key : String in ["hi", "swap", "ok"]:
				if seg.begins_with(key + "="):
					for s : String in seg.substr(key.length() + 1).split(",", false):
						if s.strip_edges().is_valid_int(): (st[key] as Dictionary)[int(s.strip_edges())] = true
					matched = true
					break
			if matched: continue
			if seg.begins_with("ptr="):
				for s : String in seg.substr(4).split(",", false):
					var kv : PackedStringArray = s.strip_edges().split(":", false, 1)
					if kv.size() >= 1 && kv[0].is_valid_int(): (st["ptrs"] as Dictionary)[int(kv[0])] = kv[1] if kv.size() > 1 else "ptr"
			else:
				st["note"] = seg
		steps.append(st)
	return steps


static func _draw_custom_grid(canvas : CanvasItem, body : Rect2, cfg : Dictionary, pal : Dictionary, progress : float, sf : float, mono_font : Font) -> void:
	var lines : PackedStringArray = str(cfg.get("grid_spec", "..............\n....#.........\n....#....#....\n.S..#....#..G.\n....#....#....\n....#....#....\n.........#....\n..............")).split("\n", false)
	if lines.is_empty(): return
	var rows : int = lines.size()
	var cols : int = 1
	for l : String in lines: cols = maxi(cols, l.strip_edges().length())
	var walls : Dictionary = {}
	var custom : Dictionary = {}
	var start := Vector2i(-1, -1)
	var goal := Vector2i(-1, -1)
	for y : int in rows:
		var rs : String = lines[y].strip_edges()
		for x : int in rs.length():
			var p := Vector2i(x, y)
			match rs[x]:
				"#": walls[p] = true
				"S": start = p
				"G": goal = p
				".": pass
				_: custom[p] = rs[x]

	var solver : int = int(cfg.get("grid_solver", 0))
	var visited_set : Dictionary = {}
	var path_set : Dictionary = {}
	var path : Array = []
	var path_count : int = 0
	var header : String = "%dx%d Grid" % [cols, rows]
	if solver != 2 && start.x >= 0 && goal.x >= 0:
		var res : Dictionary = _solve_grid(cols, rows, start, goal, walls, solver == 0)
		var vis_ord : Array = res["visited"] as Array
		path = res["path"] as Array
		var vis_count : int = int(round(float(vis_ord.size()) * clampf(progress / 0.72, 0.0, 1.0)))
		path_count = int(round(float(path.size()) * clampf((progress - 0.70) / 0.26, 0.0, 1.0)))
		for i : int in vis_count: visited_set[vis_ord[i]] = true
		for i : int in path_count: path_set[path[i]] = true
		header = "%s   |   Explored: %d   |   Path: %d" % ["A* Search" if solver == 0 else "BFS", vis_count, path.size()]

	var pad_top : float = 68.0 * sf
	var avail_h : float = body.size.y - pad_top - 40.0 * sf
	var cell : float = minf((body.size.x - 88.0 * sf) / float(cols), avail_h / float(rows))
	var origin := Vector2(body.position.x + (body.size.x - cell * float(cols)) * 0.5, body.position.y + pad_top + (avail_h - cell * float(rows)) * 0.5)
	canvas.draw_string(mono_font, Vector2(origin.x, body.position.y + 42.0 * sf), header, HORIZONTAL_ALIGNMENT_LEFT, cell * float(cols), maxi(12, int(round(20.0 * sf))), pal["muted"] as Color)

	var reveal_lim : int = int(round(float(cols * rows) * DevTheme.ease_out_cubic(progress))) if solver == 2 else cols * rows
	var gap : float = maxf(2.0, cell * 0.08)
	var idx : int = 0
	for y : int in rows:
		for x : int in cols:
			idx += 1
			var p := Vector2i(x, y)
			var fill : Color = pal["surface"] as Color
			if idx <= reveal_lim:
				if walls.has(p): fill = pal["border"] as Color
				elif p == start: fill = pal["accent3"] as Color
				elif p == goal: fill = pal["accent2"] as Color
				elif path_set.has(p): fill = pal["accent4"] as Color
				elif visited_set.has(p): fill = Color(pal["accent"] as Color, 0.45)
				elif custom.has(p): fill = (pal["accent"] if str(custom[p]) == "~" else pal["accent4"]) as Color
			DevTheme.draw_rounded_box(canvas, Rect2(origin.x + float(x) * cell + gap * 0.5, origin.y + float(y) * cell + gap * 0.5, cell - gap, cell - gap), fill, pal["grid"] as Color, 5.0 * sf, 1.0)
	for i : int in maxi(0, path_count - 1):
		canvas.draw_line(origin + (Vector2(path[i] as Vector2i) + Vector2(0.5, 0.5)) * cell, origin + (Vector2(path[i + 1] as Vector2i) + Vector2(0.5, 0.5)) * cell, pal["accent4"] as Color, 5.0 * sf, true)


static func _solve_grid(cols : int, rows : int, start : Vector2i, goal : Vector2i, walls : Dictionary, astar : bool) -> Dictionary:
	var open : Array[Vector2i] = [start]
	var came_from : Dictionary = {}
	var g_score : Dictionary = { start: 0 }
	var visited : Array[Vector2i] = []
	var closed : Dictionary = {}
	while !open.is_empty():
		var best_i : int = 0
		if astar:
			var best_f : int = 1000000
			for i : int in open.size():
				var f : int = int(g_score.get(open[i], 9999)) + abs(open[i].x - goal.x) + abs(open[i].y - goal.y)
				if f < best_f:
					best_f = f
					best_i = i
		var cur : Vector2i = open[best_i]
		open.remove_at(best_i)
		if closed.has(cur): continue
		closed[cur] = true
		visited.append(cur)
		if cur == goal: break
		for d : Vector2i in [Vector2i.RIGHT, Vector2i.LEFT, Vector2i.DOWN, Vector2i.UP]:
			var nxt : Vector2i = cur + d
			if nxt.x < 0 || nxt.x >= cols || nxt.y < 0 || nxt.y >= rows || walls.has(nxt) || closed.has(nxt): continue
			var tg : int = int(g_score[cur]) + 1
			if !g_score.has(nxt) || tg < int(g_score[nxt]):
				g_score[nxt] = tg
				came_from[nxt] = cur
				open.append(nxt)
	var path : Array[Vector2i] = []
	if came_from.has(goal) || start == goal:
		var s : Vector2i = goal
		while s != start && came_from.has(s):
			path.push_front(s)
			s = came_from[s] as Vector2i
		path.push_front(start)
	return { "visited": visited, "path": path }
