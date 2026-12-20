package main

jacobi_linear_solve :: proc "contextless" (b: int, x, x0, tmp: ^[N_CELLS]f64, a, c: f64, iters: int) {
	inv_c := 1.0 / c
	for it := 0; it < iters; it += 1 {
		for j := 1; j <= N_INT; j += 1 {
			for i := 1; i <= N_INT; i += 1 {
				id := ix(i, j)
				nb := x[ix(i - 1, j)] + x[ix(i + 1, j)] + x[ix(i, j - 1)] + x[ix(i, j + 1)]
				tmp[id] = (x0[id] + a * nb) * inv_c
			}
		}
		for j := 1; j <= N_INT; j += 1 {
			for i := 1; i <= N_INT; i += 1 {
				id := ix(i, j)
				x[id] = tmp[id]
			}
		}
		set_bnd(b, x)
	}
}

diffuse :: proc "contextless" (b: int, x, x0, tmp: ^[N_CELLS]f64, diff, dt: f64) {
	a := dt * diff * f64(N_INT) * f64(N_INT)
	jacobi_linear_solve(b, x, x0, tmp, a, 1.0 + 4.0 * a, 18)
}

advect :: proc "contextless" (b: int, d, d0, u, v: ^[N_CELLS]f64, dt: f64) {
	dt0 := dt * f64(N_INT)
	lim := f64(N_INT) + 0.5

	for j := 1; j <= N_INT; j += 1 {
		for i := 1; i <= N_INT; i += 1 {
			id := ix(i, j)
			x := f64(i) - dt0 * u[id]
			y := f64(j) - dt0 * v[id]

			if x < 0.5 do x = 0.5
			if x > lim do x = lim
			if y < 0.5 do y = 0.5
			if y > lim do y = lim

			i0 := int(x)
			i1 := i0 + 1
			j0 := int(y)
			j1 := j0 + 1

			s1 := x - f64(i0)
			s0 := 1.0 - s1
			t1 := y - f64(j0)
			t0 := 1.0 - t1

			d[id] = s0 * (t0 * d0[ix(i0, j0)] + t1 * d0[ix(i0, j1)]) +
			        s1 * (t0 * d0[ix(i1, j0)] + t1 * d0[ix(i1, j1)])
		}
	}
	set_bnd(b, d)
}

project :: proc "contextless" (u, v, p, div, tmp: ^[N_CELLS]f64) {
	half_h := 0.5 / f64(N_INT)
	half_inv_h := 0.5 * f64(N_INT)

	for j := 1; j <= N_INT; j += 1 {
		for i := 1; i <= N_INT; i += 1 {
			id := ix(i, j)
			div[id] = -half_h * (u[ix(i + 1, j)] - u[ix(i - 1, j)] + v[ix(i, j + 1)] - v[ix(i, j - 1)])
			p[id] = 0.0
		}
	}
	set_bnd(0, div)
	set_bnd(0, p)

	jacobi_linear_solve(0, p, div, tmp, 1.0, 4.0, 28)

	for j := 1; j <= N_INT; j += 1 {
		for i := 1; i <= N_INT; i += 1 {
			id := ix(i, j)
			u[id] -= half_inv_h * (p[ix(i + 1, j)] - p[ix(i - 1, j)])
			v[id] -= half_inv_h * (p[ix(i, j + 1)] - p[ix(i, j - 1)])
		}
	}
	set_bnd(1, u)
	set_bnd(2, v)
}

vel_step :: proc "contextless" (g: ^Fluid_Grid, visc, dt: f64) {
	add_source(&g.u, &g.u_prev, dt)
	add_source(&g.v, &g.v_prev, dt)
	apply_vorticity_confinement(g, 2.8, dt)

	for k := 0; k < N_CELLS; k += 1 {
		g.u_prev[k] = g.u[k]
		g.v_prev[k] = g.v[k]
	}
	diffuse(1, &g.u, &g.u_prev, &g.tmp, visc, dt)
	diffuse(2, &g.v, &g.v_prev, &g.tmp, visc, dt)

	project(&g.u, &g.v, &g.p, &g.div, &g.tmp)

	for k := 0; k < N_CELLS; k += 1 {
		g.u_prev[k] = g.u[k]
		g.v_prev[k] = g.v[k]
	}
	advect(1, &g.u, &g.u_prev, &g.u_prev, &g.v_prev, dt)
	advect(2, &g.v, &g.v_prev, &g.u_prev, &g.v_prev, dt)

	project(&g.u, &g.v, &g.p, &g.div, &g.tmp)
}

dens_step :: proc "contextless" (g: ^Fluid_Grid, diff, dt: f64) {
	add_source(&g.dens, &g.dens_prev, dt)
	for k := 0; k < N_CELLS; k += 1 {
		g.dens_prev[k] = g.dens[k]
	}
	diffuse(0, &g.dens, &g.dens_prev, &g.tmp, diff, dt)
	for k := 0; k < N_CELLS; k += 1 {
		g.dens_prev[k] = g.dens[k]
	}
	advect(0, &g.dens, &g.dens_prev, &g.u, &g.v, dt)
}
