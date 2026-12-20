package main

// Gear BDF(1..5) Nordsieck coefficients: P_q(x) = prod_{m=1}^q (1 + x/m) = sum_{k=0}^q l[k] x^k
@(rodata)
BDF_L := [MAX_ORDER + 1][MAX_ORDER + 1]f64{
	{1.0, 0.0, 0.0, 0.0, 0.0, 0.0},
	{1.0, 1.0, 0.0, 0.0, 0.0, 0.0},
	{1.0, 3.0 / 2.0, 1.0 / 2.0, 0.0, 0.0, 0.0},
	{1.0, 11.0 / 6.0, 1.0, 1.0 / 6.0, 0.0, 0.0},
	{1.0, 25.0 / 12.0, 35.0 / 24.0, 5.0 / 12.0, 1.0 / 24.0, 0.0},
	{1.0, 137.0 / 60.0, 15.0 / 8.0, 17.0 / 24.0, 1.0 / 8.0, 1.0 / 120.0},
}

// gamma_q = 1 / l[q][1]
@(rodata)
BDF_GAMMA := [MAX_ORDER + 1]f64{
	1.0,
	1.0,
	2.0 / 3.0,
	6.0 / 11.0,
	12.0 / 25.0,
	60.0 / 137.0,
}

// Exact LTE factor for Nordsieck correction: ||LTE_q|| = BDF_LTE_C[q] * ||e_n||_WRMS
// BDF_LTE_C[q] = gamma_q / (q + 1)
@(rodata)
BDF_LTE_C := [MAX_ORDER + 1]f64{
	1.0,
	1.0 / 2.0,
	2.0 / 9.0,
	6.0 / 44.0,
	12.0 / 125.0,
	60.0 / (137.0 * 6.0),
}

// Factorial values for order-down error check
@(rodata)
FACTORIAL_PREV := [MAX_ORDER + 1]f64{
	1.0, 1.0, 1.0, 2.0, 6.0, 24.0,
}

// Pascal triangle forward predictor: multiplies Nordsieck matrix z by P in place.
nordsieck_predict :: proc "contextless" (s: ^Bdf_Solver) {
	q := s.q
	n := s.dim
	for j := 0; j < q; j += 1 {
		for k := q; k > j; k -= 1 {
			for i := 0; i < n; i += 1 {
				s.z[k - 1][i] += s.z[k][i]
			}
		}
	}
}

// Inverse Pascal un-prediction when rejecting a step and restoring z to t_{n-1}.
nordsieck_unpredict :: proc "contextless" (s: ^Bdf_Solver) {
	q := s.q
	n := s.dim
	for j := q - 1; j >= 0; j -= 1 {
		for k := j + 1; k <= q; k += 1 {
			for i := 0; i < n; i += 1 {
				s.z[k - 1][i] -= s.z[k][i]
			}
		}
	}
}

// Rescales Nordsieck history columns when step size changes by factor r = h_new / h_old.
nordsieck_rescale :: proc "contextless" (s: ^Bdf_Solver, r: f64) {
	factor := r
	for k := 1; k <= s.q; k += 1 {
		for i := 0; i < s.dim; i += 1 {
			s.z[k][i] *= factor
		}
		factor *= r
	}
	s.h *= r
}

// Completes accepted step: z[k] += l[q][k] * acn.
nordsieck_complete :: proc "contextless" (s: ^Bdf_Solver) {
	q := s.q
	n := s.dim
	for k := 0; k <= q; k += 1 {
		lk := BDF_L[q][k]
		for i := 0; i < n; i += 1 {
			s.z[k][i] += lk * s.acn[i]
		}
	}
}

// Evaluates dense Nordsieck polynomial interpolation at t_out in [t - h, t].
nordsieck_interp :: proc "contextless" (s: ^Bdf_Solver, t_out: f64, y_out: ^[MAX_DIM]f64) {
	tau := (t_out - s.t) / s.h
	n := s.dim
	for i := 0; i < n; i += 1 {
		val := s.z[s.q][i]
		for k := s.q - 1; k >= 0; k -= 1 {
			val = val * tau + s.z[k][i]
		}
		y_out[i] = val
	}
}
