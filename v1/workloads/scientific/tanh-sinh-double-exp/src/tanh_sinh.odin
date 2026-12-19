package main

MAX_LEVELS :: 7
MAX_NODES :: 2048

// Precomputed doubly-exponential table stored per level (flat level offsets).
// For each node k*h > 0:
//   delta = 1 - tanh((pi/2)*sinh(t)) = 2*exp(-2s) / (1 + exp(-2s))
//   weight = (pi/2)*cosh(t) * 4*exp(-2s) / (1 + exp(-2s))^2
DE_Table :: struct {
	level_start: [MAX_LEVELS + 1]i32,
	deltas:      [MAX_NODES]f64,
	weights:     [MAX_NODES]f64,
	h_vals:      [MAX_LEVELS]f64,
}

g_de_table: DE_Table

// Integrand callback receives:
//   x: point in [a, b]
//   d_left: exact distance x - a (cancellation-free near left endpoint)
//   d_right: exact distance b - x (cancellation-free near right endpoint)
Singular_Integrand :: #type proc "contextless" (x, d_left, d_right, param: f64) -> f64

init_tanh_sinh_table :: proc "contextless" () {
	cursor: i32 = 0
	h := 0.5
	for lvl := 0; lvl < MAX_LEVELS; lvl += 1 {
		g_de_table.level_start[lvl] = cursor
		g_de_table.h_vals[lvl] = h

		// Level 0 takes k = 1, 2, 3, ...; level > 0 takes odd k = 1, 3, 5, ...
		step := lvl == 0 ? 1 : 2
		k := 1
		for cursor < MAX_NODES {
			t := f64(k) * h
			if t > 5.5 do break
			sh := de_sinh(t)
			ch := de_cosh(t)
			s := HALF_PI * sh
			if s > 60.0 do break

			e2 := de_exp(-2.0 * s)
			inv_p := 1.0 / (1.0 + e2)
			delta := 2.0 * e2 * inv_p
			weight := HALF_PI * ch * (4.0 * e2 * inv_p * inv_p)
			if weight < 1.0e-50 do break

			g_de_table.deltas[cursor] = delta
			g_de_table.weights[cursor] = weight
			cursor += 1
			k += step
		}
		h *= 0.5
	}
	g_de_table.level_start[MAX_LEVELS] = cursor
}

Quad_Result :: struct {
	value:     f64,
	err_est:   f64,
	levels:    i32,
	evals:     i32,
	converged: bool,
}

tanh_sinh_integrate :: proc "contextless" (
	fn: Singular_Integrand,
	param: f64,
	a: f64,
	b: f64,
	tol: f64,
	max_lvl: i32,
) -> Quad_Result {
	half := 0.5 * (b - a)
	mid := 0.5 * (a + b)

	// t = 0 midpoint node: x = mid, d_left = half, d_right = half, weight = pi/2
	sum := fn(mid, half, half, param) * HALF_PI
	evals: i32 = 1

	prev_val := 0.0
	curr_val := 0.0
	err_est := 1.0e300
	levels_used: i32 = 0
	converged := false

	lim := max_lvl
	if lim > MAX_LEVELS do lim = MAX_LEVELS

	for lvl: i32 = 0; lvl < lim; lvl += 1 {
		start := g_de_table.level_start[lvl]
		end := g_de_table.level_start[lvl + 1]
		h := g_de_table.h_vals[lvl]

		lvl_sum := 0.0
		for idx := start; idx < end; idx += 1 {
			delta := g_de_table.deltas[idx]
			w := g_de_table.weights[idx]
			off := half * delta
			comp := half * (2.0 - delta)

			// Right side: x_r = b - off, d_left = comp, d_right = off
			xr := b - off
			fr := fn(xr, comp, off, param)

			// Left side: x_l = a + off, d_left = off, d_right = comp
			xl := a + off
			fl := fn(xl, off, comp, param)

			lvl_sum += w * (fr + fl)
			evals += 2
		}

		sum += lvl_sum
		curr_val = half * h * sum
		levels_used = lvl + 1

		if lvl >= 2 {
			err_est = de_abs(curr_val - prev_val)
			scale := 1.0 + de_abs(curr_val)
			if err_est <= tol * scale {
				converged = true
				break
			}
		}
		prev_val = curr_val
	}

	return Quad_Result{
		value = curr_val,
		err_est = err_est,
		levels = levels_used,
		evals = evals,
		converged = converged,
	}
}
