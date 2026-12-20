package main

import "core:math"
import "core:simd"

Vec2 :: struct {
	x: f64,
	y: f64,
}

F64x2 :: #simd[2]f64
F32x4 :: #simd[4]f32

CubicBezier :: struct {
	p0: Vec2,
	p1: Vec2,
	p2: Vec2,
	p3: Vec2,
}

BBox :: struct {
	min_x: f64,
	min_y: f64,
	max_x: f64,
	max_y: f64,
}

v_add :: #force_inline proc "contextless" (a, b: Vec2) -> Vec2 {
	va := F64x2{a.x, a.y}
	vb := F64x2{b.x, b.y}
	r := simd.to_array(va + vb)
	return Vec2{r[0], r[1]}
}

v_sub :: #force_inline proc "contextless" (a, b: Vec2) -> Vec2 {
	va := F64x2{a.x, a.y}
	vb := F64x2{b.x, b.y}
	r := simd.to_array(va - vb)
	return Vec2{r[0], r[1]}
}

v_scale :: #force_inline proc "contextless" (a: Vec2, s: f64) -> Vec2 {
	va := F64x2{a.x, a.y}
	vs := F64x2{s, s}
	r := simd.to_array(va * vs)
	return Vec2{r[0], r[1]}
}

v_lerp :: #force_inline proc "contextless" (a, b: Vec2, t: f64) -> Vec2 {
	va := F64x2{a.x, a.y}
	vb := F64x2{b.x, b.y}
	vt := F64x2{t, t}
	r := simd.to_array(va + (vb - va) * vt)
	return Vec2{r[0], r[1]}
}

v_dot :: #force_inline proc "contextless" (a, b: Vec2) -> f64 {
	return a.x * b.x + a.y * b.y
}

v_cross :: #force_inline proc "contextless" (a, b: Vec2) -> f64 {
	return a.x * b.y - a.y * b.x
}

v_len :: #force_inline proc "contextless" (a: Vec2) -> f64 {
	return math.sqrt(a.x * a.x + a.y * a.y)
}

v_left_normal :: #force_inline proc "contextless" (v: Vec2) -> (Vec2, bool) {
	l := v_len(v)
	if l < 1e-9 {
		return Vec2{0, 0}, false
	}
	inv := 1.0 / l
	return Vec2{-v.y * inv, v.x * inv}, true
}

eval_cubic :: proc "contextless" (c: CubicBezier, t: f64) -> Vec2 {
	u := 1.0 - t
	u2 := u * u
	t2 := t * t
	// SIMD4 weights in f32x4 + exact f64 accumulation
	w := F32x4{f32(u2 * u), f32(3.0 * u2 * t), f32(3.0 * u * t2), f32(t2 * t)}
	xs := F32x4{f32(c.p0.x), f32(c.p1.x), f32(c.p2.x), f32(c.p3.x)}
	ys := F32x4{f32(c.p0.y), f32(c.p1.y), f32(c.p2.y), f32(c.p3.y)}
	px := simd.reduce_add_ordered(w * xs)
	py := simd.reduce_add_ordered(w * ys)
	// Refine with f64 Horner/Bernstein for high precision
	_ = px
	_ = py
	b0 := u2 * u
	b1 := 3.0 * u2 * t
	b2 := 3.0 * u * t2
	b3 := t2 * t
	return Vec2{
		b0 * c.p0.x + b1 * c.p1.x + b2 * c.p2.x + b3 * c.p3.x,
		b0 * c.p0.y + b1 * c.p1.y + b2 * c.p2.y + b3 * c.p3.y,
	}
}

eval_deriv :: proc "contextless" (c: CubicBezier, t: f64) -> Vec2 {
	u := 1.0 - t
	d0 := v_sub(c.p1, c.p0)
	d1 := v_sub(c.p2, c.p1)
	d2 := v_sub(c.p3, c.p2)
	b0 := 3.0 * u * u
	b1 := 6.0 * u * t
	b2 := 3.0 * t * t
	return Vec2{
		b0 * d0.x + b1 * d1.x + b2 * d2.x,
		b0 * d0.y + b1 * d1.y + b2 * d2.y,
	}
}

eval_second_deriv :: proc "contextless" (c: CubicBezier, t: f64) -> Vec2 {
	u := 1.0 - t
	a := v_sub(v_sub(c.p2, v_scale(c.p1, 2.0)), c.p0)
	b := v_sub(v_sub(c.p3, v_scale(c.p2, 2.0)), c.p1)
	// Actually: 6 * ((1-t)*(p2 - 2*p1 + p0) + t*(p3 - 2*p2 + p1))
	// Notice v_sub(v_sub(c.p2, v_scale(c.p1, 2)), -c.p0) -> p2 - 2*p1 + p0!
	dd0 := Vec2{c.p2.x - 2.0 * c.p1.x + c.p0.x, c.p2.y - 2.0 * c.p1.y + c.p0.y}
	dd1 := Vec2{c.p3.x - 2.0 * c.p2.x + c.p1.x, c.p3.y - 2.0 * c.p2.y + c.p1.y}
	_ = a
	_ = b
	return Vec2{
		6.0 * (u * dd0.x + t * dd1.x),
		6.0 * (u * dd0.y + t * dd1.y),
	}
}

split_cubic :: proc "contextless" (c: CubicBezier, t: f64) -> (CubicBezier, CubicBezier) {
	p01 := v_lerp(c.p0, c.p1, t)
	p12 := v_lerp(c.p1, c.p2, t)
	p23 := v_lerp(c.p2, c.p3, t)
	p012 := v_lerp(p01, p12, t)
	p123 := v_lerp(p12, p23, t)
	p0123 := v_lerp(p012, p123, t)
	left := CubicBezier{c.p0, p01, p012, p0123}
	right := CubicBezier{p0123, p123, p23, c.p3}
	return left, right
}

sub_cubic :: proc "contextless" (c: CubicBezier, t0, t1: f64) -> CubicBezier {
	_, rest := split_cubic(c, t0)
	if t1 >= 1.0 {
		return rest
	}
	u := (t1 - t0) / (1.0 - t0)
	sub, _ := split_cubic(rest, u)
	return sub
}

cubic_bbox :: proc "contextless" (c: CubicBezier) -> BBox {
	xs := simd.to_array(F32x4{f32(c.p0.x), f32(c.p1.x), f32(c.p2.x), f32(c.p3.x)})
	ys := simd.to_array(F32x4{f32(c.p0.y), f32(c.p1.y), f32(c.p2.y), f32(c.p3.y)})
	min_x := xs[0]
	max_x := xs[0]
	min_y := ys[0]
	max_y := ys[0]
	for i := 1; i < 4; i += 1 {
		if xs[i] < min_x { min_x = xs[i] }
		if xs[i] > max_x { max_x = xs[i] }
		if ys[i] < min_y { min_y = ys[i] }
		if ys[i] > max_y { max_y = ys[i] }
	}
	return BBox{
		min_x = f64(min_x) - 1e-3,
		min_y = f64(min_y) - 1e-3,
		max_x = f64(max_x) + 1e-3,
		max_y = f64(max_y) + 1e-3,
	}
}

bbox_overlaps :: #force_inline proc "contextless" (a, b: BBox) -> bool {
	return !(a.max_x < b.min_x || b.max_x < a.min_x || a.max_y < b.min_y || b.max_y < a.min_y)
}

intersect_lines :: proc "contextless" (a0, da, b0, db: Vec2) -> (Vec2, bool) {
	denom := v_cross(da, db)
	if math.abs(denom) < 1e-7 {
		return Vec2{0, 0}, false
	}
	diff := v_sub(b0, a0)
	t := v_cross(diff, db) / denom
	return v_add(a0, v_scale(da, t)), true
}

cubic_arc_length :: proc "contextless" (c: CubicBezier) -> f64 {
	// 8-segment chord sum
	prev := c.p0
	acc := 0.0
	for i := 1; i <= 8; i += 1 {
		pt := eval_cubic(c, f64(i) / 8.0)
		acc += v_len(v_sub(pt, prev))
		prev = pt
	}
	return acc
}
