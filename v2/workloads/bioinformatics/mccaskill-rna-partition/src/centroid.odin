package main

import "core:simd"

EnsembleMetrics :: struct {
	ensemble_free_energy: f32,
	ensemble_diversity:   f32,
	mean_entropy:         f32,
	centroid_bp_count:    u32,
	mea_bp_count:         u32,
	quantized_bpp_sum:    i32,
}

MeaWorkspace :: struct {
	dp:        [MAX_N][MAX_N]f32,
	unpaired:  [MAX_N]f32,
	pair_cent: [MAX_N]i32,
	pair_mea:  [MAX_N]i32,
}

analyze_ensemble :: proc "contextless" (
	ws: ^PartitionWorkspace,
	mw: ^MeaWorkspace,
) -> (
	metrics: EnsembleMetrics,
	checksum_mix: u64,
) {
	n := ws.n
	for i := 0; i < n; i += 1 {
		mw.pair_cent[i] = -1
		mw.pair_mea[i] = -1
	}

	// 1. Marginal pairing probabilities & Ensemble Diversity via SIMD128
	diversity := f32(0.0)
	total_entropy := f32(0.0)
	centroid_pairs := u32(0)
	qsum := i32(0)

	one := F32x4{1.0, 1.0, 1.0, 1.0}
	two := F32x4{2.0, 2.0, 2.0, 2.0}
	scale_10k := F32x4{10000.0, 10000.0, 10000.0, 10000.0}

	for i := 0; i < n; i += 1 {
		vsum := F32x4{0.0, 0.0, 0.0, 0.0}
		vdiv := F32x4{0.0, 0.0, 0.0, 0.0}
		vq := I32x4{0, 0, 0, 0}

		j := 0
		for ; j + 4 <= n; j += 4 {
			vp := F32x4{ws.prob[i][j], ws.prob[i][j + 1], ws.prob[i][j + 2], ws.prob[i][j + 3]}
			vsum += vp
			vdiv += vp * (one - vp)
			// Saturating float-to-int quantization (nontrapping-fptoint)
			vq += I32x4(simd.clamp(vp * scale_10k, F32x4{0, 0, 0, 0}, scale_10k))
		}
		sarr := simd.to_array(vsum)
		p_paired := sarr[0] + sarr[1] + sarr[2] + sarr[3]
		darr := simd.to_array(vdiv)
		div_row := darr[0] + darr[1] + darr[2] + darr[3]
		qarr := simd.to_array(vq)
		qsum += qarr[0] + qarr[1] + qarr[2] + qarr[3]

		for ; j < n; j += 1 {
			p := ws.prob[i][j]
			p_paired += p
			div_row += p * (1.0 - p)
			qsum += i32(p * 10000.0)
		}

		// Each (i, j) counted twice in full matrix, so divide diversity contribution by 1 (since 2*p*(1-p) for i<j == sum_{all} p*(1-p))
		diversity += div_row
		if p_paired > 1.0 { p_paired = 1.0 }
		p_unp := 1.0 - p_paired
		mw.unpaired[i] = p_unp

		ent := f32(0.0)
		if p_unp > 1.0e-6 {
			ent -= p_unp * ln_approx(p_unp)
		}
		for k := 0; k < n; k += 1 {
			p := ws.prob[i][k]
			if p > 1.0e-6 {
				ent -= p * ln_approx(p)
			}
			if k > i && p > 0.50 {
				mw.pair_cent[i] = i32(k)
				mw.pair_cent[k] = i32(i)
				centroid_pairs += 1
			}
		}
		total_entropy += ent
	}

	// 2. Maximum Expected Accuracy (MEA) DP with gamma = 1.5
	GAMMA :: f32(1.5)
	for i := 0; i < n; i += 1 {
		for j := 0; j < n; j += 1 {
			mw.dp[i][j] = 0.0
		}
		mw.dp[i][i] = mw.unpaired[i]
	}
	for d := 1; d < n; d += 1 {
		for i := 0; i + d < n; i += 1 {
			j := i + d
			best := mw.dp[i][j - 1] + mw.unpaired[j]
			cand_left := mw.dp[i + 1][j] + mw.unpaired[i]
			if cand_left > best { best = cand_left }

			if j - i > MIN_HAIRPIN && ws.prob[i][j] > 1.0e-4 {
				pair_score := 2.0 * GAMMA * ws.prob[i][j] + mw.dp[i + 1][j - 1]
				if pair_score > best { best = pair_score }
			}
			for k := i + 1; k < j; k += 1 {
				split := mw.dp[i][k] + mw.dp[k + 1][j]
				if split > best { best = split }
			}
			mw.dp[i][j] = best
		}
	}

	// Iterative traceback for MEA structure
	stack_l: [MAX_N * 2]int
	stack_r: [MAX_N * 2]int
	sp := 0
	stack_l[0] = 0
	stack_r[0] = n - 1
	mea_pairs := u32(0)

	for sp >= 0 {
		l := stack_l[sp]
		r := stack_r[sp]
		sp -= 1
		if l >= r { continue }

		target := mw.dp[l][r]
		eps :: f32(1.0e-4)

		if target <= mw.dp[l][r - 1] + mw.unpaired[r] + eps {
			sp += 1; stack_l[sp] = l; stack_r[sp] = r - 1
			continue
		}
		if target <= mw.dp[l + 1][r] + mw.unpaired[l] + eps {
			sp += 1; stack_l[sp] = l + 1; stack_r[sp] = r
			continue
		}
		if r - l > MIN_HAIRPIN && ws.prob[l][r] > 1.0e-4 {
			if target <= 2.0 * GAMMA * ws.prob[l][r] + mw.dp[l + 1][r - 1] + eps {
				mw.pair_mea[l] = i32(r)
				mw.pair_mea[r] = i32(l)
				mea_pairs += 1
				sp += 1; stack_l[sp] = l + 1; stack_r[sp] = r - 1
				continue
			}
		}
		for k := l + 1; k < r; k += 1 {
			if target <= mw.dp[l][k] + mw.dp[k + 1][r] + eps {
				sp += 1; stack_l[sp] = l; stack_r[sp] = k
				sp += 1; stack_l[sp] = k + 1; stack_r[sp] = r
				break
			}
		}
	}

	_ = two
	metrics = EnsembleMetrics{
		ensemble_free_energy = -RT_KCAL * ws.q[0][n - 1],
		ensemble_diversity   = diversity,
		mean_entropy         = total_entropy / f32(n),
		centroid_bp_count    = centroid_pairs,
		mea_bp_count         = mea_pairs,
		quantized_bpp_sum    = qsum,
	}

	mix := u64(0)
	for i := 0; i < n; i += 1 {
		c := u64(mw.pair_cent[i] + 1)
		m := u64(mw.pair_mea[i] + 1)
		mix = mix * 1315423911 + ((c << 8) | m)
	}
	return metrics, mix
}
