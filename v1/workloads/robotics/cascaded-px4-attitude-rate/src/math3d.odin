package main

PI :: 3.14159265358979323846
TWO_PI :: 6.28318530717958647692
HALF_PI :: 1.57079632679489661923

Vec3 :: struct {
	x: f64,
	y: f64,
	z: f64,
}

Quat :: struct {
	w: f64,
	x: f64,
	y: f64,
	z: f64,
}

fabs :: proc "contextless" (x: f64) -> f64 {
	return x < 0.0 ? -x : x
}

fmin :: proc "contextless" (a, b: f64) -> f64 {
	return a < b ? a : b
}

fmax :: proc "contextless" (a, b: f64) -> f64 {
	return a > b ? a : b
}

clamp :: proc "contextless" (x, lo, hi: f64) -> f64 {
	if x < lo { return lo }
	if x > hi { return hi }
	return x
}

fsqrt :: proc "contextless" (x_in: f64) -> f64 {
	if x_in <= 0.0 { return 0.0 }
	x := x_in
	scale := 1.0
	for x < 0.25 {
		x *= 4.0
		scale *= 0.5
	}
	for x >= 4.0 {
		x *= 0.25
		scale *= 2.0
	}
	g := 0.5 * (1.0 + x)
	for _ in 0 ..< 7 {
		g = 0.5 * (g + x / g)
	}
	return g * scale
}

fsin :: proc "contextless" (x_in: f64) -> f64 {
	x := x_in
	// Range reduce to [-PI, PI]
	k := i64(x / TWO_PI)
	x -= f64(k) * TWO_PI
	if x > PI { x -= TWO_PI }
	if x < -PI { x += TWO_PI }
	if x > HALF_PI { x = PI - x }
	if x < -HALF_PI { x = -PI - x }
	x2 := x * x
	// 9th-order Taylor polynomial on [-PI/2, PI/2]
	return x * (1.0 - x2 * (1.0/6.0 - x2 * (1.0/120.0 - x2 * (1.0/5040.0 - x2 / 362880.0))))
}

fcos :: proc "contextless" (x: f64) -> f64 {
	return fsin(x + HALF_PI)
}

vec3_add :: proc "contextless" (a, b: Vec3) -> Vec3 {
	return Vec3{a.x + b.x, a.y + b.y, a.z + b.z}
}

vec3_sub :: proc "contextless" (a, b: Vec3) -> Vec3 {
	return Vec3{a.x - b.x, a.y - b.y, a.z - b.z}
}

vec3_scale :: proc "contextless" (a: Vec3, s: f64) -> Vec3 {
	return Vec3{a.x * s, a.y * s, a.z * s}
}

vec3_dot :: proc "contextless" (a, b: Vec3) -> f64 {
	return a.x * b.x + a.y * b.y + a.z * b.z
}

vec3_cross :: proc "contextless" (a, b: Vec3) -> Vec3 {
	return Vec3{
		a.y * b.z - a.z * b.y,
		a.z * b.x - a.x * b.z,
		a.x * b.y - a.y * b.x,
	}
}

vec3_norm :: proc "contextless" (a: Vec3) -> f64 {
	return fsqrt(vec3_dot(a, a))
}

vec3_normalize :: proc "contextless" (a: Vec3) -> Vec3 {
	n := vec3_norm(a)
	if n < 1e-12 { return Vec3{0.0, 0.0, 0.0} }
	return vec3_scale(a, 1.0 / n)
}

quat_mul :: proc "contextless" (a, b: Quat) -> Quat {
	return Quat{
		a.w * b.w - a.x * b.x - a.y * b.y - a.z * b.z,
		a.w * b.x + a.x * b.w + a.y * b.z - a.z * b.y,
		a.w * b.y - a.x * b.z + a.y * b.w + a.z * b.x,
		a.w * b.z + a.x * b.y - a.y * b.x + a.z * b.w,
	}
}

quat_conj :: proc "contextless" (q: Quat) -> Quat {
	return Quat{q.w, -q.x, -q.y, -q.z}
}

quat_normalize :: proc "contextless" (q: Quat) -> Quat {
	n2 := q.w * q.w + q.x * q.x + q.y * q.y + q.z * q.z
	if n2 < 1e-16 { return Quat{1.0, 0.0, 0.0, 0.0} }
	inv := 1.0 / fsqrt(n2)
	return Quat{q.w * inv, q.x * inv, q.y * inv, q.z * inv}
}

quat_from_euler :: proc "contextless" (roll, pitch, yaw: f64) -> Quat {
	cr := fcos(roll * 0.5)
	sr := fsin(roll * 0.5)
	cp := fcos(pitch * 0.5)
	sp := fsin(pitch * 0.5)
	cy := fcos(yaw * 0.5)
	sy := fsin(yaw * 0.5)
	return quat_normalize(Quat{
		cr * cp * cy + sr * sp * sy,
		sr * cp * cy - cr * sp * sy,
		cr * sp * cy + sr * cp * sy,
		cr * cp * sy - sr * sp * cy,
	})
}

// Rotates a body-frame vector into inertial/world frame: q * (0, v) * q^-1
quat_rotate_vec3 :: proc "contextless" (q: Quat, v: Vec3) -> Vec3 {
	u := Vec3{q.x, q.y, q.z}
	uv := vec3_cross(u, v)
	uuv := vec3_cross(u, uv)
	return vec3_add(v, vec3_add(vec3_scale(uv, 2.0 * q.w), vec3_scale(uuv, 2.0)))
}

// Shortest-arc quaternion rotating unit vector src to unit vector dst
quat_from_two_vectors :: proc "contextless" (src, dst: Vec3) -> Quat {
	d := clamp(vec3_dot(src, dst), -1.0, 1.0)
	if d > 1.0 - 1e-12 {
		return Quat{1.0, 0.0, 0.0, 0.0}
	}
	if d < -1.0 + 1e-12 {
		axis := vec3_cross(Vec3{1.0, 0.0, 0.0}, src)
		if vec3_norm(axis) < 1e-6 {
			axis = vec3_cross(Vec3{0.0, 1.0, 0.0}, src)
		}
		axis = vec3_normalize(axis)
		return Quat{0.0, axis.x, axis.y, axis.z}
	}
	c := vec3_cross(src, dst)
	return quat_normalize(Quat{1.0 + d, c.x, c.y, c.z})
}
