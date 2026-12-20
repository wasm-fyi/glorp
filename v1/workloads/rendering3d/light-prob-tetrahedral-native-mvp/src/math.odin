package main

import "core:simd"

Vec3 :: [3]f32
Vec3d :: [3]f64
F32x4 :: #simd[4]f32

Pcg32 :: struct {
	state: u64,
	inc:   u64,
}

pcg_seed :: #force_inline proc "contextless" (seed, seq: u64) -> Pcg32 {
	rng := Pcg32{state = 0, inc = (seq << 1) | 1}
	_ = pcg_u32(&rng)
	rng.state += seed
	_ = pcg_u32(&rng)
	return rng
}

pcg_u32 :: #force_inline proc "contextless" (rng: ^Pcg32) -> u32 {
	old := rng.state
	rng.state = old * 6364136223846793005 + rng.inc
	xorshifted := u32(((old >> 18) ~ old) >> 27)
	rot := u32(old >> 59)
	return (xorshifted >> rot) | (xorshifted << ((-rot) & 31))
}

pcg_f32 :: #force_inline proc "contextless" (rng: ^Pcg32) -> f32 {
	return f32(pcg_u32(rng) >> 8) * (1.0 / 16777216.0)
}

sqrt_f32 :: #force_inline proc "contextless" (x: f32) -> f32 {
	v := simd.sqrt(F32x4{x, 0, 0, 0})
	return simd.extract(v, 0)
}

abs_f32 :: #force_inline proc "contextless" (x: f32) -> f32 {
	return x < 0 ? -x : x
}

v3_dot :: #force_inline proc "contextless" (a, b: Vec3) -> f32 {
	return a.x * b.x + a.y * b.y + a.z * b.z
}

v3_cross :: #force_inline proc "contextless" (a, b: Vec3) -> Vec3 {
	return Vec3{
		a.y * b.z - a.z * b.y,
		a.z * b.x - a.x * b.z,
		a.x * b.y - a.y * b.x,
	}
}

v3_norm :: #force_inline proc "contextless" (v: Vec3) -> Vec3 {
	l2 := v3_dot(v, v)
	if l2 <= 1e-20 {
		return Vec3{0, 1, 0}
	}
	inv := 1.0 / sqrt_f32(l2)
	return v * inv
}

det3x3 :: #force_inline proc "contextless" (
	a00, a01, a02: f64,
	a10, a11, a12: f64,
	a20, a21, a22: f64,
) -> f64 {
	return a00 * (a11 * a22 - a12 * a21) -
		a01 * (a10 * a22 - a12 * a20) +
		a02 * (a10 * a21 - a11 * a20)
}

// Positive when (a, b, c) are CCW viewed from d in right-handed coordinates.
orient3d :: proc "contextless" (a, b, c, d: Vec3d) -> f64 {
	ad := a - d
	bd := b - d
	cd := c - d
	return det3x3(
		ad.x, ad.y, ad.z,
		bd.x, bd.y, bd.z,
		cd.x, cd.y, cd.z,
	)
}

// Returns > 0 iff p is strictly inside circumsphere of positively oriented tet (a, b, c, d).
insphere :: proc "contextless" (a, b, c, d, p: Vec3d) -> f64 {
	ax := a.x - p.x; ay := a.y - p.y; az := a.z - p.z
	bx := b.x - p.x; by := b.y - p.y; bz := b.z - p.z
	cx := c.x - p.x; cy := c.y - p.y; cz := c.z - p.z
	dx := d.x - p.x; dy := d.y - p.y; dz := d.z - p.z

	al := ax * ax + ay * ay + az * az
	bl := bx * bx + by * by + bz * bz
	cl := cx * cx + cy * cy + cz * cz
	dl := dx * dx + dy * dy + dz * dz

	return -al * det3x3(bx, by, bz, cx, cy, cz, dx, dy, dz) +
		bl * det3x3(ax, ay, az, cx, cy, cz, dx, dy, dz) -
		cl * det3x3(ax, ay, az, bx, by, bz, dx, dy, dz) +
		dl * det3x3(ax, ay, az, bx, by, bz, cx, cy, cz)
}

fnv1a64_u64 :: #force_inline proc "contextless" (h, v: u64) -> u64 {
	return (h ~ v) * 1099511628211
}

quant_f32_u64 :: #force_inline proc "contextless" (x, scale: f32) -> u64 {
	v := x * scale
	if v > 1e8 { v = 1e8 }
	if v < -1e8 { v = -1e8 }
	return u64(i64(v >= 0 ? v + 0.5 : v - 0.5))
}
