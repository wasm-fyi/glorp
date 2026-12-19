package main

SERIES_LEN :: 1024
NUM_RS_LAGS :: 11
NUM_VR_LAGS :: 4

MarketRegime :: enum u32 {
	MEAN_REVERTING = 0,
	RANDOM_WALK    = 1,
	TRENDING       = 2,
}

RegimeReport :: struct {
	hurst:       f64,
	hurst_r2:    f64,
	vr:          [NUM_VR_LAGS]f64,
	z_homo:      [NUM_VR_LAGS]f64,
	z_hetero:    [NUM_VR_LAGS]f64,
	regime:      MarketRegime,
	mean_ret:    f64,
	ann_vol:     f64,
}

estimate_hurst_rs :: proc "contextless" (series: []f64, n_len: int) -> (f64, f64) {
	lags := [NUM_RS_LAGS]int{ 8, 12, 16, 24, 32, 48, 64, 96, 128, 192, 256 }
	log_n: [NUM_RS_LAGS]f64
	log_rs: [NUM_RS_LAGS]f64
	valid_cnt := 0

	for l_idx in 0 ..< NUM_RS_LAGS {
		b_len := lags[l_idx]
		num_blocks := n_len / b_len
		if num_blocks < 2 { continue }

		rs_sum := 0.0
		rs_cnt := 0
		for b in 0 ..< num_blocks {
			off := b * b_len
			mu := 0.0
			for i in 0 ..< b_len {
				mu += series[off + i]
			}
			mu /= f64(b_len)

			cum := 0.0
			min_z := 0.0
			max_z := 0.0
			ss := 0.0
			for i in 0 ..< b_len {
				dev := series[off + i] - mu
				cum += dev
				if cum < min_z || i == 0 { min_z = cum }
				if cum > max_z || i == 0 { max_z = cum }
				ss += dev * dev
			}
			std := sqrt_f64(ss / f64(b_len))
			if std > 1e-12 {
				rng := max_z - min_z
				rs_sum += rng / std
				rs_cnt += 1
			}
		}

		if rs_cnt > 0 {
			mean_rs := rs_sum / f64(rs_cnt)
			log_n[valid_cnt] = ln_f64(f64(b_len))
			log_rs[valid_cnt] = ln_f64(mean_rs)
			valid_cnt += 1
		}
	}

	if valid_cnt < 3 {
		return 0.5, 0.0
	}
	fit := fit_ols_line(log_n[:valid_cnt], log_rs[:valid_cnt], valid_cnt)
	return fit.slope, fit.r_squared
}

// Lo-MacKinlay (1988) overlapping Variance Ratio test with homoskedastic Z(q) and heteroskedasticity-consistent Z*(q)
compute_lo_mackinlay_vr :: proc "contextless" (series: []f64, n_len: int, rep: ^RegimeReport) {
	vr_lags := [NUM_VR_LAGS]int{ 2, 4, 8, 16 }

	mu := 0.0
	for i in 0 ..< n_len {
		mu += series[i]
	}
	mu /= f64(n_len)
	rep.mean_ret = mu

	// 1-period sample variance (N - 1 denominator)
	s1_num := 0.0
	for i in 0 ..< n_len {
		d := series[i] - mu
		s1_num += d * d
	}
	sigma1_sq := s1_num / f64(n_len - 1)
	rep.ann_vol = sqrt_f64(sigma1_sq * 252.0)

	if sigma1_sq <= 1e-18 {
		for k in 0 ..< NUM_VR_LAGS {
			rep.vr[k] = 1.0
			rep.z_homo[k] = 0.0
			rep.z_hetero[k] = 0.0
		}
		return
	}

	// Build prefix sum of returns for O(N) q-period overlapping sums
	// Wait: we can compute q-period sum with sliding window directly without extra buffer!
	denom_sq := s1_num * s1_num

	for k in 0 ..< NUM_VR_LAGS {
		q := vr_lags[k]
		fq := f64(q)
		fn := f64(n_len)

		// Overlapping q-period return variance with Lo-MacKinlay bias-adjustment m
		win_sum := 0.0
		for i in 0 ..< q {
			win_sum += series[i]
		}
		q_mean := fq * mu
		sq_num := 0.0
		d0 := win_sum - q_mean
		sq_num += d0 * d0
		for t := q; t < n_len; t += 1 {
			win_sum += series[t] - series[t - q]
			dq := win_sum - q_mean
			sq_num += dq * dq
		}
		m := fq * f64(n_len - q + 1) * (1.0 - fq / fn)
		sigma_q_sq := sq_num / m
		vr_q := sigma_q_sq / sigma1_sq
		rep.vr[k] = vr_q

		// Homoskedastic asymptotic variance phi(q) = 2*(2q - 1)*(q - 1) / (3*q*N)
		phi_homo := (2.0 * (2.0 * fq - 1.0) * (fq - 1.0)) / (3.0 * fq * fn)
		rep.z_homo[k] = (vr_q - 1.0) / sqrt_f64(phi_homo)

		// Heteroskedasticity-consistent asymptotic variance phi*(q) / N = (1/N) * sum_{j=1..q-1} (2*(q-j)/q)^2 * delta(j)
		phi_het := 0.0
		for j in 1 ..< q {
			num_j := 0.0
			for t := j; t < n_len; t += 1 {
				dt := series[t] - mu
				dtj := series[t - j] - mu
				num_j += dt * dt * dtj * dtj
			}
			delta_j := fn * num_j / denom_sq
			w_j := 2.0 * f64(q - j) / fq
			phi_het += w_j * w_j * delta_j
		}
		phi_het /= fn
		rep.z_hetero[k] = phi_het > 1e-18 ? ((vr_q - 1.0) / sqrt_f64(phi_het)) : 0.0
	}
}

classify_regime :: proc "contextless" (series: []f64, n_len: int) -> RegimeReport {
	rep: RegimeReport
	rep.hurst, rep.hurst_r2 = estimate_hurst_rs(series, n_len)
	compute_lo_mackinlay_vr(series, n_len, &rep)

	// Joint classification combining Hurst exponent & VR(4), VR(8) statistics
	vr_avg := 0.5 * (rep.vr[1] + rep.vr[2])
	z_avg := 0.5 * (rep.z_hetero[1] + rep.z_hetero[2])
	if rep.hurst < 0.45 && vr_avg < 0.90 && z_avg < -1.5 {
		rep.regime = .MEAN_REVERTING
	} else if rep.hurst > 0.57 && vr_avg > 1.15 && z_avg > 1.5 {
		rep.regime = .TRENDING
	} else {
		rep.regime = .RANDOM_WALK
	}
	return rep
}
