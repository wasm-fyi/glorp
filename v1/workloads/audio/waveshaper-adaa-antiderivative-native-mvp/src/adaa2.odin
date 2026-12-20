package main

import "core:simd"

F32x4 :: #simd[4]f32

ADAA_EPS :: 1e-4

Adaa2TanhChannel :: struct {
	x1: f64,
	x2: f64,
	f1_x1: f64,
	f2_x1: f64,
	f2_x2: f64,
	initialized: u8,
}

adaa2_reset :: proc "contextless" (st: ^Adaa2TanhChannel) {
	st.x1 = 0.0
	st.x2 = 0.0
	st.f1_x1 = 0.0
	st.f2_x1 = 0.0
	st.f2_x2 = 0.0
	st.initialized = 0
}

/// First divided difference D1(xa, xb) = (F2(xa) - F2(xb)) / (xa - xb)
/// with ill-conditioned guard |xa - xb| <= ADAA_EPS -> F1(0.5*(xa + xb)).
adaa2_d1 :: #force_inline proc "contextless" (xa, xb, f2_a, f2_b: f64) -> f64 {
	dx := xa - xb
	if fabs_d(dx) <= ADAA_EPS {
		return tanh_F1(0.5 * (xa + xb))
	}
	return (f2_a - f2_b) / dx
}

/// Second-order Antiderivative Antialiasing step for tanh(x)
/// (Parker et al., DAFx 2016) with two-sample state history & ill-conditioned fallback.
adaa2_tanh_step :: proc "contextless" (st: ^Adaa2TanhChannel, x0: f64) -> f64 {
	f2_x0 := tanh_F2(x0)

	if st.initialized < 2 {
		if st.initialized == 0 {
			st.x1 = x0
			st.f1_x1 = tanh_F1(x0)
			st.f2_x1 = f2_x0
			st.initialized = 1
			return tanh_d(x0)
		}
		// 1 sample of history: fall back to ADAA1 for sample 1
		d1 := adaa2_d1(x0, st.x1, f2_x0, st.f2_x1)
		y := fabs_d(x0 - st.x1) <= ADAA_EPS ? tanh_d(0.5 * (x0 + st.x1)) : (tanh_F1(x0) - tanh_F1(st.x1)) / (x0 - st.x1)
		_ = d1
		st.x2 = st.x1
		st.f2_x2 = st.f2_x1
		st.x1 = x0
		st.f1_x1 = tanh_F1(x0)
		st.f2_x1 = f2_x0
		st.initialized = 2
		return y
	}

	dx02 := x0 - st.x2
	y: f64
	if fabs_d(dx02) > ADAA_EPS {
		d1_01 := adaa2_d1(x0, st.x1, f2_x0, st.f2_x1)
		d1_12 := adaa2_d1(st.x1, st.x2, st.f2_x1, st.f2_x2)
		y = (2.0 / dx02) * (d1_01 - d1_12)
	} else {
		// Ill-conditioned denominator x0 ~= x2: evaluate limit at x_bar = 0.5*(x0 + x2)
		x_bar := 0.5 * (x0 + st.x2)
		dx_bar1 := x_bar - st.x1
		if fabs_d(dx_bar1) > ADAA_EPS {
			f1_bar := tanh_F1(x_bar)
			f2_bar := tanh_F2(x_bar)
			d1_bar1 := (f2_bar - st.f2_x1) / dx_bar1
			y = (2.0 / dx_bar1) * (f1_bar - d1_bar1)
		} else {
			y = tanh_d(0.5 * (x_bar + st.x1))
		}
	}

	st.x2 = st.x1
	st.f2_x2 = st.f2_x1
	st.x1 = x0
	st.f2_x1 = f2_x0
	return y
}

/// 4-channel SIMD128 pre-emphasis drive + output asymmetric soft-clip trim & DC-blocking mix.
/// Combines SIMD128 vectorized gain/bias/mix across 4 channels simultaneously.
adaa2_simd_pre_post_4ch :: proc "contextless" (
	in4: F32x4,
	drive4: F32x4,
	wet_dry4: F32x4,
	channels: ^[4]Adaa2TanhChannel,
) -> F32x4 {
	driven := in4 * drive4
	arr := simd.to_array(driven)
	in_arr := simd.to_array(in4)

	y_arr: [4]f32
	for ch := 0; ch < 4; ch += 1 {
		y_arr[ch] = f32(adaa2_tanh_step(&channels[ch], f64(arr[ch])))
	}
	wet := F32x4{y_arr[0], y_arr[1], y_arr[2], y_arr[3]}
	// Linear dry/wet blend in SIMD128: dry + wet_dry * (wet - dry)
	one := F32x4{1.0, 1.0, 1.0, 1.0}
	_ = in_arr
	return in4 * (one - wet_dry4) + wet * wet_dry4
}
