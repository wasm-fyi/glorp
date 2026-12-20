package main

Vec3 :: struct {
	x: f64,
	y: f64,
	z: f64,
}

v3 :: proc "contextless" (x, y, z: f64) -> Vec3 {
	return Vec3{x, y, z}
}

v_add :: proc "contextless" (a, b: Vec3) -> Vec3 {
	return Vec3{a.x + b.x, a.y + b.y, a.z + b.z}
}

v_sub :: proc "contextless" (a, b: Vec3) -> Vec3 {
	return Vec3{a.x - b.x, a.y - b.y, a.z - b.z}
}

v_mul :: proc "contextless" (a, b: Vec3) -> Vec3 {
	return Vec3{a.x * b.x, a.y * b.y, a.z * b.z}
}

v_scale :: proc "contextless" (a: Vec3, s: f64) -> Vec3 {
	return Vec3{a.x * s, a.y * s, a.z * s}
}

v_dot :: proc "contextless" (a, b: Vec3) -> f64 {
	return a.x * b.x + a.y * b.y + a.z * b.z
}

v_cross :: proc "contextless" (a, b: Vec3) -> Vec3 {
	return Vec3{
		a.y * b.z - a.z * b.y,
		a.z * b.x - a.x * b.z,
		a.x * b.y - a.y * b.x,
	}
}

sqrt_d :: proc "contextless" (x: f64) -> f64 {
	if x <= 0.0 {
		return 0.0
	}
	g := x > 1.0 ? x * 0.5 : 1.0
	for _ in 0 ..< 16 {
		g = 0.5 * (g + x / g)
	}
	return g
}

fabs_d :: proc "contextless" (x: f64) -> f64 {
	return x < 0.0 ? -x : x
}

fmin_d :: proc "contextless" (a, b: f64) -> f64 {
	return a < b ? a : b
}

fmax_d :: proc "contextless" (a, b: f64) -> f64 {
	return a > b ? a : b
}

clamp_d :: proc "contextless" (v, lo, hi: f64) -> f64 {
	if v < lo {
		return lo
	}
	if v > hi {
		return hi
	}
	return v
}

floor_i :: proc "contextless" (x: f64) -> i32 {
	i := i32(x)
	return f64(i) > x ? i - 1 : i
}

pow_int_pos :: proc "contextless" (base: f64, exp: int) -> f64 {
	b := base
	e := exp
	res := 1.0
	for e > 0 {
		if (e & 1) != 0 {
			res *= b
		}
		b *= b
		e >>= 1
	}
	return res
}

v_len :: proc "contextless" (a: Vec3) -> f64 {
	return sqrt_d(v_dot(a, a))
}

v_norm :: proc "contextless" (a: Vec3) -> Vec3 {
	l := v_len(a)
	if l < 1e-12 {
		return Vec3{0.0, 1.0, 0.0}
	}
	return v_scale(a, 1.0 / l)
}

v_reflect :: proc "contextless" (v, n: Vec3) -> Vec3 {
	return v_sub(v, v_scale(n, 2.0 * v_dot(v, n)))
}

// Snell's law refraction: returns false on Total Internal Reflection
v_refract :: proc "contextless" (uv, n: Vec3, etai_over_etat: f64) -> (Vec3, bool) {
	cos_theta := fmin_d(v_dot(v_scale(uv, -1.0), n), 1.0)
	sin2_t := etai_over_etat * etai_over_etat * (1.0 - cos_theta * cos_theta)
	if sin2_t > 1.0 {
		return Vec3{}, false
	}
	r_out_perp := v_scale(v_add(uv, v_scale(n, cos_theta)), etai_over_etat)
	r_out_parallel := v_scale(n, -sqrt_d(fmax_d(0.0, 1.0 - v_dot(r_out_perp, r_out_perp))))
	return v_add(r_out_perp, r_out_parallel), true
}

// Schlick Fresnel reflectance approximation
fresnel_schlick :: proc "contextless" (cos_theta, ior: f64) -> f64 {
	r0 := (1.0 - ior) / (1.0 + ior)
	r0 = r0 * r0
	one_minus := clamp_d(1.0 - cos_theta, 0.0, 1.0)
	return r0 + (1.0 - r0) * pow_int_pos(one_minus, 5)
}
