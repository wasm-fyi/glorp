package main

TRAIN_N :: 2048
TEST_N :: 1024

g_train: [TRAIN_N]CalibSample
g_tmp: [TRAIN_N]CalibSample
g_blocks: [TRAIN_N]PavaBlock
g_cal_train: [TRAIN_N]f32
g_raw_probs: [TRAIN_N]f32
g_targets: [TRAIN_N]f32
g_weights: [TRAIN_N]f32

g_test_scores: [TEST_N]f32
g_test_raw: [TEST_N]f32
g_test_cal: [TEST_N]f32
g_test_targets: [TEST_N]f32
g_test_weights: [TEST_N]f32

splitmix64 :: proc "contextless" (s_in: u64) -> u64 {
	s := s_in + 0x9e3779b97f4a7c15
	s = (s ~ (s >> 30)) * 0xbf58476d1ce4e5b9
	s = (s ~ (s >> 27)) * 0x94d049bb133111eb
	return s ~ (s >> 31)
}

fnv1a64 :: proc "contextless" (h: u64, v: u64) -> u64 {
	return (h ~ v) * 1099511628211
}

// Fast rational approximation to exp(x) for deterministic logistic warping.
exp_approx :: proc "contextless" (x_in: f32) -> f32 {
	x := x_in
	if x < -18.0 {
		return 1.5e-8
	}
	if x > 18.0 {
		return 6.5e7
	}
	// exp(x) = 2^(x / ln2) via range reduction
	INV_LN2 :: f32(1.4426950408889634)
	LN2 :: f32(0.6931471805599453)
	kf := x * INV_LN2
	k := i32(kf + (0.5 if kf >= 0.0 else -0.5))
	r := x - f32(k) * LN2
	// 5th-order Taylor polynomial on [-ln2/2, ln2/2]
	p := 1.0 + r * (1.0 + r * (0.5 + r * (0.16666667 + r * (0.04166667 + r * 0.00833333))))
	// Scale by 2^k via IEEE-754 exponent bits
	exp_bits := u32(k + 127) << 23
	pow2 := transmute(f32)exp_bits
	return p * pow2
}

sigmoid :: proc "contextless" (z: f32) -> f32 {
	if z >= 0.0 {
		return 1.0 / (1.0 + exp_approx(-z))
	}
	ez := exp_approx(z)
	return ez / (1.0 + ez)
}

synth_dataset :: proc "contextless" (seed_in: u64, warp_temp: f32, bias_shift: f32) -> u64 {
	rng := seed_in
	for i := 0; i < TRAIN_N; i += 1 {
		rng = splitmix64(rng)
		u := f32(rng & 0xFFFFFF) / f32(0x1000000)
		// Uncalibrated classifier score in [-4.5, 4.5]
		raw_score := (u - 0.5) * 9.0
		// True underlying probability is systematically distorted relative to raw sigmoid
		true_logit := raw_score * warp_temp + bias_shift + 0.35 * (raw_score * raw_score * 0.05)
		true_p := sigmoid(true_logit)

		rng = splitmix64(rng)
		coin := f32(rng & 0xFFFFFF) / f32(0x1000000)
		y: f32 = 1.0 if coin < true_p else 0.0

		rng = splitmix64(rng)
		w := 0.5 + f32(rng & 0xFFFF) / 65536.0

		g_train[i] = CalibSample{
			score    = raw_score,
			target   = y,
			weight   = w,
			orig_idx = u32(i),
		}
	}

	for i := 0; i < TEST_N; i += 1 {
		rng = splitmix64(rng)
		u := f32(rng & 0xFFFFFF) / f32(0x1000000)
		raw_score := (u - 0.5) * 9.0
		true_logit := raw_score * warp_temp + bias_shift + 0.35 * (raw_score * raw_score * 0.05)
		true_p := sigmoid(true_logit)

		rng = splitmix64(rng)
		coin := f32(rng & 0xFFFFFF) / f32(0x1000000)
		y: f32 = 1.0 if coin < true_p else 0.0

		rng = splitmix64(rng)
		w := 0.5 + f32(rng & 0xFFFF) / 65536.0

		g_test_scores[i] = raw_score
		g_test_raw[i] = sigmoid(raw_score)
		g_test_targets[i] = y
		g_test_weights[i] = w
	}
	return rng
}

@(export)
benchmark :: proc "c" () -> u64 {
	hash: u64 = 14695981039346656037
	rng: u64 = 0x5041564143414C49

	temps := [4]f32{0.42, 1.85, 0.55, 2.20}
	biases := [4]f32{-1.10, 0.85, 1.25, -0.95}

	for regime := 0; regime < 4; regime += 1 {
		rng = synth_dataset(rng, temps[regime], biases[regime])

		merge_sort_samples(g_train[:], g_tmp[:])

		for i := 0; i < TRAIN_N; i += 1 {
			g_raw_probs[i] = sigmoid(g_train[i].score)
			g_targets[i] = g_train[i].target
			g_weights[i] = g_train[i].weight
		}

		n_blocks := pava_fit(g_train[:], g_blocks[:], g_cal_train[:])

		// Verify strict non-decreasing isotonicity across all samples & blocks
		for i := 1; i < TRAIN_N; i += 1 {
			if g_cal_train[i] + 1e-6 < g_cal_train[i - 1] {
				return 0xDEAD0001 | u64(regime)
			}
		}

		train_brier_before := compute_brier_simd(g_raw_probs[:], g_targets[:], g_weights[:])
		train_brier_after := compute_brier_simd(g_cal_train[:], g_targets[:], g_weights[:])
		if train_brier_after >= train_brier_before {
			return 0xDEAD0002 | u64(regime)
		}

		pava_predict_batch(g_blocks[:], n_blocks, g_test_scores[:], g_test_cal[:])
		test_brier_before := compute_brier_simd(g_test_raw[:], g_test_targets[:], g_test_weights[:])
		test_brier_after := compute_brier_simd(g_test_cal[:], g_test_targets[:], g_test_weights[:])
		if test_brier_after >= test_brier_before {
			return 0xDEAD0003 | u64(regime)
		}

		hash = fnv1a64(hash, u64(n_blocks))
		hash = fnv1a64(hash, u64(i32(train_brier_after * 1000000.0)))
		hash = fnv1a64(hash, u64(i32(test_brier_after * 1000000.0)))

		for b := 0; b < n_blocks; b += 1 {
			hash = fnv1a64(hash, u64(blocks_quant(g_blocks[b])))
		}
		for i := 0; i < TEST_N; i += 8 {
			hash = fnv1a64(hash, u64(i32(g_test_cal[i] * 1000000.0)))
		}
	}

	return hash
}

blocks_quant :: proc "contextless" (b: PavaBlock) -> i64 {
	return i64(b.value * 1000000.0) ~ (i64(b.count) << 24)
}
