package main

MAX_DIM :: 8
MAX_ORDER :: 5

Chem_System_Id :: enum {
	Robertson,
	Oregonator,
	Hires,
	Stratospheric_Ozone,
}

Solver_Stats :: struct {
	nsteps:   u32,
	nfevals:  u32,
	njevals:  u32,
	nlu:      u32,
	netf:     u32, // error test failures
	ncfn:     u32, // Newton convergence failures
	max_ord:  int,
}

Bdf_Solver :: struct {
	sys:          Chem_System_Id,
	dim:          int,
	t:            f64,
	h:            f64,
	h_min:        f64,
	h_max:        f64,
	h_scale:      f64,
	q:            int,
	q_wait:       int,
	rtol:         f64,
	atol:         f64,

	// Nordsieck history array: z[order_idx][dim]
	z:            [MAX_ORDER + 1][MAX_DIM]f64,
	// Working vectors
	y_cur:        [MAX_DIM]f64,
	f_cur:        [MAX_DIM]f64,
	ewt:          [MAX_DIM]f64,
	acn:          [MAX_DIM]f64, // accumulated Newton correction e_n
	acn_prev:     [MAX_DIM]f64, // previous step's correction for order q+1 estimate
	del:          [MAX_DIM]f64,
	f_pert:       [MAX_DIM]f64,

	// Jacobian J and Newton matrix M = I - gamma*h*J + LU workspace
	jac:          [MAX_DIM * MAX_DIM]f64,
	lu_mat:       [MAX_DIM * MAX_DIM]f64,
	piv:          [MAX_DIM]int,
	gamma_lu:     f64,
	j_cur:        bool,
	steps_since_j: int,

	stats:        Solver_Stats,
}
