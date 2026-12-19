package main

import "core:simd"

F32x4 :: #simd[4]f32

HILBERT_STAGES :: 6

// 6+6 stage equiripple all-pass Hilbert coefficients (20 Hz .. 23980 Hz @ 48 kHz, <0.2 deg phase error)
@(rodata)
HILBERT_A_C := [HILBERT_STAGES]f32{
	0.9993329337,
	0.9936217225,
	0.9761809653,
	0.9184810884,
	0.7381041741,
	0.3254255753,
}

@(rodata)
HILBERT_B_C := [HILBERT_STAGES]f32{
	0.9972861347,
	0.9873656540,
	0.9557566820,
	0.8517252771,
	0.5605602117,
	0.0977569734,
}

AllPass2Delay :: struct {
	c:  F32x4,
	x1: F32x4,
	x2: F32x4,
	y1: F32x4,
	y2: F32x4,
}

HilbertQuadratureBank :: struct {
	branch_a: [HILBERT_STAGES]AllPass2Delay, // Branch A (with 1-sample delay -> I)
	branch_b: [HILBERT_STAGES]AllPass2Delay, // Branch B (Q)
	a_z1:     F32x4,
	// Quadrature local oscillator phasor (cos, sin) per 4-channel lane
	lo_cos:   F32x4,
	lo_sin:   F32x4,
	rot_cos:  F32x4,
	rot_sin:  F32x4,
}

cos_poly :: proc "contextless" (x_in: f32) -> f32 {
	PI :: f32(3.14159265358979323846)
	TWO_PI :: f32(6.28318530717958647692)
	x := x_in
	for x > PI {
		x -= TWO_PI
	}
	for x < -PI {
		x += TWO_PI
	}
	sign: f32 = 1.0
	if x > PI * 0.5 {
		x = PI - x
		sign = -1.0
	} else if x < -PI * 0.5 {
		x = -PI - x
		sign = -1.0
	}
	x2 := x * x
	return sign * (1.0 + x2 * (-0.5 + x2 * (0.041666667 + x2 * (-0.0013888889 + x2 * 0.000024801587))))
}

sin_poly :: proc "contextless" (x_in: f32) -> f32 {
	PI :: f32(3.14159265358979323846)
	return cos_poly(x_in - PI * 0.5)
}

hilbert_init :: proc "contextless" (hb: ^HilbertQuadratureBank, shift_hz: [4]f32, fs: f32) {
	// Zero-fill state using bulk memory
	zero := F32x4{0, 0, 0, 0}
	for s := 0; s < HILBERT_STAGES; s += 1 {
		ca := HILBERT_A_C[s]
		cb := HILBERT_B_C[s]
		hb.branch_a[s] = AllPass2Delay{
			c = F32x4{ca, ca, ca, ca},
			x1 = zero, x2 = zero, y1 = zero, y2 = zero,
		}
		hb.branch_b[s] = AllPass2Delay{
			c = F32x4{cb, cb, cb, cb},
			x1 = zero, x2 = zero, y1 = zero, y2 = zero,
		}
	}
	hb.a_z1 = zero

	TWO_PI :: f32(6.28318530717958647692)
	rc: [4]f32
	rs: [4]f32
	for lane := 0; lane < 4; lane += 1 {
		w := TWO_PI * shift_hz[lane] / fs
		rc[lane] = cos_poly(w)
		rs[lane] = sin_poly(w)
	}
	hb.lo_cos = F32x4{1, 1, 1, 1}
	hb.lo_sin = F32x4{0, 0, 0, 0}
	hb.rot_cos = F32x4{rc[0], rc[1], rc[2], rc[3]}
	hb.rot_sin = F32x4{rs[0], rs[1], rs[2], rs[3]}
}

// Step 6-stage all-pass cascade for one 4-lane vector: H(z) = (c - z^-2) / (1 - c*z^-2).
step_allpass_branch :: proc "contextless" (stages: ^[HILBERT_STAGES]AllPass2Delay, x_in: F32x4) -> F32x4 {
	x := x_in
	for s := 0; s < HILBERT_STAGES; s += 1 {
		st := &stages[s]
		// y[n] = c * (x[n] + y[n-2]) - x[n-2]
		y := st.c * (x + st.y2) - st.x2
		st.x2 = st.x1
		st.x1 = x
		st.y2 = st.y1
		st.y1 = y
		x = y
	}
	return x
}

// Returns analytic quadrature pair (I, Q) -> multi-value Wasm return!
hilbert_split_iq :: proc "contextless" (hb: ^HilbertQuadratureBank, x: F32x4) -> (i_out: F32x4, q_out: F32x4) {
	// Branch A passes through all-pass cascade A + 1-sample delay
	a_raw := step_allpass_branch(&hb.branch_a, x)
	i_out = hb.a_z1
	hb.a_z1 = a_raw

	// Branch B passes through all-pass cascade B (already 90 deg shifted relative to delayed A)
	q_out = step_allpass_branch(&hb.branch_b, x)
	return i_out, q_out
}

// Modulate analytic (I + jQ) by complex oscillator to produce (USB, LSB) -> multi-value return!
ssb_modulate_step :: proc "contextless" (hb: ^HilbertQuadratureBank, x: F32x4, renorm: bool) -> (usb: F32x4, lsb: F32x4) {
	i_sig, q_sig := hilbert_split_iq(hb, x)

	c := hb.lo_cos
	s := hb.lo_sin
	// USB = Re((I + jQ)(cos + j sin)) = I*cos - Q*sin
	// LSB = Re((I + jQ)(cos - j sin)) = I*cos + Q*sin
	ic := i_sig * c
	qs := q_sig * s
	usb = ic - qs
	lsb = ic + qs

	// Advance complex local oscillator
	next_c := c * hb.rot_cos - s * hb.rot_sin
	next_s := s * hb.rot_cos + c * hb.rot_sin
	if renorm {
		// Fast Newton-Raphson unit-circle renormalization: 0.5 * (3 - r^2)
		r2 := next_c * next_c + next_s * next_s
		inv_r := F32x4{1.5, 1.5, 1.5, 1.5} - F32x4{0.5, 0.5, 0.5, 0.5} * r2
		next_c *= inv_r
		next_s *= inv_r
	}
	hb.lo_cos = next_c
	hb.lo_sin = next_s
	return usb, lsb
}
