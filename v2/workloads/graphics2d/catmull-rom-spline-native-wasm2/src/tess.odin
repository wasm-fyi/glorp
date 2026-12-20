package main

MAX_POLY_PTS :: 2048
MAX_SUBDIV_STACK :: 128

PolylineBuffer :: struct {
	pts:   [MAX_POLY_PTS]Vec2,
	count: u32,
}

SubdivTask :: struct {
	u0, u1: f64,
	p0, p1: Vec2,
	depth:  u32,
}

g_poly: PolylineBuffer

point_segment_dist_sq :: proc "contextless" (p, a, b: Vec2) -> f64 {
	abx := b.x - a.x
	aby := b.y - a.y
	apx := p.x - a.x
	apy := p.y - a.y
	ab_len_sq := abx * abx + aby * aby
	if ab_len_sq < 1e-18 {
		return apx * apx + apy * apy
	}
	cross := apx * aby - apy * abx
	return (cross * cross) / ab_len_sq
}

tessellate_segment :: proc "contextless" (seg: ^KnotSegment, poly: ^PolylineBuffer, tol: f64) {
	stack: [MAX_SUBDIV_STACK]SubdivTask
	top: u32 = 0

	tol_sq := tol * tol
	p_start := eval_hermite(seg, 0.0)
	p_end := eval_hermite(seg, 1.0)

	if poly.count == 0 && poly.count < MAX_POLY_PTS {
		poly.pts[0] = p_start
		poly.count = 1
	}

	stack[top] = SubdivTask{u0 = 0.0, u1 = 1.0, p0 = p_start, p1 = p_end, depth = 0}
	top += 1

	for top > 0 {
		top -= 1
		task := stack[top]
		um := 0.5 * (task.u0 + task.u1)
		uq1 := 0.25 * (3.0 * task.u0 + task.u1)
		uq3 := 0.25 * (task.u0 + 3.0 * task.u1)

		pm := eval_hermite(seg, um)
		pq1 := eval_hermite(seg, uq1)
		pq3 := eval_hermite(seg, uq3)

		d_m := point_segment_dist_sq(pm, task.p0, task.p1)
		d_q1 := point_segment_dist_sq(pq1, task.p0, task.p1)
		d_q3 := point_segment_dist_sq(pq3, task.p0, task.p1)
		max_d := d_m
		if d_q1 > max_d do max_d = d_q1
		if d_q3 > max_d do max_d = d_q3

		if max_d <= tol_sq || task.depth >= 10 || top + 2 >= MAX_SUBDIV_STACK {
			if poly.count < MAX_POLY_PTS {
				poly.pts[poly.count] = pm
				poly.count += 1
			}
			if poly.count < MAX_POLY_PTS {
				poly.pts[poly.count] = task.p1
				poly.count += 1
			}
		} else {
			// Push right first so left pops first (in-order polyline)
			stack[top] = SubdivTask{u0 = um, u1 = task.u1, p0 = pm, p1 = task.p1, depth = task.depth + 1}
			top += 1
			stack[top] = SubdivTask{u0 = task.u0, u1 = um, p0 = task.p0, p1 = pm, depth = task.depth + 1}
			top += 1
		}
	}
}

tessellate_chain :: proc "contextless" (
	pts: []Vec2,
	closed: bool,
	mode: SplineAlpha,
	tol: f64,
	poly: ^PolylineBuffer,
) {
	poly.count = 0
	n := len(pts)
	if n < 2 do return

	if closed {
		for i in 0 ..< n {
			p0 := pts[(i + n - 1) % n]
			p1 := pts[i]
			p2 := pts[(i + 1) % n]
			p3 := pts[(i + 2) % n]
			seg := build_knot_segment(p0, p1, p2, p3, mode)
			tessellate_segment(&seg, poly, tol)
		}
	} else {
		// Phantom endpoint reflection for open splines
		for i in 0 ..< (n - 1) {
			p1 := pts[i]
			p2 := pts[i + 1]
			p0 := i == 0 ? v2_sub(v2_scale(p1, 2.0), p2) : pts[i - 1]
			p3 := i + 2 >= n ? v2_sub(v2_scale(p2, 2.0), p1) : pts[i + 2]
			seg := build_knot_segment(p0, p1, p2, p3, mode)
			tessellate_segment(&seg, poly, tol)
		}
	}
}

polyline_arc_length :: proc "contextless" (poly: ^PolylineBuffer) -> f64 {
	if poly.count < 2 do return 0.0
	total := 0.0
	for i in 1 ..< poly.count {
		total += v2_dist(poly.pts[i - 1], poly.pts[i])
	}
	return total
}

polyline_signed_area :: proc "contextless" (poly: ^PolylineBuffer) -> f64 {
	if poly.count < 3 do return 0.0
	area2 := 0.0
	for i in 0 ..< poly.count {
		a := poly.pts[i]
		b := poly.pts[(i + 1) % poly.count]
		area2 += a.x * b.y - b.x * a.y
	}
	return 0.5 * area2
}

segments_intersect :: proc "contextless" (a, b, c, d: Vec2) -> bool {
	ab := v2_sub(b, a)
	cd := v2_sub(d, c)
	denom := v2_cross(ab, cd)
	if denom > -1e-12 && denom < 1e-12 do return false
	ac := v2_sub(c, a)
	t := v2_cross(ac, cd) / denom
	u := v2_cross(ac, ab) / denom
	return t > 1e-6 && t < 1.0 - 1e-6 && u > 1e-6 && u < 1.0 - 1e-6
}

count_self_intersections :: proc "contextless" (poly: ^PolylineBuffer) -> u32 {
	if poly.count < 4 do return 0
	hits: u32 = 0
	n := poly.count - 1
	for i in 0 ..< n {
		if i + 2 >= n do break
		for j in (i + 2) ..< n {
			if segments_intersect(poly.pts[i], poly.pts[i + 1], poly.pts[j], poly.pts[j + 1]) {
				hits += 1
			}
		}
	}
	return hits
}
