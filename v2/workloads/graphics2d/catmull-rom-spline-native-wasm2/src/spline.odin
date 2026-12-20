package main

Vec2 :: struct {
	x: f64,
	y: f64,
}

SplineAlpha :: enum u8 {
	Uniform     = 0, // alpha = 0.0
	Centripetal = 1, // alpha = 0.5
	Chordal     = 2, // alpha = 1.0
}

KnotSegment :: struct {
	p0, p1, p2, p3: Vec2,
	t0, t1, t2, t3: f64,
	// Equivalent cubic Hermite form on normalized u in [0, 1] for [p1, p2]
	h_p0, h_p1:     Vec2,
	h_m0, h_m1:     Vec2,
}

v2_add :: proc "contextless" (a, b: Vec2) -> Vec2 {
	return Vec2{a.x + b.x, a.y + b.y}
}

v2_sub :: proc "contextless" (a, b: Vec2) -> Vec2 {
	return Vec2{a.x - b.x, a.y - b.y}
}

v2_scale :: proc "contextless" (a: Vec2, s: f64) -> Vec2 {
	return Vec2{a.x * s, a.y * s}
}

v2_lerp :: proc "contextless" (a, b: Vec2, t: f64) -> Vec2 {
	return Vec2{a.x + (b.x - a.x) * t, a.y + (b.y - a.y) * t}
}

v2_dot :: proc "contextless" (a, b: Vec2) -> f64 {
	return a.x * b.x + a.y * b.y
}

v2_cross :: proc "contextless" (a, b: Vec2) -> f64 {
	return a.x * b.y - a.y * b.x
}

fsqrt_nr :: proc "contextless" (x: f64) -> f64 {
	if x <= 0.0 do return 0.0
	g := x > 1.0 ? x * 0.5 : 1.0
	for _ in 0 ..< 10 {
		g = 0.5 * (g + x / g)
	}
	return g
}

v2_dist :: proc "contextless" (a, b: Vec2) -> f64 {
	dx := b.x - a.x
	dy := b.y - a.y
	return fsqrt_nr(dx * dx + dy * dy)
}

knot_step :: proc "contextless" (a, b: Vec2, mode: SplineAlpha) -> f64 {
	switch mode {
	case .Uniform:
		return 1.0
	case .Centripetal:
		d := v2_dist(a, b)
		return d < 1e-12 ? 1e-4 : fsqrt_nr(d)
	case .Chordal:
		d := v2_dist(a, b)
		return d < 1e-12 ? 1e-4 : d
	}
	return 1.0
}

build_knot_segment :: proc "contextless" (p0, p1, p2, p3: Vec2, mode: SplineAlpha) -> KnotSegment {
	dt01 := knot_step(p0, p1, mode)
	dt12 := knot_step(p1, p2, mode)
	dt23 := knot_step(p2, p3, mode)

	t0 := 0.0
	t1 := dt01
	t2 := t1 + dt12
	t3 := t2 + dt23

	// Exact Catmull-Rom tangent formula (Cem Yuksel) converted to u in [0, 1] over [t1, t2]
	// m1 = (t2 - t1) * ((P1 - P0)/(t1 - t0) - (P2 - P0)/(t2 - t0) + (P2 - P1)/(t2 - t1))
	d10 := v2_scale(v2_sub(p1, p0), 1.0 / dt01)
	d20 := v2_scale(v2_sub(p2, p0), 1.0 / (dt01 + dt12))
	d21 := v2_scale(v2_sub(p2, p1), 1.0 / dt12)
	d31 := v2_scale(v2_sub(p3, p1), 1.0 / (dt12 + dt23))
	d32 := v2_scale(v2_sub(p3, p2), 1.0 / dt23)

	m1 := v2_scale(v2_add(v2_sub(d10, d20), d21), dt12)
	m2 := v2_scale(v2_add(v2_sub(d21, d31), d32), dt12)

	return KnotSegment{
		p0 = p0,
		p1 = p1,
		p2 = p2,
		p3 = p3,
		t0 = t0,
		t1 = t1,
		t2 = t2,
		t3 = t3,
		h_p0 = p1,
		h_p1 = p2,
		h_m0 = m1,
		h_m1 = m2,
	}
}

eval_barry_goldman :: proc "contextless" (seg: ^KnotSegment, u: f64) -> Vec2 {
	t := seg.t1 + u * (seg.t2 - seg.t1)

	a1 := v2_lerp(seg.p0, seg.p1, (t - seg.t0) / (seg.t1 - seg.t0))
	a2 := v2_lerp(seg.p1, seg.p2, (t - seg.t1) / (seg.t2 - seg.t1))
	a3 := v2_lerp(seg.p2, seg.p3, (t - seg.t2) / (seg.t3 - seg.t2))

	b1 := v2_lerp(a1, a2, (t - seg.t0) / (seg.t2 - seg.t0))
	b2 := v2_lerp(a2, a3, (t - seg.t1) / (seg.t3 - seg.t1))

	return v2_lerp(b1, b2, (t - seg.t1) / (seg.t2 - seg.t1))
}

eval_hermite :: proc "contextless" (seg: ^KnotSegment, u: f64) -> Vec2 {
	u2 := u * u
	u3 := u2 * u
	h00 := 2.0 * u3 - 3.0 * u2 + 1.0
	h10 := u3 - 2.0 * u2 + u
	h01 := -2.0 * u3 + 3.0 * u2
	h11 := u3 - u2

	return Vec2{
		h00 * seg.h_p0.x + h10 * seg.h_m0.x + h01 * seg.h_p1.x + h11 * seg.h_m1.x,
		h00 * seg.h_p0.y + h10 * seg.h_m0.y + h01 * seg.h_p1.y + h11 * seg.h_m1.y,
	}
}

eval_hermite_deriv :: proc "contextless" (seg: ^KnotSegment, u: f64) -> Vec2 {
	u2 := u * u
	dh00 := 6.0 * u2 - 6.0 * u
	dh10 := 3.0 * u2 - 4.0 * u + 1.0
	dh01 := -6.0 * u2 + 6.0 * u
	dh11 := 3.0 * u2 - 2.0 * u

	return Vec2{
		dh00 * seg.h_p0.x + dh10 * seg.h_m0.x + dh01 * seg.h_p1.x + dh11 * seg.h_m1.x,
		dh00 * seg.h_p0.y + dh10 * seg.h_m0.y + dh01 * seg.h_p1.y + dh11 * seg.h_m1.y,
	}
}
