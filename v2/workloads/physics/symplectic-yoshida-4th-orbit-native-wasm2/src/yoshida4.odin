package main

// Exact 4th-order Yoshida symplectic composition coefficients (Yoshida 1990)
// cbrt(2) = 1.2599210498948731647672106
// w0 = -cbrt(2) / (2 - cbrt(2)) = -1.70241438391931522238
// w1 =  1       / (2 - cbrt(2)) =  1.35120719195965761119
YOSHIDA_W0 :: -1.70241438391931522238
YOSHIDA_W1 ::  1.35120719195965761119

YOSHIDA_C1 :: YOSHIDA_W1 * 0.5
YOSHIDA_C2 :: (YOSHIDA_W0 + YOSHIDA_W1) * 0.5
YOSHIDA_C3 :: YOSHIDA_C2
YOSHIDA_C4 :: YOSHIDA_C1

YOSHIDA_D1 :: YOSHIDA_W1
YOSHIDA_D2 :: YOSHIDA_W0
YOSHIDA_D3 :: YOSHIDA_W1

// 7-stage drift-kick-drift-kick-drift-kick-drift schedule
DRIFT_COEFFS :: [4]f64{YOSHIDA_C1, YOSHIDA_C2, YOSHIDA_C3, YOSHIDA_C4}
KICK_COEFFS  :: [3]f64{YOSHIDA_D1, YOSHIDA_D2, YOSHIDA_D3}

drift_stage :: proc "contextless" (sys: ^NBodySystem, h: f64) {
	n := sys.count
	for i: u32 = 0; i < n; i += 1 {
		b := &sys.bodies[i]
		b.x += b.vx * h
		b.y += b.vy * h
		b.z += b.vz * h
	}
}

kick_stage :: proc "contextless" (sys: ^NBodySystem, h: f64) {
	system_compute_accel(sys)
	n := sys.count
	for i: u32 = 0; i < n; i += 1 {
		b := &sys.bodies[i]
		b.vx += b.ax * h
		b.vy += b.ay * h
		b.vz += b.az * h
	}
}

step_yoshida_4th :: proc "contextless" (sys: ^NBodySystem, dt: f64) {
	drift_c := DRIFT_COEFFS
	kick_d := KICK_COEFFS
	// Stage 1: Drift c1
	drift_stage(sys, drift_c[0] * dt)
	// Stages 2..6: alternating Kick d_k, Drift c_{k+1}
	for k in 0 ..< 3 {
		kick_stage(sys, kick_d[k] * dt)
		drift_stage(sys, drift_c[k + 1] * dt)
	}
}
