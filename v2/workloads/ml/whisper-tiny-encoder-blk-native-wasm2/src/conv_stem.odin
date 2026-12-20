package main

N_MELS :: 80
T_MEL :: 128
T_CTX :: 64
D_MODEL :: 96
N_HEADS :: 6
D_HEAD :: 16
D_FFN :: 384
N_LAYERS :: 4

ConvStemWeights :: struct {
	conv1_w: [D_MODEL * N_MELS * 3]f32,
	conv1_b: [D_MODEL]f32,
	conv2_w: [D_MODEL * D_MODEL * 3]f32,
	conv2_b: [D_MODEL]f32,
	pos_emb: [T_CTX * D_MODEL]f32,
}

init_conv_stem :: proc "contextless" (w: ^ConvStemWeights, rng: ^u64) {
	s1 := f32(1.0) / det_sqrt_f32(f32(N_MELS * 3))
	for i := 0; i < len(w.conv1_w); i += 1 {
		w.conv1_w[i] = prng_weight(rng, s1)
	}
	for i := 0; i < D_MODEL; i += 1 {
		w.conv1_b[i] = prng_weight(rng, 0.02)
	}

	s2 := f32(1.0) / det_sqrt_f32(f32(D_MODEL * 3))
	for i := 0; i < len(w.conv2_w); i += 1 {
		w.conv2_w[i] = prng_weight(rng, s2)
	}
	for i := 0; i < D_MODEL; i += 1 {
		w.conv2_b[i] = prng_weight(rng, 0.02)
	}

	// Whisper sinusoidal positional embedding: half sin, half cos
	half_d := D_MODEL / 2
	log_timescale := det_log_f32(10000.0) / f32(half_d - 1)
	for pos := 0; pos < T_CTX; pos += 1 {
		for i := 0; i < half_d; i += 1 {
			inv_timescale := det_exp_f32(-f32(i) * log_timescale)
			angle := f64(pos) * f64(inv_timescale)
			w.pos_emb[pos * D_MODEL + i] = f32(det_sin(angle))
			w.pos_emb[pos * D_MODEL + half_d + i] = f32(det_cos(angle))
		}
	}
}

synthesize_log_mel :: proc "contextless" (mel: ^[N_MELS * T_MEL]f32) {
	// Generate realistic 80-bin log-Mel speech spectrogram:
	// moving vowel formants (F1/F2/F3), consonant bursts, and dynamic range normalization
	max_val: f32 = -1e9
	for t := 0; t < T_MEL; t += 1 {
		tf := f64(t) / f64(T_MEL)
		f1_bin := 12.0 + 6.0 * det_sin(TWO_PI * 1.8 * tf)
		f2_bin := 34.0 + 10.0 * det_cos(TWO_PI * 1.3 * tf + 0.5)
		f3_bin := 56.0 + 5.0 * det_sin(TWO_PI * 2.7 * tf)
		speech_env := 0.2 + 0.8 * (0.5 + 0.5 * det_sin(TWO_PI * 3.2 * tf - 0.4))
		if t < 8 || t > 120 {
			speech_env *= 0.15
		}

		for m := 0; m < N_MELS; m += 1 {
			mf := f64(m)
			d1 := (mf - f1_bin) / 4.2
			d2 := (mf - f2_bin) / 5.5
			d3 := (mf - f3_bin) / 6.0
			e := speech_env * (1.2 * f64(det_exp_f32(f32(-d1 * d1))) +
				0.85 * f64(det_exp_f32(f32(-d2 * d2))) +
				0.45 * f64(det_exp_f32(f32(-d3 * d3))))
			// Add harmonic ridge ripple across low mel bins
			if m < 40 {
				e += 0.18 * speech_env * (0.5 + 0.5 * det_cos(mf * 1.4 + tf * 8.0))
			}
			// Whisper log10-like compression
			val := det_log_f32(f32(e) + 1e-4) / 2.302585
			mel[m * T_MEL + t] = val
			if val > max_val do max_val = val
		}
	}

	// Whisper normalization: clamp(x, max - 8, max), then (x + 4) / 4
	floor_val := max_val - 8.0
	for i := 0; i < N_MELS * T_MEL; i += 1 {
		v := mel[i]
		if v < floor_val do v = floor_val
		mel[i] = (v + 4.0) * 0.25
	}
}

conv1d_k3_gelu :: proc "contextless" (
	inp: []f32,
	in_c: int,
	in_t: int,
	weight: []f32,
	bias: []f32,
	out_c: int,
	stride: int,
	outp: []f32,
	out_t: int,
	transpose_out_tc: bool,
) {
	for oc := 0; oc < out_c; oc += 1 {
		b := bias[oc]
		for ot := 0; ot < out_t; ot += 1 {
			center := ot * stride
			acc := b
			for ic := 0; ic < in_c; ic += 1 {
				in_off := ic * in_t
				w_off := (oc * in_c + ic) * 3
				for k := 0; k < 3; k += 1 {
					it := center + k - 1
					if it >= 0 && it < in_t {
						acc += inp[in_off + it] * weight[w_off + k]
					}
				}
			}
			act := det_gelu_f32(acc)
			if transpose_out_tc {
				outp[ot * out_c + oc] = act
			} else {
				outp[oc * out_t + ot] = act
			}
		}
	}
}
