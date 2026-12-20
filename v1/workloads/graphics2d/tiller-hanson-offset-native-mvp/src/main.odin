package main

import "core:math"

fnv1a_u64 :: #force_inline proc "contextless" (h, v: u64) -> u64 {
	x := h ~ v
	return x * 1099511628211
}

quantize_f64 :: #force_inline proc "contextless" (v: f64) -> u64 {
	scaled := math.round(v * 1024.0)
	return u64(i64(scaled))
}

@(export)
benchmark :: proc "c" () -> u64 {
	curves := [6]CubicBezier{
		// 1. S-curve with inflection point
		{Vec2{0, 0}, Vec2{40, 120}, Vec2{80, -120}, Vec2{120, 0}},
		// 2. Tight hairpin generating cusp at large positive/negative offset
		{Vec2{0, 0}, Vec2{95, 110}, Vec2{15, 110}, Vec2{110, 0}},
		// 3. Asymmetric glyph bowl
		{Vec2{10, 20}, Vec2{10, 140}, Vec2{130, 150}, Vec2{120, 45}},
		// 4. Loop-inducing high-curvature arc
		{Vec2{0, 0}, Vec2{180, 90}, Vec2{-60, 90}, Vec2{120, 0}},
		// 5. Degenerate coincident start handle (p0 == p1)
		{Vec2{20, 30}, Vec2{20, 30}, Vec2{90, 130}, Vec2{160, 40}},
		// 6. Gentle Bezier arch
		{Vec2{-50, 10}, Vec2{-10, 90}, Vec2{70, 85}, Vec2{110, -15}},
	}

	offsets := [4]f64{6.5, -6.5, 16.0, -16.0}

	res: OffsetResult
	h: u64 = 14695981039346656037

	for ci := 0; ci < len(curves); ci += 1 {
		for oi := 0; oi < len(offsets); oi += 1 {
			offset_cubic_adaptive(curves[ci], offsets[oi], 0.25, 6, &res)
			h = fnv1a_u64(h, u64(res.count))
			h = fnv1a_u64(h, u64(res.subdivs))
			h = fnv1a_u64(h, u64(res.cusp_trims))

			total_arc := 0.0
			for si := 0; si < res.count; si += 1 {
				seg := res.segs[si]
				total_arc += cubic_arc_length(seg)
				h = fnv1a_u64(h, quantize_f64(seg.p0.x))
				h = fnv1a_u64(h, quantize_f64(seg.p0.y))
				h = fnv1a_u64(h, quantize_f64(seg.p3.x))
				h = fnv1a_u64(h, quantize_f64(seg.p3.y))
			}
			h = fnv1a_u64(h, quantize_f64(total_arc))
		}
	}
	return h
}
