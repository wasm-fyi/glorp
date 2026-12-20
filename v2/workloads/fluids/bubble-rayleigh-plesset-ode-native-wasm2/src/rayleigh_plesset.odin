package main

PI :: 3.14159265358979323846
TWO_PI :: 6.28318530717958647692

// Pure contextless range-reduced sin(x) for MVP Wasm (zero host imports)
sin_f64 :: proc "contextless" (x_in: f64) -> f64 {
	// Reduce to [-PI, PI]
	k := i64(x_in / TWO_PI + (x_in >= 0.0 ? 0.5 : -0.5))
	x := x_in - f64(k) * TWO_PI
	if x > PI * 0.5 {
		x = PI - x
	} else if x < -PI * 0.5 {
		x = -PI - x
	}
	x2 := x * x
	return x * (1.0 + x2 * (-1.0/6.0 + x2 * (1.0/120.0 + x2 * (-1.0/5040.0 +
	       x2 * (1.0/362880.0 - x2 / 39916800.0)))))
}

// Pure contextless exp(x) for MVP Wasm
exp_f64 :: proc "contextless" (x: f64) -> f64 {
	if x < -60.0 do return 0.0
	if x > 60.0 do return 1.1420073898156842e26
	INV_LN2 :: 1.4426950408889634
	LN2     :: 0.6931471805599453
	k := int(x >= 0.0 ? x * INV_LN2 + 0.5 : x * INV_LN2 - 0.5)
	r := x - f64(k) * LN2
	p := 1.0 + r * (1.0 + r * (0.5 + r * (0.16666666666666666 +
	     r * (0.041666666666666664 + r * (0.008333333333333333 +
	     r * (0.001388888888888889 + r * 0.0001984126984126984))))))
	bits := u64(1023 + k) << 52
	return p * (transmute(f64)bits)
}

// Pure contextless ln(x) for x > 0
ln_f64 :: proc "contextless" (x: f64) -> f64 {
	if x <= 0.0 do return -1e30
	bits := transmute(u64)x
	exp_bits := int((bits >> 52) & 0x7FF) - 1023
	mant_bits := (bits & 0x000F_FFFF_FFFF_FFFF) | (u64(1023) << 52)
	m := transmute(f64)mant_bits
	if m > 1.4142135623730951 {
		m *= 0.5
		exp_bits += 1
	}
	u := (m - 1.0) / (m + 1.0)
	u2 := u * u
	series := 2.0 * u * (1.0 + u2 * (1.0/3.0 + u2 * (1.0/5.0 + u2 * (1.0/7.0 + u2 * (1.0/9.0 + u2 * (1.0/11.0))))))
	LN2 :: 0.6931471805599453
	return f64(exp_bits) * LN2 + series
}

pow_f64 :: proc "contextless" (base: f64, exp: f64) -> f64 {
	return exp_f64(exp * ln_f64(base))
}

sqrt_f64 :: proc "contextless" (x: f64) -> f64 {
	if x <= 0.0 do return 0.0
	// Bitwise initial guess + 4 Newton-Raphson iterations
	bits := transmute(u64)x
	guess := transmute(f64)((bits >> 1) + 0x1ff8_0000_0000_0000)
	for _ in 0..<5 {
		guess = 0.5 * (guess + x / guess)
	}
	return guess
}

BubbleParams :: struct {
	r0:    f64, // equilibrium radius (m)
	rho:   f64, // liquid density (kg/m^3)
	sigma: f64, // surface tension (N/m)
	mu:    f64, // dynamic viscosity (Pa*s)
	p0:    f64, // ambient pressure (Pa)
	pv:    f64, // vapor pressure (Pa)
	pa:    f64, // acoustic driving amplitude (Pa)
	freq:  f64, // acoustic frequency (Hz)
	gamma: f64, // polytropic exponent
	pg0:   f64, // equilibrium gas pressure inside bubble
}

BubbleState :: struct {
	r: f64,
	v: f64, // dR/dt
}

BubbleSummary :: struct {
	r_min:         f64,
	r_max:         f64,
	v_peak:        f64,
	p_collapse:    f64,
	final_r:       f64,
	final_v:       f64,
	accepted_steps: u64,
	rejected_steps: u64,
}

rp_rhs :: proc "contextless" (p: ^BubbleParams, t: f64, s: BubbleState) -> BubbleState {
	r := s.r
	if r < p.r0 * 0.05 do r = p.r0 * 0.05
	v := s.v

	p_inf := p.p0 - p.pa * sin_f64(TWO_PI * p.freq * t)
	ratio := p.r0 / r
	p_gas := p.pg0 * pow_f64(ratio, 3.0 * p.gamma)
	p_wall := p_gas + p.pv - (2.0 * p.sigma) / r - (4.0 * p.mu * v) / r
	accel := ((p_wall - p_inf) / p.rho - 1.5 * v * v) / r
	return BubbleState{v, accel}
}

rk4_step :: proc "contextless" (p: ^BubbleParams, t: f64, s: BubbleState, dt: f64) -> BubbleState {
	k1 := rp_rhs(p, t, s)
	k2 := rp_rhs(p, t + 0.5*dt, BubbleState{s.r + 0.5*dt*k1.r, s.v + 0.5*dt*k1.v})
	k3 := rp_rhs(p, t + 0.5*dt, BubbleState{s.r + 0.5*dt*k2.r, s.v + 0.5*dt*k2.v})
	k4 := rp_rhs(p, t + dt,     BubbleState{s.r + dt*k3.r,     s.v + dt*k3.v})

	h6 := dt / 6.0
	return BubbleState{
		r = s.r + h6 * (k1.r + 2.0*(k2.r + k3.r) + k4.r),
		v = s.v + h6 * (k1.v + 2.0*(k2.v + k3.v) + k4.v),
	}
}

integrate_rayleigh_plesset :: proc "contextless" (
	p: ^BubbleParams,
	t_end: f64,
	checksum_in: u64,
) -> (BubbleSummary, u64) {
	checksum := checksum_in
	s := BubbleState{r = p.r0, v = 0.0}
	t: f64 = 0.0
	dt: f64 = 1.0e-8
	dt_min: f64 = 1.0e-13
	dt_max: f64 = 2.0e-7
	tol: f64 = 1.0e-6
	v_scale: f64 = 100.0

	sum := BubbleSummary{
		r_min = s.r,
		r_max = s.r,
		v_peak = 0.0,
		p_collapse = p.pg0,
	}

	sample_interval := t_end / 128.0
	next_sample_t := sample_interval

	for step_guard := 0; step_guard < 120000 && t < t_end; step_guard += 1 {
		if t + dt > t_end {
			dt = t_end - t
		}

		// Step-doubling adaptive RK4 error estimate
		full := rk4_step(p, t, s, dt)
		half1 := rk4_step(p, t, s, 0.5 * dt)
		half2 := rk4_step(p, t + 0.5 * dt, half1, 0.5 * dt)

		if half2.r <= p.r0 * 0.04 || full.r <= p.r0 * 0.04 {
			dt *= 0.25
			if dt < dt_min do dt = dt_min
			sum.rejected_steps += 1
			continue
		}

		err_r := (half2.r - full.r) / p.r0
		if err_r < 0.0 do err_r = -err_r
		err_v := (half2.v - full.v) / (v_scale + (s.v >= 0.0 ? s.v : -s.v))
		if err_v < 0.0 do err_v = -err_v
		err := err_r > err_v ? err_r : err_v

		if err <= tol || dt <= dt_min * 1.01 {
			// Accept Richardson-extrapolated 5th-order state
			s = BubbleState{
				r = half2.r + (half2.r - full.r) / 15.0,
				v = half2.v + (half2.v - full.v) / 15.0,
			}
			t += dt
			sum.accepted_steps += 1

			if s.r < sum.r_min do sum.r_min = s.r
			if s.r > sum.r_max do sum.r_max = s.r
			av := s.v >= 0.0 ? s.v : -s.v
			if av > sum.v_peak do sum.v_peak = av

			if t >= next_sample_t {
				checksum = (checksum ~ (transmute(u64)s.r)) * 0x100000001b3
				checksum = (checksum ~ (transmute(u64)s.v)) * 0x100000001b3
				next_sample_t += sample_interval
			}

			if err > 1e-16 {
				grow := 0.9 * sqrt_f64(sqrt_f64(tol / err))
				if grow > 2.0 do grow = 2.0
				if grow < 0.5 do grow = 0.5
				dt *= grow
			} else {
				dt *= 2.0
			}
			if dt > dt_max do dt = dt_max
		} else {
			shrink := 0.85 * sqrt_f64(sqrt_f64(tol / err))
			if shrink < 0.1 do shrink = 0.1
			if shrink > 0.5 do shrink = 0.5
			dt *= shrink
			if dt < dt_min do dt = dt_min
			sum.rejected_steps += 1
		}
	}

	sum.p_collapse = p.pg0 * pow_f64(p.r0 / sum.r_min, 3.0 * p.gamma)
	sum.final_r = s.r
	sum.final_v = s.v
	return sum, checksum
}
