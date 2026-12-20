package main

MAX_POINTS :: 1024
MAX_STACK  :: 1024

Vec2 :: struct {
	x: f64,
	y: f64,
}

Range :: struct {
	start: u32,
	end:   u32,
}

Rdp_State :: struct {
	pts:         [MAX_POINTS]Vec2,
	keep:        [MAX_POINTS]bool,
	out_indices: [MAX_POINTS]u32,
	stack:       [MAX_STACK]Range,
	count:       u32,
	out_count:   u32,
}

// Perpendicular squared distance from point p to the line defined by a -> b.
perp_dist_sq :: proc "contextless" (p, a, b: Vec2) -> f64 {
	dx := b.x - a.x
	dy := b.y - a.y
	len_sq := dx*dx + dy*dy
	if len_sq <= 1e-24 {
		px := p.x - a.x
		py := p.y - a.y
		return px*px + py*py
	}
	cross := dx*(p.y - a.y) - dy*(p.x - a.x)
	return (cross * cross) / len_sq
}

// Iterative Ramer-Douglas-Peucker simplification using an explicit Range stack.
rdp_simplify :: proc "contextless" (st: ^Rdp_State, epsilon: f64) {
	n := st.count
	if n == 0 {
		st.out_count = 0
		return
	}
	if n <= 2 {
		for i: u32 = 0; i < n; i += 1 {
			st.keep[i] = true
			st.out_indices[i] = i
		}
		st.out_count = n
		return
	}

	for i: u32 = 0; i < n; i += 1 {
		st.keep[i] = false
	}
	st.keep[0] = true
	st.keep[n - 1] = true

	eps_sq := epsilon * epsilon
	sp: u32 = 0
	st.stack[sp] = Range{start = 0, end = n - 1}
	sp += 1

	for sp > 0 {
		sp -= 1
		rng := st.stack[sp]
		if rng.end <= rng.start + 1 do continue

		a := st.pts[rng.start]
		b := st.pts[rng.end]
		max_d2: f64 = -1.0
		max_idx: u32 = rng.start

		for i: u32 = rng.start + 1; i < rng.end; i += 1 {
			d2 := perp_dist_sq(st.pts[i], a, b)
			if d2 > max_d2 {
				max_d2 = d2
				max_idx = i
			}
		}

		if max_d2 > eps_sq {
			st.keep[max_idx] = true
			if sp + 2 <= MAX_STACK {
				st.stack[sp] = Range{start = rng.start, end = max_idx}
				sp += 1
				st.stack[sp] = Range{start = max_idx, end = rng.end}
				sp += 1
			}
		}
	}

	out_n: u32 = 0
	for i: u32 = 0; i < n; i += 1 {
		if st.keep[i] {
			st.out_indices[out_n] = i
			out_n += 1
		}
	}
	st.out_count = out_n
}

// Verifies every decimated span satisfies max perpendicular distance <= epsilon.
rdp_max_error_sq :: proc "contextless" (st: ^Rdp_State) -> f64 {
	worst: f64 = 0.0
	for k: u32 = 0; k + 1 < st.out_count; k += 1 {
		i0 := st.out_indices[k]
		i1 := st.out_indices[k + 1]
		a := st.pts[i0]
		b := st.pts[i1]
		for i: u32 = i0 + 1; i < i1; i += 1 {
			d2 := perp_dist_sq(st.pts[i], a, b)
			if d2 > worst do worst = d2
		}
	}
	return worst
}
