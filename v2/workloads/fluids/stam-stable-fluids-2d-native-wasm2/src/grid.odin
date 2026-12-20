package main

N_INT :: 40
N_TOT :: N_INT + 2
N_CELLS :: N_TOT * N_TOT

Fluid_Grid :: struct {
	u:         [N_CELLS]f64,
	u_prev:    [N_CELLS]f64,
	v:         [N_CELLS]f64,
	v_prev:    [N_CELLS]f64,
	dens:      [N_CELLS]f64,
	dens_prev: [N_CELLS]f64,
	p:         [N_CELLS]f64,
	div:       [N_CELLS]f64,
	tmp:       [N_CELLS]f64,
	curl:      [N_CELLS]f64,
	curl_abs:  [N_CELLS]f64,
}

abs_f64 :: proc "contextless" (x: f64) -> f64 {
	return x < 0.0 ? -x : x
}

sqrt_f64 :: proc "contextless" (x: f64) -> f64 {
	if x <= 0.0 do return 0.0
	bits := transmute(u64)x
	guess_bits := (bits >> 1) + 0x1ff8000000000000
	y := transmute(f64)guess_bits
	y = 0.5 * (y + x / y)
	y = 0.5 * (y + x / y)
	y = 0.5 * (y + x / y)
	y = 0.5 * (y + x / y)
	y = 0.5 * (y + x / y)
	return y
}

ix :: proc "contextless" (i, j: int) -> int {
	return j * N_TOT + i
}

reset_grid :: proc "contextless" (g: ^Fluid_Grid) {
	for k := 0; k < N_CELLS; k += 1 {
		g.u[k] = 0.0
		g.u_prev[k] = 0.0
		g.v[k] = 0.0
		g.v_prev[k] = 0.0
		g.dens[k] = 0.0
		g.dens_prev[k] = 0.0
		g.p[k] = 0.0
		g.div[k] = 0.0
		g.tmp[k] = 0.0
		g.curl[k] = 0.0
		g.curl_abs[k] = 0.0
	}
}

set_bnd :: proc "contextless" (b: int, x: ^[N_CELLS]f64) {
	for i := 1; i <= N_INT; i += 1 {
		x[ix(0, i)] = b == 1 ? -x[ix(1, i)] : x[ix(1, i)]
		x[ix(N_INT + 1, i)] = b == 1 ? -x[ix(N_INT, i)] : x[ix(N_INT, i)]
		x[ix(i, 0)] = b == 2 ? -x[ix(i, 1)] : x[ix(i, 1)]
		x[ix(i, N_INT + 1)] = b == 2 ? -x[ix(i, N_INT)] : x[ix(i, N_INT)]
	}
	x[ix(0, 0)] = 0.5 * (x[ix(1, 0)] + x[ix(0, 1)])
	x[ix(0, N_INT + 1)] = 0.5 * (x[ix(1, N_INT + 1)] + x[ix(0, N_INT)])
	x[ix(N_INT + 1, 0)] = 0.5 * (x[ix(N_INT, 0)] + x[ix(N_INT + 1, 1)])
	x[ix(N_INT + 1, N_INT + 1)] = 0.5 * (x[ix(N_INT, N_INT + 1)] + x[ix(N_INT + 1, N_INT)])
}

add_source :: proc "contextless" (dst, src: ^[N_CELLS]f64, dt: f64) {
	for k := 0; k < N_CELLS; k += 1 {
		dst[k] += dt * src[k]
	}
}

apply_vorticity_confinement :: proc "contextless" (g: ^Fluid_Grid, eps, dt: f64) {
	h := 1.0 / f64(N_INT)
	half_inv_h := 0.5 * f64(N_INT)

	for j := 1; j <= N_INT; j += 1 {
		for i := 1; i <= N_INT; i += 1 {
			dv_dx := (g.v[ix(i + 1, j)] - g.v[ix(i - 1, j)]) * half_inv_h
			du_dy := (g.u[ix(i, j + 1)] - g.u[ix(i, j - 1)]) * half_inv_h
			w := dv_dx - du_dy
			g.curl[ix(i, j)] = w
			g.curl_abs[ix(i, j)] = abs_f64(w)
		}
	}

	for j := 2; j <= N_INT - 1; j += 1 {
		for i := 2; i <= N_INT - 1; i += 1 {
			dw_dx := (g.curl_abs[ix(i + 1, j)] - g.curl_abs[ix(i - 1, j)]) * half_inv_h
			dw_dy := (g.curl_abs[ix(i, j + 1)] - g.curl_abs[ix(i, j - 1)]) * half_inv_h
			mag := sqrt_f64(dw_dx * dw_dx + dw_dy * dw_dy)
			if mag > 1e-8 {
				nx := dw_dx / mag
				ny := dw_dy / mag
				w := g.curl[ix(i, j)]
				// F_conf = eps * h * (N x omega) -> fx = eps*h*(ny*w), fy = eps*h*(-nx*w)
				g.u[ix(i, j)] += dt * eps * h * (ny * w)
				g.v[ix(i, j)] += dt * eps * h * (-nx * w)
			}
		}
	}
}
