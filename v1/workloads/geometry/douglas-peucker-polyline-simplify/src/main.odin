package main

g_rdp: Rdp_State

fnv1a64_u64 :: proc "contextless" (h, v: u64) -> u64 {
	acc := h
	acc ~= v
	acc *= 1099511628211
	return acc
}

quant_f64 :: proc "contextless" (v: f64) -> u64 {
	s := v * 1000000.0
	q := i64(s + 0.5) if s >= 0.0 else i64(s - 0.5)
	return u64(q)
}

// Fast polynomial sin/cos on [-pi, pi] using range reduction so zero math imports are needed.
sin_approx :: proc "contextless" (x_in: f64) -> f64 {
	PI :: 3.14159265358979323846
	TWO_PI :: 6.28318530717958647693
	k := i64(x_in / TWO_PI + (0.5 if x_in >= 0.0 else -0.5))
	x := x_in - f64(k)*TWO_PI
	if x > PI do x -= TWO_PI
	if x < -PI do x += TWO_PI
	// Fold into [-pi/2, pi/2]
	if x > 0.5*PI {
		x = PI - x
	} else if x < -0.5*PI {
		x = -PI - x
	}
	x2 := x * x
	return x * (1.0 + x2*(-1.0/6.0 + x2*(1.0/120.0 + x2*(-1.0/5040.0 + x2*(1.0/362880.0)))))
}

cos_approx :: proc "contextless" (x_in: f64) -> f64 {
	return sin_approx(x_in + 1.57079632679489661923)
}

verify_rdp_kat :: proc "contextless" () -> bool {
	// 1. Classic 6-point spike: (0,0), (1,0.1), (2,-0.1), (3,5), (4,0.2), (5,0) with eps=2.0 -> {0, 3, 5}
	g_rdp.count = 6
	g_rdp.pts[0] = Vec2{0.0, 0.0}
	g_rdp.pts[1] = Vec2{1.0, 0.1}
	g_rdp.pts[2] = Vec2{2.0, -0.1}
	g_rdp.pts[3] = Vec2{3.0, 5.0}
	g_rdp.pts[4] = Vec2{4.0, 0.2}
	g_rdp.pts[5] = Vec2{5.0, 0.0}
	rdp_simplify(&g_rdp, 2.0)
	if g_rdp.out_count != 3 do return false
	if g_rdp.out_indices[0] != 0 || g_rdp.out_indices[1] != 3 || g_rdp.out_indices[2] != 5 do return false

	// 2. Tighter tolerance eps=0.05 keeps all points except none within 0.05
	rdp_simplify(&g_rdp, 0.05)
	if g_rdp.out_count != 6 do return false

	return true
}

build_polyline_corpus :: proc "contextless" (kind: u32, n: u32) {
	g_rdp.count = n
	for i: u32 = 0; i < n; i += 1 {
		t := f64(i) / f64(n - 1)
		if kind == 0 {
			// Noisy GPS mountain switchback
			ang := t * 18.0
			g_rdp.pts[i] = Vec2{
				x = 100.0 * t + 12.0 * sin_approx(ang) + 0.35 * cos_approx(t * 140.0),
				y = 25.0 * sin_approx(ang * 0.5) + 3.0 * cos_approx(ang * 2.3) + 0.35 * sin_approx(t * 190.0),
			}
		} else if kind == 1 {
			// Multi-harmonic coastline
			th := t * 6.283185307179586
			r := 40.0 + 9.0*cos_approx(3.0*th) + 3.5*sin_approx(11.0*th) + 1.2*cos_approx(37.0*th)
			g_rdp.pts[i] = Vec2{
				x = r * cos_approx(th),
				y = r * sin_approx(th),
			}
		} else {
			// Lissajous vector stroke
			g_rdp.pts[i] = Vec2{
				x = 50.0 * sin_approx(t * 21.991 + 0.4),
				y = 45.0 * sin_approx(t * 28.274),
			}
		}
	}
}

@(export)
benchmark :: proc "c" () -> u64 {
	if !verify_rdp_kat() do return 0xDEAD0001

	acc: u64 = 14695981039346656037
	epsilons := [4]f64{0.02, 0.1, 0.4, 1.2}

	for kind: u32 = 0; kind < 3; kind += 1 {
		build_polyline_corpus(kind, 768)
		for ei: u32 = 0; ei < 4; ei += 1 {
			eps := epsilons[ei]
			rdp_simplify(&g_rdp, eps)
			err_sq := rdp_max_error_sq(&g_rdp)
			if err_sq > eps*eps + 1e-9 {
				return 0xDEAD0002 ~ u64(kind)
			}
			acc = fnv1a64_u64(acc, u64(g_rdp.out_count))
			acc = fnv1a64_u64(acc, quant_f64(err_sq))
			for k: u32 = 0; k < g_rdp.out_count; k += 1 {
				idx := g_rdp.out_indices[k]
				acc = fnv1a64_u64(acc, u64(idx))
				acc = fnv1a64_u64(acc, quant_f64(g_rdp.pts[idx].x))
				acc = fnv1a64_u64(acc, quant_f64(g_rdp.pts[idx].y))
			}
		}
	}

	return acc
}
