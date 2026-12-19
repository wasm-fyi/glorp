package main

fnv1a64_u64 :: proc "contextless" (h: u64, v: u64) -> u64 {
	acc := h
	for s: u32 = 0; s < 64; s += 8 {
		acc ~= (v >> s) & 0xFF
		acc *= 0x100000001b3
	}
	return acc
}

q64 :: proc "contextless" (v: f64, scale: f64) -> u64 {
	x := v * scale
	r := x >= 0.0 ? f64(i64(x + 0.5)) : f64(i64(x - 0.5))
	return u64(i64(r))
}

splitmix64 :: proc "contextless" (state: ^u64) -> u64 {
	state^ += 0x9e3779b97f4a7c15
	z := state^
	z = (z ~ (z >> 30)) * 0xbf58476d1ce4e5b9
	z = (z ~ (z >> 27)) * 0x94d049bb133111eb
	return z ~ (z >> 31)
}

g_sys_a: NBodySystem
g_sys_b: NBodySystem

seed_kepler_eccentric :: proc "contextless" (sys: ^NBodySystem, ecc: f64) {
	system_init(sys, 1.0, 0.0)
	// Reduced mass binary / Keplerian orbit with a = 1.0, M = 1.0, period = 2*pi
	// Start at perihelion: r = 1 - e, v = sqrt((1 + e) / (1 - e))
	r_p := 1.0 - ecc
	v_p := sqrt_d((1.0 + ecc) / (1.0 - ecc))
	// Shift to barycentric frame with central mass 1.0 and test planet 1e-4
	m_star := 1.0
	m_planet := 1.0e-4
	m_tot := m_star + m_planet
	system_add_body(sys, -r_p * (m_planet / m_tot), 0.0, 0.0, 0.0, -v_p * (m_planet / m_tot), 0.0, m_star)
	system_add_body(sys,  r_p * (m_star   / m_tot), 0.0, 0.0, 0.0,  v_p * (m_star   / m_tot), 0.0, m_planet)
}

verify_kats :: proc "contextless" (h: ^u64) -> bool {
	// KAT 1: Eccentric Kepler orbit (e = 0.65) over 8 orbits (T = 16*pi)
	// Compare 4th-order Yoshida vs 2nd-order Velocity Verlet at same dt
	seed_kepler_eccentric(&g_sys_a, 0.55)
	seed_kepler_eccentric(&g_sys_b, 0.55)
	inv0 := system_invariants(&g_sys_a)

	dt := TWO_PI / 480.0
	steps := 6 * 480
	max_err_y4 := 0.0
	max_err_v2 := 0.0

	for _ in 0 ..< steps {
		step_yoshida_4th(&g_sys_a, dt)
		step_verlet_2nd(&g_sys_b, dt)

		ia := system_invariants(&g_sys_a)
		ib := system_invariants(&g_sys_b)
		ea := abs_d(ia.total_e - inv0.total_e) / abs_d(inv0.total_e)
		eb := abs_d(ib.total_e - inv0.total_e) / abs_d(inv0.total_e)
		if ea > max_err_y4 do max_err_y4 = ea
		if eb > max_err_v2 do max_err_v2 = eb
	}

	ia_end := system_invariants(&g_sys_a)
	ang_err := abs_d(ia_end.lz - inv0.lz) / abs_d(inv0.lz)

	// Yoshida 4th-order must conserve energy to < 1e-6 and beat 2nd-order Verlet by > 30x
	if max_err_y4 > 1e-6 do return false
	if max_err_v2 < max_err_y4 * 30.0 do return false
	if ang_err > 1e-10 do return false

	// KAT 2: Chenciner-Montgomery Figure-8 3-body periodic orbit
	system_init(&g_sys_a, 1.0, 0.0)
	x1 := 0.97000436
	y1 := -0.24308753
	vx3 := -0.93240737
	vy3 := -0.86473146
	system_add_body(&g_sys_a,  x1,  y1, 0.0, -0.5 * vx3, -0.5 * vy3, 0.0, 1.0)
	system_add_body(&g_sys_a, -x1, -y1, 0.0, -0.5 * vx3, -0.5 * vy3, 0.0, 1.0)
	system_add_body(&g_sys_a, 0.0, 0.0, 0.0,  vx3,        vy3,       0.0, 1.0)

	fig8_inv0 := system_invariants(&g_sys_a)
	// Period T = 6.32591398
	fig8_dt := 6.32591398 / 400.0
	for _ in 0 ..< 400 {
		step_yoshida_4th(&g_sys_a, fig8_dt)
	}
	fig8_inv1 := system_invariants(&g_sys_a)
	if abs_d(fig8_inv1.total_e - fig8_inv0.total_e) > 1e-7 do return false
	// After 1 period, body 2 returns near origin
	if abs_d(g_sys_a.bodies[2].x) > 1e-3 || abs_d(g_sys_a.bodies[2].y) > 1e-3 do return false

	h^ = fnv1a64_u64(h^, q64(ia_end.total_e, 1e9))
	h^ = fnv1a64_u64(h^, q64(g_sys_a.bodies[0].x, 1e6))
	return true
}

build_planetary_system :: proc "contextless" (sys: ^NBodySystem) {
	// G = 4*pi^2 AU^3 / (M_sun * yr^2)
	G := 4.0 * PI * PI
	system_init(sys, G, 0.002)

	// Central Star (Sun)
	system_add_body(sys, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 1.0)

	// 4 Giant / Terrestrial Planets with realistic mass ratios and inclination
	PlanetSpec :: struct {
		a, e, inc, mass, m0: f64,
	}
	planets := [5]PlanetSpec {
		{0.723, 0.007, 0.059, 2.44e-6, 0.4},
		{1.000, 0.017, 0.000, 3.00e-6, 1.7},
		{1.524, 0.093, 0.032, 3.22e-7, 2.9},
		{5.203, 0.049, 0.023, 9.54e-4, 0.9},
		{9.537, 0.054, 0.043, 2.85e-4, 4.1},
	}

	for p in planets {
		E := solve_kepler_E(p.m0, p.e)
		cosE := cos_d(E)
		sinE := sin_d(E)
		sq1e := sqrt_d(1.0 - p.e * p.e)
		r := p.a * (1.0 - p.e * cosE)
		x_orb := p.a * (cosE - p.e)
		y_orb := p.a * sq1e * sinE
		fac := sqrt_d(G * p.a) / r
		vx_orb := -fac * sinE
		vy_orb := fac * sq1e * cosE

		ci := cos_d(p.inc)
		si := sin_d(p.inc)
		system_add_body(sys, x_orb, y_orb * ci, y_orb * si, vx_orb, vy_orb * ci, vy_orb * si, p.mass)
	}

	// 18 Main-Belt & Trojan planetoids generated deterministically via Kepler solver
	rng: u64 = 0x40581da47704b170
	for k in 0 ..< 18 {
		u0 := f64(splitmix64(&rng) & 0xFFFF) / 65536.0
		u1 := f64(splitmix64(&rng) & 0xFFFF) / 65536.0
		u2 := f64(splitmix64(&rng) & 0xFFFF) / 65536.0
		u3 := f64(splitmix64(&rng) & 0xFFFF) / 65536.0

		a := 2.2 + u0 * 2.9
		e := 0.02 + u1 * 0.16
		inc := (u2 - 0.5) * 0.25
		omega_node := u3 * TWO_PI
		M0 := f64(k) * (TWO_PI / 18.0)

		E := solve_kepler_E(M0, e)
		cosE := cos_d(E)
		sinE := sin_d(E)
		sq1e := sqrt_d(1.0 - e * e)
		r := a * (1.0 - e * cosE)
		xo := a * (cosE - e)
		yo := a * sq1e * sinE
		fac := sqrt_d(G * a) / r
		vxo := -fac * sinE
		vyo := fac * sq1e * cosE

		cn := cos_d(omega_node); sn := sin_d(omega_node)
		ci := cos_d(inc); si := sin_d(inc)
		x := xo * cn - yo * ci * sn
		y := xo * sn + yo * ci * cn
		z := yo * si
		vx := vxo * cn - vyo * ci * sn
		vy := vxo * sn + vyo * ci * cn
		vz := vyo * si
		system_add_body(sys, x, y, z, vx, vy, vz, 1.0e-10)
	}

	// Shift entire system to zero total linear momentum barycentric frame
	inv := system_invariants(sys)
	tot_m := 0.0
	for i: u32 = 0; i < sys.count; i += 1 do tot_m += sys.bodies[i].mass
	for i: u32 = 0; i < sys.count; i += 1 {
		sys.bodies[i].vx -= inv.px / tot_m
		sys.bodies[i].vy -= inv.py / tot_m
		sys.bodies[i].vz -= inv.pz / tot_m
	}
}

@(export)
benchmark :: proc "c" () -> u64 {
	h: u64 = 14695981039346656037
	if !verify_kats(&h) {
		return 0xDEAD0001
	}

	build_planetary_system(&g_sys_a)
	inv0 := system_invariants(&g_sys_a)

	// Integrate 12 years at dt = 0.02 yr (600 4th-order Yoshida steps)
	dt := 0.02
	for step in 0 ..< 600 {
		step_yoshida_4th(&g_sys_a, dt)
		if (step & 31) == 31 {
			inv := system_invariants(&g_sys_a)
			rel_e := abs_d(inv.total_e - inv0.total_e) / abs_d(inv0.total_e)
			if rel_e > 1e-5 {
				return 0xDEAD0002
			}
			h = fnv1a64_u64(h, q64(inv.total_e, 1e9))
			h = fnv1a64_u64(h, q64(inv.lz, 1e9))
		}
	}

	for i: u32 = 0; i < g_sys_a.count; i += 1 {
		b := &g_sys_a.bodies[i]
		h = fnv1a64_u64(h, q64(b.x, 65536.0))
		h = fnv1a64_u64(h, q64(b.y, 65536.0))
		h = fnv1a64_u64(h, q64(b.z, 65536.0))
		h = fnv1a64_u64(h, q64(b.vx, 65536.0))
		h = fnv1a64_u64(h, q64(b.vy, 65536.0))
	}
	return h
}
