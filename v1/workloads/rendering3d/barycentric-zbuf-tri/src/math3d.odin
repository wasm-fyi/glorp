package main

PI :: f32(3.14159265358979323846)
TAU :: f32(6.28318530717958647692)

Vec3 :: struct {
	x, y, z: f32,
}

Vec4 :: struct {
	x, y, z, w: f32,
}

Mat4 :: struct {
	m: [16]f32, // column-major
}

fsqrt32 :: proc "contextless" (x: f32) -> f32 {
	if x <= 0.0 do return 0.0
	g := x > 1.0 ? x * 0.5 : f32(1.0)
	for _ in 0 ..< 8 {
		g = 0.5 * (g + x / g)
	}
	return g
}

wrap_angle :: proc "contextless" (a: f32) -> f32 {
	x := a
	for x > PI do x -= TAU
	for x < -PI do x += TAU
	return x
}

fsin32 :: proc "contextless" (a: f32) -> f32 {
	x := wrap_angle(a)
	x2 := x * x
	// 9th-order Taylor / minimax-accurate polynomial on [-pi, pi]
	return x * (1.0 - x2 * (1.0 / 6.0 - x2 * (1.0 / 120.0 - x2 * (1.0 / 5040.0 - x2 / 362880.0))))
}

fcos32 :: proc "contextless" (a: f32) -> f32 {
	return fsin32(a + PI * 0.5)
}

v3_sub :: proc "contextless" (a, b: Vec3) -> Vec3 {
	return Vec3{a.x - b.x, a.y - b.y, a.z - b.z}
}

v3_dot :: proc "contextless" (a, b: Vec3) -> f32 {
	return a.x * b.x + a.y * b.y + a.z * b.z
}

v3_cross :: proc "contextless" (a, b: Vec3) -> Vec3 {
	return Vec3{
		a.y * b.z - a.z * b.y,
		a.z * b.x - a.x * b.z,
		a.x * b.y - a.y * b.x,
	}
}

v3_norm :: proc "contextless" (a: Vec3) -> Vec3 {
	l := fsqrt32(v3_dot(a, a))
	if l < 1e-7 do return Vec3{0.0, 1.0, 0.0}
	inv := 1.0 / l
	return Vec3{a.x * inv, a.y * inv, a.z * inv}
}

mat4_mul :: proc "contextless" (a, b: Mat4) -> Mat4 {
	r: Mat4
	for col in 0 ..< 4 {
		for row in 0 ..< 4 {
			sum: f32 = 0.0
			for k in 0 ..< 4 {
				sum += a.m[k * 4 + row] * b.m[col * 4 + k]
			}
			r.m[col * 4 + row] = sum
		}
	}
	return r
}

mat4_mul_v3 :: proc "contextless" (m: Mat4, v: Vec3) -> Vec4 {
	return Vec4{
		m.m[0] * v.x + m.m[4] * v.y + m.m[8] * v.z + m.m[12],
		m.m[1] * v.x + m.m[5] * v.y + m.m[9] * v.z + m.m[13],
		m.m[2] * v.x + m.m[6] * v.y + m.m[10] * v.z + m.m[14],
		m.m[3] * v.x + m.m[7] * v.y + m.m[11] * v.z + m.m[15],
	}
}

mat4_perspective :: proc "contextless" (fov_y, aspect, near_z, far_z: f32) -> Mat4 {
	half := fov_y * 0.5
	f := fcos32(half) / fsin32(half)
	nf := 1.0 / (near_z - far_z)
	r: Mat4
	r.m[0] = f / aspect
	r.m[5] = f
	r.m[10] = (far_z + near_z) * nf
	r.m[11] = -1.0
	r.m[14] = (2.0 * far_z * near_z) * nf
	return r
}

mat4_look_at :: proc "contextless" (eye, target, up: Vec3) -> Mat4 {
	f := v3_norm(v3_sub(target, eye))
	s := v3_norm(v3_cross(f, up))
	u := v3_cross(s, f)
	r: Mat4
	r.m[0] = s.x;  r.m[4] = s.y;  r.m[8]  = s.z;  r.m[12] = -v3_dot(s, eye)
	r.m[1] = u.x;  r.m[5] = u.y;  r.m[9]  = u.z;  r.m[13] = -v3_dot(u, eye)
	r.m[2] = -f.x; r.m[6] = -f.y; r.m[10] = -f.z; r.m[14] = v3_dot(f, eye)
	r.m[15] = 1.0
	return r
}

mat4_rot_yx :: proc "contextless" (yaw, pitch: f32, tx, ty, tz: f32) -> Mat4 {
	cy := fcos32(yaw)
	sy := fsin32(yaw)
	cx := fcos32(pitch)
	sx := fsin32(pitch)
	r: Mat4
	r.m[0] = cy
	r.m[1] = sy * sx
	r.m[2] = -sy * cx
	r.m[4] = 0.0
	r.m[5] = cx
	r.m[6] = sx
	r.m[8] = sy
	r.m[9] = -cy * sx
	r.m[10] = cy * cx
	r.m[12] = tx
	r.m[13] = ty
	r.m[14] = tz
	r.m[15] = 1.0
	return r
}
