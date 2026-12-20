package main

g_weights: WhisperEncoderWeights
g_scratch: EncoderScratch

@(export)
benchmark :: proc "c" () -> u64 {
	init_encoder_weights(&g_weights)
	if !whisper_encoder_run(&g_weights, &g_scratch) {
		return 0xDEAD000300000001
	}

	// Verify ln_post normalization & cross-frame feature spread
	mean_err_max: f32 = 0.0
	for t := 0; t < T_CTX; t += 1 {
		off := t * D_MODEL
		m: f32 = 0.0
		for d := 0; d < D_MODEL; d += 1 {
			m += g_scratch.normed[off + d]
		}
		m /= f32(D_MODEL)
		if det_abs_f32(m) > mean_err_max {
			mean_err_max = det_abs_f32(m)
		}
	}
	if mean_err_max > 0.15 {
		return 0xDEAD000300000002
	}

	// Ensure frame 0 and frame 32 representations are meaningfully distinct
	diff_energy: f32 = 0.0
	for d := 0; d < D_MODEL; d += 1 {
		df := g_scratch.normed[0 * D_MODEL + d] - g_scratch.normed[32 * D_MODEL + d]
		diff_energy += df * df
	}
	if diff_energy < 1.0 {
		return 0xDEAD000300000003
	}

	checksum: u64 = 0xcbf29ce484222325
	for i := 0; i < T_CTX * D_MODEL; i += 1 {
		checksum = fnv1a64_f32(checksum, g_scratch.normed[i])
	}
	return checksum
}
