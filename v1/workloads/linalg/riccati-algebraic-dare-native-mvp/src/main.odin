package main

import "core:math"

g_ws: DareWorkspace
g_a: [MAX_N * MAX_N]f64
g_b: [MAX_N * MAX_M]f64
g_q: [MAX_N * MAX_N]f64
g_r: [MAX_M * MAX_M]f64

mix64 :: proc "contextless" (h: u64, v: u64) -> u64 {
	x := (h ~ v) * 0x9E3779B97F4A7C15
	x = (x ~ (x >> 30)) * 0xBF58476D1CE4E5B9
	return x ~ (x >> 31)
}

quant_hash :: proc "contextless" (h: u64, val: f64, scale: f64) -> u64 {
	clean := 0.0 if val == 0.0 else val
	scaled := clean * scale
	if scaled > 9.0e15 do scaled = 9.0e15
	if scaled < -9.0e15 do scaled = -9.0e15
	q := i64(scaled + (0.5 if scaled >= 0.0 else -0.5))
	return mix64(h, transmute(u64)q)
}

// Coupled discrete-time mass-spring-damper chain (2*k states, k actuators)
build_spring_chain_lqr :: proc "contextless" (pairs: int, dt: f64) -> (int, int) {
	n := 2 * pairs
	m := pairs
	mat_zero(g_a[:n*n], n * n)
	mat_zero(g_b[:n*m], n * m)
	mat_zero(g_q[:n*n], n * n)
	mat_zero(g_r[:m*m], m * m)

	for p := 0; p < pairs; p += 1 {
		pos := 2 * p
		vel := 2 * p + 1
		// Unstable/lightly damped oscillator discretized with dt
		g_a[pos * n + pos] = 1.0
		g_a[pos * n + vel] = dt
		g_a[vel * n + pos] = -1.8 * dt
		g_a[vel * n + vel] = 1.0 - 0.05 * dt
		if p > 0 {
			g_a[vel * n + (2 * (p - 1))] += 0.75 * dt
			g_a[vel * n + pos] -= 0.75 * dt
		}
		if p + 1 < pairs {
			g_a[vel * n + (2 * (p + 1))] += 0.75 * dt
			g_a[vel * n + pos] -= 0.75 * dt
		}
		g_b[pos * m + p] = 0.5 * dt * dt
		g_b[vel * m + p] = dt

		g_q[pos * n + pos] = 4.0 + 0.5 * f64(p)
		g_q[vel * n + vel] = 0.8 + 0.1 * f64(p)
		g_r[p * m + p] = 0.4 + 0.05 * f64(p)
	}
	return n, m
}

// Discrete-time unstable inverted-chain / flight-control benchmark (may have singular A modes!)
build_unstable_flight_lqr :: proc "contextless" (n: int, m: int, seed_phase: f64) {
	mat_zero(g_a[:n*n], n * n)
	mat_zero(g_b[:n*m], n * m)
	mat_zero(g_q[:n*n], n * n)
	mat_zero(g_r[:m*m], m * m)

	for i := 0; i < n; i += 1 {
		g_a[i * n + i] = 1.05 + 0.12 * pure_sin(f64(i) * 0.9 + seed_phase)
		if i + 1 < n {
			g_a[i * n + (i + 1)] = 0.28
		}
		if i > 0 {
			g_a[i * n + (i - 1)] = -0.18
		}
		if i + 2 < n {
			g_a[i * n + (i + 2)] = 0.08 * pure_cos(f64(i) + seed_phase)
		}
		g_q[i * n + i] = 2.0 + 0.3 * f64(i % 4)
		if i + 1 < n {
			g_q[i * n + (i + 1)] = 0.15
			g_q[(i + 1) * n + i] = 0.15
		}
	}
	for i := 0; i < n; i += 1 {
		for j := 0; j < m; j += 1 {
			if (i + j) % m == 0 || i == j {
				g_b[i * m + j] = 0.45 + 0.25 * pure_cos(f64(i * 3 + j * 5) + seed_phase)
			}
		}
	}
	for i := 0; i < m; i += 1 {
		g_r[i * m + i] = 0.6 + 0.1 * f64(i)
		if i + 1 < m {
			g_r[i * m + (i + 1)] = 0.05
			g_r[(i + 1) * m + i] = 0.05
		}
	}
}

// Delay-shift + coupled integrator system (singular A with eigenvalues at 0!)
build_singular_delay_lqr :: proc "contextless" (n: int, m: int) {
	mat_zero(g_a[:n*n], n * n)
	mat_zero(g_b[:n*m], n * m)
	mat_zero(g_q[:n*n], n * n)
	mat_zero(g_r[:m*m], m * m)

	for i := 0; i < n; i += 1 {
		if i >= 2 {
			g_a[i * n + (i - 2)] = 0.85
		}
		if i + 1 < n {
			g_a[i * n + (i + 1)] = 0.35
		}
		g_q[i * n + i] = 1.5 + 0.2 * f64(i)
	}
	g_a[0] = 1.12
	g_a[1 * n + 1] = 0.92
	for j := 0; j < m; j += 1 {
		g_b[(j * 2) % n * m + j] = 0.75
		g_b[(j * 2 + 1) % n * m + j] = 0.55
		g_r[j * m + j] = 0.5
	}
}

@(export)
benchmark :: proc "c" () -> u64 {
	acc: u64 = 14695981039346656037

	// 1. 3-mass coupled spring-damper chain (n=6, m=3 -> 12x12 symplectic pencil)
	{
		n, m := build_spring_chain_lqr(3, 0.18)
		res := solve_dare(&g_ws, g_a[:n*n], g_b[:n*m], g_q[:n*n], g_r[:m*m], n, m)
		if !res.ok || res.dare_rel_res > 1e-9 || res.sym_err > 1e-9 || res.ortho_err_z > 1e-10 {
			return 0xDEAD0101
		}
		acc = mix64(acc, u64(res.n_stable))
		acc = mix64(acc, u64(res.qz_iters))
		acc = quant_hash(acc, res.dare_rel_res, 1e12)
		acc = quant_hash(acc, res.x_trace, 1e7)
		acc = quant_hash(acc, res.k_frob, 1e8)
		acc = quant_hash(acc, res.cl_frob, 1e8)
	}

	// 2. Unstable multi-axis flight/control system (n=8, m=3 -> 16x16 symplectic pencil)
	{
		n, m := 8, 3
		build_unstable_flight_lqr(n, m, 0.4)
		res := solve_dare(&g_ws, g_a[:n*n], g_b[:n*m], g_q[:n*n], g_r[:m*m], n, m)
		if !res.ok || res.dare_rel_res > 1e-9 || res.sym_err > 1e-9 {
			return 0xDEAD0201
		}
		acc = mix64(acc, u64(res.n_stable))
		acc = mix64(acc, u64(res.qz_iters))
		acc = quant_hash(acc, res.dare_rel_res, 1e12)
		acc = quant_hash(acc, res.x_trace, 1e7)
		acc = quant_hash(acc, res.x_frob, 1e7)
		acc = quant_hash(acc, res.k_frob, 1e8)
	}

	// 3. Singular delay-chain LQR (n=10, m=4 -> 20x20 pencil with zero eigenvalues in A)
	{
		n, m := 10, 4
		build_singular_delay_lqr(n, m)
		res := solve_dare(&g_ws, g_a[:n*n], g_b[:n*m], g_q[:n*n], g_r[:m*m], n, m)
		if !res.ok || res.dare_rel_res > 1e-9 || res.sym_err > 1e-9 {
			return 0xDEAD0301
		}
		acc = mix64(acc, u64(res.n_stable))
		acc = mix64(acc, u64(res.qz_iters))
		acc = quant_hash(acc, res.dare_rel_res, 1e12)
		acc = quant_hash(acc, res.x_trace, 1e7)
		acc = quant_hash(acc, res.k_frob, 1e8)
	}

	// 4. 6-mass spring-damper chain (n=12, m=6 -> 24x24 symplectic pencil)
	{
		n, m := build_spring_chain_lqr(6, 0.15)
		res := solve_dare(&g_ws, g_a[:n*n], g_b[:n*m], g_q[:n*n], g_r[:m*m], n, m)
		if !res.ok || res.dare_rel_res > 1e-9 || res.sym_err > 1e-9 {
			return 0xDEAD0401
		}
		acc = mix64(acc, u64(res.n_stable))
		acc = mix64(acc, u64(res.qz_iters))
		acc = quant_hash(acc, res.dare_rel_res, 1e12)
		acc = quant_hash(acc, res.x_trace, 1e7)
		acc = quant_hash(acc, res.x_frob, 1e7)
		acc = quant_hash(acc, res.cl_frob, 1e8)
	}

	return acc
}
