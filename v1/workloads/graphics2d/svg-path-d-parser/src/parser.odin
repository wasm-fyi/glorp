package main

SegKind :: enum u8 {
	MoveTo,
	LineTo,
	CubicTo,
	Close,
}

PathSeg :: struct {
	kind: SegKind,
	x0:   f64,
	y0:   f64,
	c1x:  f64,
	c1y:  f64,
	c2x:  f64,
	c2y:  f64,
	x:    f64,
	y:    f64,
}

MAX_SEGS :: 4096

PathResult :: struct {
	segs:          [MAX_SEGS]PathSeg,
	count:         int,
	subpath_count: u32,
	arc_count:     u32,
	min_x:         f64,
	min_y:         f64,
	max_x:         f64,
	max_y:         f64,
	has_bounds:    bool,
}

update_bounds :: proc "contextless" (p: ^PathResult, x, y: f64) {
	if !p.has_bounds {
		p.min_x = x
		p.max_x = x
		p.min_y = y
		p.max_y = y
		p.has_bounds = true
		return
	}
	if x < p.min_x do p.min_x = x
	if x > p.max_x do p.max_x = x
	if y < p.min_y do p.min_y = y
	if y > p.max_y do p.max_y = y
}

path_push_move :: proc "contextless" (p: ^PathResult, x, y: f64) {
	if p.count < MAX_SEGS {
		p.segs[p.count] = PathSeg{kind = .MoveTo, x0 = x, y0 = y, x = x, y = y}
		p.count += 1
	}
	p.subpath_count += 1
	update_bounds(p, x, y)
}

path_push_line :: proc "contextless" (p: ^PathResult, x0, y0, x, y: f64) {
	if p.count < MAX_SEGS {
		p.segs[p.count] = PathSeg{kind = .LineTo, x0 = x0, y0 = y0, x = x, y = y}
		p.count += 1
	}
	update_bounds(p, x0, y0)
	update_bounds(p, x, y)
}

path_push_cubic :: proc "contextless" (p: ^PathResult, x0, y0, c1x, c1y, c2x, c2y, x, y: f64) {
	if p.count < MAX_SEGS {
		p.segs[p.count] = PathSeg{
			kind = .CubicTo,
			x0   = x0,
			y0   = y0,
			c1x  = c1x,
			c1y  = c1y,
			c2x  = c2x,
			c2y  = c2y,
			x    = x,
			y    = y,
		}
		p.count += 1
	}
	update_bounds(p, x0, y0)
	update_bounds(p, c1x, c1y)
	update_bounds(p, c2x, c2y)
	update_bounds(p, x, y)
}

path_push_quad_as_cubic :: proc "contextless" (p: ^PathResult, x0, y0, qx, qy, x, y: f64) {
	// Degree elevation: C1 = P0 + 2/3 (Q - P0), C2 = P2 + 2/3 (Q - P2)
	c1x := x0 + (2.0 / 3.0) * (qx - x0)
	c1y := y0 + (2.0 / 3.0) * (qy - y0)
	c2x := x + (2.0 / 3.0) * (qx - x)
	c2y := y + (2.0 / 3.0) * (qy - y)
	path_push_cubic(p, x0, y0, c1x, c1y, c2x, c2y, x, y)
}

path_push_close :: proc "contextless" (p: ^PathResult, x0, y0, sx, sy: f64) {
	if p.count < MAX_SEGS {
		p.segs[p.count] = PathSeg{kind = .Close, x0 = x0, y0 = y0, x = sx, y = sy}
		p.count += 1
	}
}

parse_svg_path :: proc "contextless" (d: string, out: ^PathResult) -> bool {
	out.count = 0
	out.subpath_count = 0
	out.arc_count = 0
	out.has_bounds = false

	lex := lexer_init(d)
	cur_x, cur_y: f64 = 0.0, 0.0
	sub_x, sub_y: f64 = 0.0, 0.0
	last_cp_x, last_cp_y: f64 = 0.0, 0.0
	prev_cmd: u8 = 0
	cmd: u8 = 0

	for {
		skip_comma_wsp(&lex)
		if lex.pos >= len(lex.data) do break

		if new_cmd, ok := read_command(&lex); ok {
			cmd = new_cmd
		} else {
			// Implicit command repetition: after M/m, subsequent coordinate pairs are L/l
			if cmd == 'M' {
				cmd = 'L'
			} else if cmd == 'm' {
				cmd = 'l'
			} else if cmd == 0 {
				return false
			}
		}

		switch cmd {
		case 'M', 'm':
			x, ok1 := read_number(&lex)
			y, ok2 := read_number(&lex)
			if !ok1 || !ok2 do return false
			if cmd == 'm' && out.count > 0 {
				x += cur_x
				y += cur_y
			}
			cur_x = x
			cur_y = y
			sub_x = x
			sub_y = y
			path_push_move(out, cur_x, cur_y)
			prev_cmd = cmd
			// Subsequent coordinate pairs become implicit L/l
			for has_number(&lex) {
				nx, nok1 := read_number(&lex)
				ny, nok2 := read_number(&lex)
				if !nok1 || !nok2 do return false
				if cmd == 'm' {
					nx += cur_x
					ny += cur_y
				}
				path_push_line(out, cur_x, cur_y, nx, ny)
				cur_x = nx
				cur_y = ny
				prev_cmd = cmd == 'm' ? 'l' : 'L'
			}

		case 'L', 'l':
			x, ok1 := read_number(&lex)
			y, ok2 := read_number(&lex)
			if !ok1 || !ok2 do return false
			if cmd == 'l' {
				x += cur_x
				y += cur_y
			}
			path_push_line(out, cur_x, cur_y, x, y)
			cur_x = x
			cur_y = y
			prev_cmd = cmd

		case 'H', 'h':
			x, ok1 := read_number(&lex)
			if !ok1 do return false
			if cmd == 'h' do x += cur_x
			path_push_line(out, cur_x, cur_y, x, cur_y)
			cur_x = x
			prev_cmd = cmd

		case 'V', 'v':
			y, ok1 := read_number(&lex)
			if !ok1 do return false
			if cmd == 'v' do y += cur_y
			path_push_line(out, cur_x, cur_y, cur_x, y)
			cur_y = y
			prev_cmd = cmd

		case 'C', 'c':
			x1, ok1 := read_number(&lex)
			y1, ok2 := read_number(&lex)
			x2, ok3 := read_number(&lex)
			y2, ok4 := read_number(&lex)
			x, ok5 := read_number(&lex)
			y, ok6 := read_number(&lex)
			if !ok1 || !ok2 || !ok3 || !ok4 || !ok5 || !ok6 do return false
			if cmd == 'c' {
				x1 += cur_x; y1 += cur_y
				x2 += cur_x; y2 += cur_y
				x += cur_x; y += cur_y
			}
			path_push_cubic(out, cur_x, cur_y, x1, y1, x2, y2, x, y)
			last_cp_x = x2
			last_cp_y = y2
			cur_x = x
			cur_y = y
			prev_cmd = cmd

		case 'S', 's':
			x2, ok1 := read_number(&lex)
			y2, ok2 := read_number(&lex)
			x, ok3 := read_number(&lex)
			y, ok4 := read_number(&lex)
			if !ok1 || !ok2 || !ok3 || !ok4 do return false
			if cmd == 's' {
				x2 += cur_x; y2 += cur_y
				x += cur_x; y += cur_y
			}
			x1 := cur_x
			y1 := cur_y
			if prev_cmd == 'C' || prev_cmd == 'c' || prev_cmd == 'S' || prev_cmd == 's' {
				x1 = 2.0 * cur_x - last_cp_x
				y1 = 2.0 * cur_y - last_cp_y
			}
			path_push_cubic(out, cur_x, cur_y, x1, y1, x2, y2, x, y)
			last_cp_x = x2
			last_cp_y = y2
			cur_x = x
			cur_y = y
			prev_cmd = cmd

		case 'Q', 'q':
			qx, ok1 := read_number(&lex)
			qy, ok2 := read_number(&lex)
			x, ok3 := read_number(&lex)
			y, ok4 := read_number(&lex)
			if !ok1 || !ok2 || !ok3 || !ok4 do return false
			if cmd == 'q' {
				qx += cur_x; qy += cur_y
				x += cur_x; y += cur_y
			}
			path_push_quad_as_cubic(out, cur_x, cur_y, qx, qy, x, y)
			last_cp_x = qx
			last_cp_y = qy
			cur_x = x
			cur_y = y
			prev_cmd = cmd

		case 'T', 't':
			x, ok1 := read_number(&lex)
			y, ok2 := read_number(&lex)
			if !ok1 || !ok2 do return false
			if cmd == 't' {
				x += cur_x; y += cur_y
			}
			qx := cur_x
			qy := cur_y
			if prev_cmd == 'Q' || prev_cmd == 'q' || prev_cmd == 'T' || prev_cmd == 't' {
				qx = 2.0 * cur_x - last_cp_x
				qy = 2.0 * cur_y - last_cp_y
			}
			path_push_quad_as_cubic(out, cur_x, cur_y, qx, qy, x, y)
			last_cp_x = qx
			last_cp_y = qy
			cur_x = x
			cur_y = y
			prev_cmd = cmd

		case 'A', 'a':
			rx, ok1 := read_number(&lex)
			ry, ok2 := read_number(&lex)
			rot, ok3 := read_number(&lex)
			large_arc, ok4 := read_flag(&lex)
			sweep, ok5 := read_flag(&lex)
			x, ok6 := read_number(&lex)
			y, ok7 := read_number(&lex)
			if !ok1 || !ok2 || !ok3 || !ok4 || !ok5 || !ok6 || !ok7 do return false
			if cmd == 'a' {
				x += cur_x
				y += cur_y
			}
			arc_to_cubics(out, cur_x, cur_y, rx, ry, rot, large_arc, sweep, x, y)
			out.arc_count += 1
			cur_x = x
			cur_y = y
			prev_cmd = cmd

		case 'Z', 'z':
			path_push_close(out, cur_x, cur_y, sub_x, sub_y)
			cur_x = sub_x
			cur_y = sub_y
			prev_cmd = cmd

		case:
			return false
		}
	}

	return true
}

// Compute approximate total arc length and signed enclosed area across parsed path segments
measure_path :: proc "contextless" (p: ^PathResult) -> (length: f64, area: f64) {
	STEPS :: 32
	for i := 0; i < p.count; i += 1 {
		s := p.segs[i]
		switch s.kind {
		case .MoveTo:
			continue
		case .LineTo, .Close:
			dx := s.x - s.x0
			dy := s.y - s.y0
			length += m_sqrt(dx * dx + dy * dy)
			area += 0.5 * (s.x0 * s.y - s.x * s.y0)
		case .CubicTo:
			px := s.x0
			py := s.y0
			for step := 1; step <= STEPS; step += 1 {
				t := f64(step) / f64(STEPS)
				u := 1.0 - t
				u2 := u * u
				t2 := t * t
				b0 := u2 * u
				b1 := 3.0 * u2 * t
				b2 := 3.0 * u * t2
				b3 := t2 * t
				nx := b0 * s.x0 + b1 * s.c1x + b2 * s.c2x + b3 * s.x
				ny := b0 * s.y0 + b1 * s.c1y + b2 * s.c2y + b3 * s.y
				dx := nx - px
				dy := ny - py
				length += m_sqrt(dx * dx + dy * dy)
				area += 0.5 * (px * ny - nx * py)
				px = nx
				py = ny
			}
		}
	}
	return length, area
}
