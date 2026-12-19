package main

import "core:simd"

MAX_BLOCK :: 512
MAX_LPC_ORDER :: 12
QLP_PRECISION :: 12
MAX_PART_ORDER :: 4
MAX_PARTITIONS :: 1 << MAX_PART_ORDER

F32x4 :: #simd[4]f32
I32x4 :: #simd[4]i32

// Pure polynomial cos(x) over [0, 2*PI] for deterministic Hann windowing.
cos_approx :: proc "contextless" (x_in: f32) -> f32 {
	PI :: f32(3.14159265358979323846)
	TWO_PI :: f32(6.28318530717958647692)
	x := x_in
	for x > PI {
		x -= TWO_PI
	}
	for x < -PI {
		x += TWO_PI
	}
	// Fold into [-PI/2, PI/2]
	sign: f32 = 1.0
	if x > PI * 0.5 {
		x = PI - x
		sign = -1.0
	} else if x < -PI * 0.5 {
		x = -PI - x
		sign = -1.0
	}
	x2 := x * x
	c := 1.0 + x2 * (-0.5 + x2 * (0.041666667 + x2 * (-0.0013888889 + x2 * 0.000024801587)))
	return sign * c
}

init_hann_window :: proc "contextless" (win: ^[MAX_BLOCK]f32, n: int) {
	TWO_PI :: f32(6.28318530717958647692)
	inv_nm1 := 1.0 / f32(n - 1)
	for i := 0; i < n; i += 1 {
		win[i] = 0.5 * (1.0 - cos_approx(TWO_PI * f32(i) * inv_nm1))
	}
}

// Compute windowed float signal and SIMD128 autocorrelation lags 0..max_order.
compute_autocorrelation :: proc "contextless" (
	samples: []i32,
	win: ^[MAX_BLOCK]f32,
	wsig: ^[MAX_BLOCK + 8]f32,
	autoc: ^[MAX_LPC_ORDER + 1]f32,
	max_order: int,
) {
	n := len(samples)
	// Convert i32 PCM to f32 and apply Hann window via SIMD128
	for i := 0; i < n; i += 4 {
		vi := I32x4{samples[i], samples[i + 1], samples[i + 2], samples[i + 3]}
		vf := F32x4{f32(simd.extract(vi, 0)), f32(simd.extract(vi, 1)), f32(simd.extract(vi, 2)), f32(simd.extract(vi, 3))}
		vw := F32x4{win[i], win[i + 1], win[i + 2], win[i + 3]}
		prod := vf * vw
		arr := simd.to_array(prod)
		wsig[i + 0] = arr[0]
		wsig[i + 1] = arr[1]
		wsig[i + 2] = arr[2]
		wsig[i + 3] = arr[3]
	}
	for i := n; i < n + 8; i += 1 {
		wsig[i] = 0.0
	}

	// Lag autocorrelation r[k] = sum_{i=0..n-1-k} wsig[i] * wsig[i+k] using 4-lane F32x4 MAC
	for lag := 0; lag <= max_order; lag += 1 {
		acc := F32x4{0, 0, 0, 0}
		limit := n - lag
		i := 0
		for ; i + 4 <= limit; i += 4 {
			a := F32x4{wsig[i], wsig[i + 1], wsig[i + 2], wsig[i + 3]}
			b := F32x4{wsig[i + lag], wsig[i + lag + 1], wsig[i + lag + 2], wsig[i + lag + 3]}
			acc += a * b
		}
		arr := simd.to_array(acc)
		sum := arr[0] + arr[1] + arr[2] + arr[3]
		for ; i < limit; i += 1 {
			sum += wsig[i] * wsig[i + lag]
		}
		autoc[lag] = sum
	}
}

// Levinson-Durbin recursion producing LPC coefficients for orders 1..max_order.
levinson_durbin :: proc "contextless" (
	autoc: ^[MAX_LPC_ORDER + 1]f32,
	lpc: ^[MAX_LPC_ORDER][MAX_LPC_ORDER]f32,
	err_out: ^[MAX_LPC_ORDER + 1]f32,
	max_order: int,
) -> int {
	if autoc[0] <= 1e-6 {
		return 0
	}
	err := autoc[0]
	err_out[0] = err
	best_order := 0

	prev: [MAX_LPC_ORDER]f32
	curr: [MAX_LPC_ORDER]f32

	for i := 0; i < max_order; i += 1 {
		r := autoc[i + 1]
		for j := 0; j < i; j += 1 {
			r -= prev[j] * autoc[i - j]
		}
		if err <= 1e-6 {
			break
		}
		k := r / err
		if k > 0.999 {
			k = 0.999
		} else if k < -0.999 {
			k = -0.999
		}
		curr[i] = k
		for j := 0; j < i; j += 1 {
			curr[j] = prev[j] - k * prev[i - 1 - j]
		}
		err *= (1.0 - k * k)
		err_out[i + 1] = err
		for j := 0; j <= i; j += 1 {
			prev[j] = curr[j]
			lpc[i][j] = curr[j]
		}
		best_order = i + 1
	}
	return best_order
}

// Quantize LPC float coefficients into signed 12-bit QLP integers and compute shift.
quantize_lpc_coeffs :: proc "contextless" (
	coeffs: []f32,
	order: int,
	qlp: ^[MAX_LPC_ORDER]i32,
) -> (shift: int, ok: bool) {
	max_abs: f32 = 0.0
	for i := 0; i < order; i += 1 {
		v := coeffs[i]
		if v < 0 {
			v = -v
		}
		if v > max_abs {
			max_abs = v
		}
	}
	if max_abs < 1e-9 {
		for i := 0; i < order; i += 1 {
			qlp[i] = 0
		}
		return 0, true
	}

	// Find largest shift in [0, 15] such that max_abs * 2^shift < 2^(QLP_PRECISION - 1) - 1
	limit := f32((1 << (QLP_PRECISION - 1)) - 2)
	s := 15
	for s > 0 {
		scale := f32(i32(1) << u32(s))
		if max_abs * scale <= limit {
			break
		}
		s -= 1
	}
	scale := f32(i32(1) << u32(s))

	// Saturating float-to-int quantization using SIMD clamp + i32 conversion
	max_q := f32((1 << (QLP_PRECISION - 1)) - 1)
	min_q := -f32(1 << (QLP_PRECISION - 1))
	i := 0
	for ; i + 4 <= order; i += 4 {
		vc := F32x4{coeffs[i], coeffs[i + 1], coeffs[i + 2], coeffs[i + 3]} * F32x4{scale, scale, scale, scale}
		// Round half away from zero
		half := F32x4{0.5, 0.5, 0.5, 0.5}
		neg_half := F32x4{-0.5, -0.5, -0.5, -0.5}
		zero := F32x4{0, 0, 0, 0}
		adj := simd.select(simd.lanes_ge(vc, zero), vc + half, vc + neg_half)
		clamped := simd.clamp(adj, F32x4{min_q, min_q, min_q, min_q}, F32x4{max_q, max_q, max_q, max_q})
		arr := simd.to_array(clamped)
		qlp[i + 0] = i32(arr[0])
		qlp[i + 1] = i32(arr[1])
		qlp[i + 2] = i32(arr[2])
		qlp[i + 3] = i32(arr[3])
	}
	for ; i < order; i += 1 {
		v := coeffs[i] * scale
		v = v + 0.5 if v >= 0.0 else v - 0.5
		if v > max_q {
			v = max_q
		} else if v < min_q {
			v = min_q
		}
		qlp[i] = i32(v)
	}
	return s, true
}

// Compute FLAC FIXED predictor residuals for orders 0..4.
compute_fixed_residual :: proc "contextless" (samples: []i32, order: int, res: []i32) {
	n := len(samples)
	switch order {
	case 0:
		for i := 0; i < n; i += 1 {
			res[i] = samples[i]
		}
	case 1:
		for i := 1; i < n; i += 1 {
			res[i - 1] = samples[i] - samples[i - 1]
		}
	case 2:
		for i := 2; i < n; i += 1 {
			res[i - 2] = samples[i] - 2 * samples[i - 1] + samples[i - 2]
		}
	case 3:
		for i := 3; i < n; i += 1 {
			res[i - 3] = samples[i] - 3 * samples[i - 1] + 3 * samples[i - 2] - samples[i - 3]
		}
	case 4:
		for i := 4; i < n; i += 1 {
			res[i - 4] = samples[i] - 4 * samples[i - 1] + 6 * samples[i - 2] - 4 * samples[i - 3] + samples[i - 4]
		}
	}
}

// Compute FLAC LPC predictor residuals for given order and quantized coefficients.
compute_lpc_residual :: proc "contextless" (
	samples: []i32,
	order: int,
	qlp: ^[MAX_LPC_ORDER]i32,
	shift: int,
	res: []i32,
) {
	n := len(samples)
	sh := u32(shift)
	for i := order; i < n; i += 1 {
		sum: i64 = 0
		for j := 0; j < order; j += 1 {
			sum += i64(qlp[j]) * i64(samples[i - 1 - j])
		}
		pred := i32(sum >> sh)
		res[i - order] = samples[i] - pred
	}
}

// Compute exact Rice bit length for a slice of residuals with parameter k.
rice_partition_bits :: proc "contextless" (res: []i32, k: u32) -> u32 {
	bits: u32 = 4 // Rice parameter header (4 bits)
	for i := 0; i < len(res); i += 1 {
		r := res[i]
		u := u32(r << 1) if r >= 0 else u32((-r << 1) - 1)
		q := u >> k
		bits += q + 1 + k
	}
	return bits
}

// Choose optimal partition order (0..MAX_PART_ORDER) and per-partition Rice k (0..14).
choose_best_rice :: proc "contextless" (
	res: []i32,
	block_size: int,
	pred_order: int,
	params_out: ^[MAX_PARTITIONS]u32,
) -> (best_porder: int, total_bits: u32) {
	best_porder = 0
	total_bits = ~u32(0)
	tmp_params: [MAX_PARTITIONS]u32

	for porder := 0; porder <= MAX_PART_ORDER; porder += 1 {
		num_parts := 1 << u32(porder)
		part_len := block_size >> u32(porder)
		if part_len <= pred_order {
			break
		}
		if (block_size & (num_parts - 1)) != 0 {
			continue
		}

		bits: u32 = 2 + 4 // coding method (2 bits) + partition order (4 bits)
		res_idx := 0
		for p := 0; p < num_parts; p += 1 {
			cnt := part_len - pred_order if p == 0 else part_len
			slice := res[res_idx : res_idx + cnt]
			res_idx += cnt

			// Mean absolute residual estimate for initial k
			sum_abs: u64 = 0
			for j := 0; j < cnt; j += 1 {
				v := slice[j]
				sum_abs += u64(-v if v < 0 else v)
			}
			mean := sum_abs / u64(cnt)
			k_est: u32 = 0
			m := mean
			for m > 0 && k_est < 14 {
				k_est += 1
				m >>= 1
			}

			// Search k in [k_est-1, k_est+1] clamped to [0, 14]
			best_k := k_est
			best_pbits := rice_partition_bits(slice, k_est)
			if k_est > 0 {
				b_lo := rice_partition_bits(slice, k_est - 1)
				if b_lo < best_pbits {
					best_pbits = b_lo
					best_k = k_est - 1
				}
			}
			if k_est < 14 {
				b_hi := rice_partition_bits(slice, k_est + 1)
				if b_hi < best_pbits {
					best_pbits = b_hi
					best_k = k_est + 1
				}
			}
			tmp_params[p] = best_k
			bits += best_pbits
		}

		if bits < total_bits {
			total_bits = bits
			best_porder = porder
			for p := 0; p < num_parts; p += 1 {
				params_out[p] = tmp_params[p]
			}
		}
	}
	return best_porder, total_bits
}
