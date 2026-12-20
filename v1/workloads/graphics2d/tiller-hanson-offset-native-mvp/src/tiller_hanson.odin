package main

import "core:math"

MAX_QUEUE_ITEMS :: 256
MAX_OUT_SEGS :: 256

QueueItem :: struct {
	seg:   CubicBezier,
	depth: int,
}

OffsetResult :: struct {
	segs:       [MAX_OUT_SEGS]CubicBezier,
	count:      int,
	subdivs:    int,
	cusp_trims: int,
}

// Compute robust endpoint/edge normals for a cubic control polygon
compute_leg_normals :: proc "contextless" (c: CubicBezier) -> (n0, n1, n2: Vec2, ok: bool) {
	e0 := v_sub(c.p1, c.p0)
	e1 := v_sub(c.p2, c.p1)
	e2 := v_sub(c.p3, c.p2)

	ok0, ok1, ok2: bool
	n0, ok0 = v_left_normal(e0)
	n1, ok1 = v_left_normal(e1)
	n2, ok2 = v_left_normal(e2)

	if !ok0 && !ok1 && !ok2 {
		chord := v_sub(c.p3, c.p0)
		nc, okc := v_left_normal(chord)
		if !okc {
			return Vec2{}, Vec2{}, Vec2{}, false
		}
		return nc, nc, nc, true
	}
	if !ok0 {
		n0 = ok1 ? n1 : n2
	}
	if !ok2 {
		n2 = ok1 ? n1 : n0
	}
	if !ok1 {
		avg := v_add(n0, n2)
		navg, oka := v_left_normal(Vec2{avg.y, -avg.x})
		// Wait: avg is already a normal direction; normalize directly:
		l := v_len(avg)
		if l > 1e-9 {
			n1 = v_scale(avg, 1.0 / l)
		} else {
			n1 = n0
		}
		_ = navg
		_ = oka
	}
	return n0, n1, n2, true
}

// Tiller-Hanson (1984) control-polygon offset approximation
tiller_hanson_candidate :: proc "contextless" (c: CubicBezier, d: f64) -> (CubicBezier, bool) {
	n0, n1, n2, ok := compute_leg_normals(c)
	if !ok {
		return CubicBezier{}, false
	}

	p0s := v_add(c.p0, v_scale(n0, d))
	p1a := v_add(c.p1, v_scale(n0, d))
	p1b := v_add(c.p1, v_scale(n1, d))
	p2a := v_add(c.p2, v_scale(n1, d))
	p2b := v_add(c.p2, v_scale(n2, d))
	p3s := v_add(c.p3, v_scale(n2, d))

	e0 := v_sub(c.p1, c.p0)
	e1 := v_sub(c.p2, c.p1)
	e2 := v_sub(c.p3, c.p2)
	if v_len(e0) < 1e-7 { e0 = e1 }
	if v_len(e2) < 1e-7 { e2 = e1 }

	q1, ok1 := intersect_lines(p0s, e0, p1b, e1)
	if !ok1 {
		q1 = v_scale(v_add(p1a, p1b), 0.5)
	}
	q2, ok2 := intersect_lines(p1b, e1, p3s, e2)
	if !ok2 {
		q2 = v_scale(v_add(p2a, p2b), 0.5)
	}

	// Guard against extreme miter blowup on near-180-degree turns
	max_miter := math.abs(d) * 4.5 + 1.0
	if v_len(v_sub(q1, c.p1)) > max_miter {
		q1 = v_scale(v_add(p1a, p1b), 0.5)
	}
	if v_len(v_sub(q2, c.p2)) > max_miter {
		q2 = v_scale(v_add(p2a, p2b), 0.5)
	}

	return CubicBezier{p0s, q1, q2, p3s}, true
}

// Check offset flatness error and curvature cusp criterion across t = 0.25, 0.5, 0.75
needs_subdivision :: proc "contextless" (orig, off: CubicBezier, d, tol: f64) -> bool {
	ts := [3]f64{0.25, 0.5, 0.75}
	for t in ts {
		pt := eval_cubic(orig, t)
		qt := eval_cubic(off, t)
		dp := eval_deriv(orig, t)
		ddp := eval_second_deriv(orig, t)

		speed := v_len(dp)
		if speed < 1e-6 {
			return true
		}
		n, _ := v_left_normal(dp)
		expected := v_add(pt, v_scale(n, d))
		err := v_len(v_sub(qt, expected))
		if err > tol {
			return true
		}
		// Curvature kappa = cross(dp, ddp) / |dp|^3; cusp occurs near kappa * d == -1
		kappa := v_cross(dp, ddp) / (speed * speed * speed)
		if kappa * d <= -0.88 {
			// Still subdivide down to min depth so cusp is localized tightly
			return true
		}
	}
	// Check total control polygon turn angle
	d0 := v_sub(orig.p1, orig.p0)
	d1 := v_sub(orig.p2, orig.p1)
	d2 := v_sub(orig.p3, orig.p2)
	if v_len(d0) > 1e-6 && v_len(d1) > 1e-6 {
		cos01 := v_dot(d0, d1) / (v_len(d0) * v_len(d1))
		if cos01 < 0.7 { return true }
	}
	if v_len(d1) > 1e-6 && v_len(d2) > 1e-6 {
		cos12 := v_dot(d1, d2) / (v_len(d1) * v_len(d2))
		if cos12 < 0.7 { return true }
	}
	return false
}

// Segment-segment intersection helper for Bezier intersection search
seg_intersect :: proc "contextless" (a0, a1, b0, b1: Vec2) -> (ta, tb: f64, hit: bool) {
	da := v_sub(a1, a0)
	db := v_sub(b1, b0)
	denom := v_cross(da, db)
	if math.abs(denom) < 1e-9 {
		return 0, 0, false
	}
	diff := v_sub(b0, a0)
	ta = v_cross(diff, db) / denom
	tb = v_cross(diff, da) / denom
	if ta >= 0.0 && ta <= 1.0 && tb >= 0.0 && tb <= 1.0 {
		return ta, tb, true
	}
	return 0, 0, false
}

// Approximate intersection of two cubic Beziers (excluding shared endpoint t_a~1, t_b~0 for adjacent)
find_cubic_intersection :: proc "contextless" (a, b: CubicBezier, adjacent: bool) -> (ta, tb: f64, found: bool) {
	if !bbox_overlaps(cubic_bbox(a), cubic_bbox(b)) {
		return 0, 0, false
	}
	STEPS :: 8
	for i := 0; i < STEPS; i += 1 {
		ta0 := f64(i) / f64(STEPS)
		ta1 := f64(i + 1) / f64(STEPS)
		pa0 := eval_cubic(a, ta0)
		pa1 := eval_cubic(a, ta1)
		for j := 0; j < STEPS; j += 1 {
			tb0 := f64(j) / f64(STEPS)
			tb1 := f64(j + 1) / f64(STEPS)
			if adjacent && i == STEPS - 1 && j == 0 {
				continue
			}
			pb0 := eval_cubic(b, tb0)
			pb1 := eval_cubic(b, tb1)
			u, v, hit := seg_intersect(pa0, pa1, pb0, pb1)
			if hit {
				ra := ta0 + u * (ta1 - ta0)
				rb := tb0 + v * (tb1 - tb0)
				if adjacent && ra > 0.96 && rb < 0.04 {
					continue
				}
				return ra, rb, true
			}
		}
	}
	return 0, 0, false
}

// Adaptive Tiller-Hanson offset with bounded subdivision queue + cusp self-intersection trim
offset_cubic_adaptive :: proc "contextless" (c: CubicBezier, d, tol: f64, max_depth: int, res: ^OffsetResult) {
	res.count = 0
	res.subdivs = 0
	res.cusp_trims = 0

	queue: [MAX_QUEUE_ITEMS]QueueItem
	q_head := 0
	q_tail := 0

	queue[q_tail] = QueueItem{seg = c, depth = 0}
	q_tail += 1

	// Process LIFO stack/queue in-order via stack so output segments stay ordered from t=0 to t=1
	for q_tail > q_head {
		q_tail -= 1
		item := queue[q_tail]

		cand, ok := tiller_hanson_candidate(item.seg, d)
		if !ok {
			continue
		}
		if item.depth < max_depth && needs_subdivision(item.seg, cand, d, tol) && (q_tail + 2 <= MAX_QUEUE_ITEMS) {
			left, right := split_cubic(item.seg, 0.5)
			// Push right first so left is popped first (preserving monotonic t order)
			queue[q_tail] = QueueItem{seg = right, depth = item.depth + 1}
			q_tail += 1
			queue[q_tail] = QueueItem{seg = left, depth = item.depth + 1}
			q_tail += 1
			res.subdivs += 1
		} else {
			if res.count < MAX_OUT_SEGS {
				res.segs[res.count] = cand
				res.count += 1
			}
		}
	}

	// Trim cusp self-intersections among nearby offset segments
	i := 0
	for i < res.count {
		trimmed := false
		max_j := i + 6
		if max_j >= res.count {
			max_j = res.count - 1
		}
		for j := i + 1; j <= max_j; j += 1 {
			ta, tb, hit := find_cubic_intersection(res.segs[i], res.segs[j], j == i + 1)
			if hit {
				// Trim seg[i] at [0, ta] and seg[j] at [tb, 1], excising i+1..j-1
				left_trim, _ := split_cubic(res.segs[i], ta)
				_, right_trim := split_cubic(res.segs[j], tb)
				res.segs[i] = left_trim
				res.segs[j] = right_trim
				drop := j - i - 1
				if drop > 0 {
					for k := j; k < res.count; k += 1 {
						res.segs[k - drop] = res.segs[k]
					}
					res.count -= drop
				}
				res.cusp_trims += 1
				trimmed = true
				break
			}
		}
		if !trimmed {
			i += 1
		} else {
			i += 1
		}
	}
}
