package main

PI :: 3.14159265358979323846
TWO_PI :: 6.28318530717958647692
HALF_PI :: 1.57079632679489661923

Vec2 :: struct {
	x, y: f32,
}

Vec3 :: struct {
	x, y, z: f32,
}

Vec4 :: struct {
	x, y, z, w: f32,
}

Mat4 :: struct {
	m: [16]f32,
}

m_abs :: proc "contextless" (x: f32) -> f32 {
	return x < 0.0 ? -x : x
}

m_min :: proc "contextless" (a, b: f32) -> f32 {
	return a < b ? a : b
}

m_max :: proc "contextless" (a, b: f32) -> f32 {
	return a > b ? a : b
}

m_clamp :: proc "contextless" (x, lo, hi: f32) -> f32 {
	if x < lo do return lo
	if x > hi do return hi
	return x
}

m_lerp :: proc "contextless" (a, b, t: f32) -> f32 {
	return a + (b - a) * t
}

m_smoothstep :: proc "contextless" (e0, e1, x: f32) -> f32 {
	t := m_clamp((x - e0) / (e1 - e0), 0.0, 1.0)
	return t * t * (3.0 - 2.0 * t)
}

m_floori :: proc "contextless" (x: f32) -> i32 {
	i := i32(x)
	return x < f32(i) ? i - 1 : i
}

m_sqrt :: proc "contextless" (x: f32) -> f32 {
	if x <= 0.0 do return 0.0
	g: f32 = x > 1.0 ? x * 0.5 : 1.0
	for i := 0; i < 10; i += 1 {
		g = 0.5 * (g + x / g)
	}
	return g
}

m_sin :: proc "contextless" (x: f32) -> f32 {
	k := i32(x / TWO_PI)
	v := f64(x) - f64(k) * f64(TWO_PI)
	for v > f64(PI) do v -= f64(TWO_PI)
	for v < -f64(PI) do v += f64(TWO_PI)
	if v > f64(HALF_PI) do v = f64(PI) - v
	else if v < -f64(HALF_PI) do v = -f64(PI) - v
	v2 := v * v
	term := v
	sum := v
	for i := 1; i <= 7; i += 1 {
		term *= -v2 / f64((2 * i) * (2 * i + 1))
		sum += term
	}
	return f32(sum)
}

m_cos :: proc "contextless" (x: f32) -> f32 {
	return m_sin(x + f32(HALF_PI))
}

m_tan :: proc "contextless" (x: f32) -> f32 {
	c := m_cos(x)
	if m_abs(c) < 1e-6 do c = c < 0.0 ? -1e-6 : 1e-6
	return m_sin(x) / c
}

m_exp :: proc "contextless" (x: f32) -> f32 {
	v := m_clamp(x, -20.0, 20.0)
	LN2 :: 0.69314718055994530942
	k := i32(f64(v) / LN2 + (v >= 0.0 ? 0.5 : -0.5))
	r := f64(v) - f64(k) * LN2
	term := 1.0
	sum := 1.0
	for i := 1; i <= 11; i += 1 {
		term *= r / f64(i)
		sum += term
	}
	if k >= 0 {
		for i: i32 = 0; i < k; i += 1 do sum *= 2.0
	} else {
		for i: i32 = 0; i < -k; i += 1 do sum *= 0.5
	}
	return f32(sum)
}

m_pow_pos :: proc "contextless" (base, exp: f32) -> f32 {
	if base <= 0.0 do return 0.0
	if exp == 0.0 do return 1.0
	x := f64(base)
	p2: i32 = 0
	for x >= 2.0 { x *= 0.5; p2 += 1 }
	for x < 1.0 { x *= 2.0; p2 -= 1 }
	u := (x - 1.0) / (x + 1.0)
	u2 := u * u
	lnx := 2.0 * u * (1.0 + u2 * (1.0/3.0 + u2 * (1.0/5.0 + u2 * (1.0/7.0 + u2 / 9.0))))
	lnx += f64(p2) * 0.69314718055994530942
	return m_exp(f32(lnx * f64(exp)))
}

v3_add :: proc "contextless" (a, b: Vec3) -> Vec3 { return Vec3{a.x + b.x, a.y + b.y, a.z + b.z} }
v3_sub :: proc "contextless" (a, b: Vec3) -> Vec3 { return Vec3{a.x - b.x, a.y - b.y, a.z - b.z} }
v3_scale :: proc "contextless" (a: Vec3, s: f32) -> Vec3 { return Vec3{a.x * s, a.y * s, a.z * s} }
v3_dot :: proc "contextless" (a, b: Vec3) -> f32 { return a.x * b.x + a.y * b.y + a.z * b.z }
v3_cross :: proc "contextless" (a, b: Vec3) -> Vec3 {
	return Vec3{a.y * b.z - a.z * b.y, a.z * b.x - a.x * b.z, a.x * b.y - a.y * b.x}
}
v3_norm :: proc "contextless" (a: Vec3) -> Vec3 {
	l := m_sqrt(v3_dot(a, a))
	if l < 1e-7 do return Vec3{0, 1, 0}
	inv := 1.0 / l
	return Vec3{a.x * inv, a.y * inv, a.z * inv}
}

mat4_mul :: proc "contextless" (a, b: Mat4) -> Mat4 {
	r: Mat4
	for col := 0; col < 4; col += 1 {
		for row := 0; row < 4; row += 1 {
			sum: f32 = 0.0
			for k := 0; k < 4; k += 1 {
				sum += a.m[k * 4 + row] * b.m[col * 4 + k]
			}
			r.m[col * 4 + row] = sum
		}
	}
	return r
}

mat4_mul_v4 :: proc "contextless" (a: Mat4, p: Vec3, w: f32) -> Vec4 {
	return Vec4{
		a.m[0]*p.x + a.m[4]*p.y + a.m[8]*p.z + a.m[12]*w,
		a.m[1]*p.x + a.m[5]*p.y + a.m[9]*p.z + a.m[13]*w,
		a.m[2]*p.x + a.m[6]*p.y + a.m[10]*p.z + a.m[14]*w,
		a.m[3]*p.x + a.m[7]*p.y + a.m[11]*p.z + a.m[15]*w,
	}
}

mat4_perspective :: proc "contextless" (fovy, aspect, znear, zfar: f32) -> Mat4 {
	r: Mat4
	f := 1.0 / m_tan(fovy * 0.5)
	r.m[0] = f / aspect
	r.m[5] = f
	r.m[10] = (zfar + znear) / (znear - zfar)
	r.m[11] = -1.0
	r.m[14] = (2.0 * zfar * znear) / (znear - zfar)
	return r
}

mat4_look_at :: proc "contextless" (eye, center, up: Vec3) -> Mat4 {
	f := v3_norm(v3_sub(center, eye))
	s := v3_norm(v3_cross(f, up))
	u := v3_cross(s, f)
	r: Mat4
	r.m[0] = s.x;  r.m[4] = s.y;  r.m[8] = s.z;   r.m[12] = -v3_dot(s, eye)
	r.m[1] = u.x;  r.m[5] = u.y;  r.m[9] = u.z;   r.m[13] = -v3_dot(u, eye)
	r.m[2] = -f.x; r.m[6] = -f.y; r.m[10] = -f.z; r.m[14] = v3_dot(f, eye)
	r.m[15] = 1.0
	return r
}
