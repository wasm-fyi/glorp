package main

MAX_VERTS :: 32768
MAX_SEGS  :: 32768
HASH_CAP  :: 65536 // power of two

Contour_Vert :: struct {
	x: f64,
	y: f64,
}

Contour_Seg :: struct {
	v0: u32,
	v1: u32,
}

Edge_Slot :: struct {
	key: u64,
	val: u32,
	used: bool,
}

Contour_Stats :: struct {
	vert_count:      u32,
	seg_count:       u32,
	closed_loops:    u32,
	open_polylines:  u32,
	saddle_cells:    u32,
	total_arc_len_q: u64,
	total_area_q:    u64,
}

Marching_State :: struct {
	field:      [MAX_GRID * MAX_GRID]f64,
	verts:      [MAX_VERTS]Contour_Vert,
	segs:       [MAX_SEGS]Contour_Seg,
	table:      [HASH_CAP]Edge_Slot,
	adj0:       [MAX_VERTS]i32,
	adj1:       [MAX_VERTS]i32,
	deg:        [MAX_VERTS]u8,
	visited:    [MAX_SEGS]u8,
	vert_count: u32,
	seg_count:  u32,
}

hash_edge_key :: proc "contextless" (key: u64) -> u32 {
	x := key
	x ~= x >> 33
	x *= 0xff51afd7ed558ccd
	x ~= x >> 33
	x *= 0xc4ceb9fe1a85ec53
	x ~= x >> 33
	return u32(x) & (HASH_CAP - 1)
}

sqrt_approx :: proc "contextless" (x: f64) -> f64 {
	if x <= 0.0 do return 0.0
	g := x > 1.0 ? x * 0.5 : 1.0
	for i := 0; i < 14; i += 1 {
		g = 0.5 * (g + x / g)
	}
	return g
}

abs_f64 :: proc "contextless" (x: f64) -> f64 {
	return x < 0.0 ? -x : x
}

get_or_insert_edge_vertex :: proc "contextless" (
	ms: ^Marching_State,
	ex: u32, ey: u32, dir: u32,
	x0: f64, y0: f64, v0: f64,
	x1: f64, y1: f64, v1: f64,
	iso: f64,
) -> u32 {
	key := (u64(ex) << 32) | (u64(ey) << 2) | u64(dir)
	slot := hash_edge_key(key)
	for probe := 0; probe < HASH_CAP; probe += 1 {
		idx := (slot + u32(probe)) & (HASH_CAP - 1)
		if !ms.table[idx].used {
			t: f64 = 0.5
			dv := v1 - v0
			if abs_f64(dv) > 1e-12 {
				t = (iso - v0) / dv
				if t < 0.0 do t = 0.0
				if t > 1.0 do t = 1.0
			}
			vid := ms.vert_count
			if vid < MAX_VERTS {
				ms.verts[vid] = Contour_Vert{
					x = x0 + t * (x1 - x0),
					y = y0 + t * (y1 - y0),
				}
				ms.adj0[vid] = -1
				ms.adj1[vid] = -1
				ms.deg[vid] = 0
				ms.vert_count += 1
			}
			ms.table[idx] = Edge_Slot{key = key, val = vid, used = true}
			return vid
		}
		if ms.table[idx].key == key {
			return ms.table[idx].val
		}
	}
	return 0
}

emit_segment :: proc "contextless" (ms: ^Marching_State, a: u32, b: u32) {
	if a == b || ms.seg_count >= MAX_SEGS do return
	sid := ms.seg_count
	ms.segs[sid] = Contour_Seg{v0 = a, v1 = b}
	ms.visited[sid] = 0
	ms.seg_count += 1

	if ms.adj0[a] < 0 {
		ms.adj0[a] = i32(sid)
	} else if ms.adj1[a] < 0 {
		ms.adj1[a] = i32(sid)
	}
	ms.deg[a] += 1

	if ms.adj0[b] < 0 {
		ms.adj0[b] = i32(sid)
	} else if ms.adj1[b] < 0 {
		ms.adj1[b] = i32(sid)
	}
	ms.deg[b] += 1
}

// Asymptotic saddle-point decider for bilinear cell (v00, v10, v11, v01)
saddle_is_connected_positive :: proc "contextless" (v00: f64, v10: f64, v11: f64, v01: f64, iso: f64) -> bool {
	denom := (v00 + v11) - (v01 + v10)
	f_center: f64
	if abs_f64(denom) > 1e-12 {
		f_center = (v00 * v11 - v01 * v10) / denom
	} else {
		f_center = 0.25 * (v00 + v10 + v11 + v01)
	}
	return f_center >= iso
}

extract_contours :: proc "contextless" (ms: ^Marching_State, w: int, h: int, iso: f64) -> Contour_Stats {
	ms.vert_count = 0
	ms.seg_count = 0
	for i := 0; i < HASH_CAP; i += 1 {
		ms.table[i].used = false
	}

	saddle_cells: u32 = 0

	// Cell corners:
	//   v01 (x, y+1) --- top (dir=0 at x, y+1) --- v11 (x+1, y+1)
	//        |                                         |
	//   left (dir=1 at x, y)                    right (dir=1 at x+1, y)
	//        |                                         |
	//   v00 (x, y)   --- bot (dir=0 at x, y)   --- v10 (x+1, y)
	// Bits: bit0 = v00 >= iso, bit1 = v10 >= iso, bit2 = v11 >= iso, bit3 = v01 >= iso
	for y := 0; y < h - 1; y += 1 {
		for x := 0; x < w - 1; x += 1 {
			v00 := ms.field[y * w + x]
			v10 := ms.field[y * w + (x + 1)]
			v11 := ms.field[(y + 1) * w + (x + 1)]
			v01 := ms.field[(y + 1) * w + x]

			mask: u32 = 0
			if v00 >= iso do mask |= 1
			if v10 >= iso do mask |= 2
			if v11 >= iso do mask |= 4
			if v01 >= iso do mask |= 8

			if mask == 0 || mask == 15 do continue

			fx := f64(x)
			fy := f64(y)
			ux := u32(x)
			uy := u32(y)

			// Lazily allocate only edges touched by this cell's mask
			e_bot:   u32 = 0
			e_right: u32 = 0
			e_top:   u32 = 0
			e_left:  u32 = 0

			need_bot   := ((mask & 1) != ((mask >> 1) & 1))
			need_right := (((mask >> 1) & 1) != ((mask >> 2) & 1))
			need_top   := (((mask >> 2) & 1) != ((mask >> 3) & 1))
			need_left  := (((mask >> 3) & 1) != (mask & 1))

			if need_bot {
				e_bot = get_or_insert_edge_vertex(ms, ux, uy, 0, fx, fy, v00, fx + 1.0, fy, v10, iso)
			}
			if need_right {
				e_right = get_or_insert_edge_vertex(ms, ux + 1, uy, 1, fx + 1.0, fy, v10, fx + 1.0, fy + 1.0, v11, iso)
			}
			if need_top {
				e_top = get_or_insert_edge_vertex(ms, ux, uy + 1, 0, fx, fy + 1.0, v01, fx + 1.0, fy + 1.0, v11, iso)
			}
			if need_left {
				e_left = get_or_insert_edge_vertex(ms, ux, uy, 1, fx, fy, v00, fx, fy + 1.0, v01, iso)
			}

			switch mask {
			case 1, 14:
				emit_segment(ms, e_left, e_bot)
			case 2, 13:
				emit_segment(ms, e_bot, e_right)
			case 3, 12:
				emit_segment(ms, e_left, e_right)
			case 4, 11:
				emit_segment(ms, e_right, e_top)
			case 5:
				saddle_cells += 1
				if saddle_is_connected_positive(v00, v10, v11, v01, iso) {
					emit_segment(ms, e_left, e_top)
					emit_segment(ms, e_bot, e_right)
				} else {
					emit_segment(ms, e_left, e_bot)
					emit_segment(ms, e_right, e_top)
				}
			case 6, 9:
				emit_segment(ms, e_bot, e_top)
			case 7, 8:
				emit_segment(ms, e_left, e_top)
			case 10:
				saddle_cells += 1
				if saddle_is_connected_positive(v00, v10, v11, v01, iso) {
					emit_segment(ms, e_left, e_bot)
					emit_segment(ms, e_right, e_top)
				} else {
					emit_segment(ms, e_left, e_top)
					emit_segment(ms, e_bot, e_right)
				}
			}
		}
	}

	// Stitch segments into closed loops & open polylines
	closed_loops: u32 = 0
	open_polylines: u32 = 0
	total_arc_len: f64 = 0.0
	total_area: f64 = 0.0

	// First pass: trace open polylines starting at degree-1 vertices
	for v: u32 = 0; v < ms.vert_count; v += 1 {
		if ms.deg[v] != 1 do continue
		s0 := ms.adj0[v]
		if s0 < 0 || ms.visited[s0] != 0 do continue

		open_polylines += 1
		cur_v := v
		cur_s := s0
		for cur_s >= 0 && ms.visited[cur_s] == 0 {
			ms.visited[cur_s] = 1
			seg := ms.segs[cur_s]
			next_v := seg.v0 == cur_v ? seg.v1 : seg.v0
			p0 := ms.verts[cur_v]
			p1 := ms.verts[next_v]
			dx := p1.x - p0.x
			dy := p1.y - p0.y
			total_arc_len += sqrt_approx(dx * dx + dy * dy)

			// Advance to next unvisited incident segment at next_v
			a0 := ms.adj0[next_v]
			a1 := ms.adj1[next_v]
			nxt: i32 = -1
			if a0 >= 0 && ms.visited[a0] == 0 {
				nxt = a0
			} else if a1 >= 0 && ms.visited[a1] == 0 {
				nxt = a1
			}
			cur_v = next_v
			cur_s = nxt
		}
	}

	// Second pass: trace remaining unvisited segments as closed isoline loops
	for s: u32 = 0; s < ms.seg_count; s += 1 {
		if ms.visited[s] != 0 do continue
		closed_loops += 1
		start_v := ms.segs[s].v0
		cur_v := start_v
		cur_s := i32(s)
		loop_area2: f64 = 0.0

		for cur_s >= 0 && ms.visited[cur_s] == 0 {
			ms.visited[cur_s] = 1
			seg := ms.segs[cur_s]
			next_v := seg.v0 == cur_v ? seg.v1 : seg.v0
			p0 := ms.verts[cur_v]
			p1 := ms.verts[next_v]
			dx := p1.x - p0.x
			dy := p1.y - p0.y
			total_arc_len += sqrt_approx(dx * dx + dy * dy)
			loop_area2 += p0.x * p1.y - p0.y * p1.x

			a0 := ms.adj0[next_v]
			a1 := ms.adj1[next_v]
			nxt: i32 = -1
			if a0 >= 0 && ms.visited[a0] == 0 {
				nxt = a0
			} else if a1 >= 0 && ms.visited[a1] == 0 {
				nxt = a1
			}
			cur_v = next_v
			cur_s = nxt
		}
		total_area += 0.5 * abs_f64(loop_area2)
	}

	return Contour_Stats{
		vert_count      = ms.vert_count,
		seg_count       = ms.seg_count,
		closed_loops    = closed_loops,
		open_polylines  = open_polylines,
		saddle_cells    = saddle_cells,
		total_arc_len_q = u64(total_arc_len * 10000.0 + 0.5),
		total_area_q    = u64(total_area * 10000.0 + 0.5),
	}
}
