package main

EncoderBlockWeights :: struct {
	ln1_g: [D_MODEL]f32,
	ln1_b: [D_MODEL]f32,
	wq: [D_MODEL * D_MODEL]f32,
	bq: [D_MODEL]f32,
	wk: [D_MODEL * D_MODEL]f32,
	wv: [D_MODEL * D_MODEL]f32,
	bv: [D_MODEL]f32,
	wo: [D_MODEL * D_MODEL]f32,
	bo: [D_MODEL]f32,

	ln2_g: [D_MODEL]f32,
	ln2_b: [D_MODEL]f32,
	fc1_w: [D_FFN * D_MODEL]f32,
	fc1_b: [D_FFN]f32,
	fc2_w: [D_MODEL * D_FFN]f32,
	fc2_b: [D_MODEL]f32,
}

WhisperEncoderWeights :: struct {
	stem: ConvStemWeights,
	blocks: [N_LAYERS]EncoderBlockWeights,
	ln_post_g: [D_MODEL]f32,
	ln_post_b: [D_MODEL]f32,
}

EncoderScratch :: struct {
	mel: [N_MELS * T_MEL]f32,
	conv1_out: [D_MODEL * T_MEL]f32,
	hidden: [T_CTX * D_MODEL]f32,
	normed: [T_CTX * D_MODEL]f32,
	q: [T_CTX * D_MODEL]f32,
	k: [T_CTX * D_MODEL]f32,
	v: [T_CTX * D_MODEL]f32,
	attn_ctx: [T_CTX * D_MODEL]f32,
	attn_probs: [T_CTX * T_CTX]f32,
	ffn_mid: [T_CTX * D_FFN]f32,
}

init_encoder_weights :: proc "contextless" (w: ^WhisperEncoderWeights) {
	rng: u64 = 0x5748495350455231 // "WHISPER1"
	init_conv_stem(&w.stem, &rng)

	s_proj := f32(1.0) / det_sqrt_f32(f32(D_MODEL))
	s_ffn := f32(1.0) / det_sqrt_f32(f32(D_FFN))

	for l := 0; l < N_LAYERS; l += 1 {
		blk := &w.blocks[l]
		for i := 0; i < D_MODEL; i += 1 {
			blk.ln1_g[i] = 1.0 + prng_weight(&rng, 0.05)
			blk.ln1_b[i] = prng_weight(&rng, 0.01)
			blk.ln2_g[i] = 1.0 + prng_weight(&rng, 0.05)
			blk.ln2_b[i] = prng_weight(&rng, 0.01)
			blk.bq[i] = prng_weight(&rng, 0.02)
			blk.bv[i] = prng_weight(&rng, 0.02)
			blk.bo[i] = prng_weight(&rng, 0.02)
			blk.fc2_b[i] = prng_weight(&rng, 0.02)
		}
		for i := 0; i < D_MODEL * D_MODEL; i += 1 {
			blk.wq[i] = prng_weight(&rng, s_proj)
			blk.wk[i] = prng_weight(&rng, s_proj)
			blk.wv[i] = prng_weight(&rng, s_proj)
			blk.wo[i] = prng_weight(&rng, s_proj * 0.7)
		}
		for i := 0; i < D_FFN * D_MODEL; i += 1 {
			blk.fc1_w[i] = prng_weight(&rng, s_proj)
			blk.fc2_w[i] = prng_weight(&rng, s_ffn * 0.7)
		}
		for i := 0; i < D_FFN; i += 1 {
			blk.fc1_b[i] = prng_weight(&rng, 0.02)
		}
	}

	for i := 0; i < D_MODEL; i += 1 {
		w.ln_post_g[i] = 1.0 + prng_weight(&rng, 0.04)
		w.ln_post_b[i] = prng_weight(&rng, 0.01)
	}
}

layer_norm_seq :: proc "contextless" (
	inp: []f32,
	gamma: []f32,
	beta: []f32,
	outp: []f32,
	seq_len: int,
	dim: int,
) {
	inv_d := f32(1.0) / f32(dim)
	for t := 0; t < seq_len; t += 1 {
		off := t * dim
		mean: f32 = 0.0
		for d := 0; d < dim; d += 1 {
			mean += inp[off + d]
		}
		mean *= inv_d

		var_acc: f32 = 0.0
		for d := 0; d < dim; d += 1 {
			diff := inp[off + d] - mean
			var_acc += diff * diff
		}
		inv_std := f32(1.0) / det_sqrt_f32(var_acc * inv_d + 1e-5)

		for d := 0; d < dim; d += 1 {
			outp[off + d] = ((inp[off + d] - mean) * inv_std) * gamma[d] + beta[d]
		}
	}
}

linear_seq :: proc "contextless" (
	inp: []f32,
	weight: []f32,
	bias: []f32,
	has_bias: bool,
	outp: []f32,
	seq_len: int,
	in_dim: int,
	out_dim: int,
) {
	for t := 0; t < seq_len; t += 1 {
		x_off := t * in_dim
		y_off := t * out_dim
		for o := 0; o < out_dim; o += 1 {
			acc := has_bias ? bias[o] : f32(0.0)
			w_off := o * in_dim
			for i := 0; i < in_dim; i += 1 {
				acc += inp[x_off + i] * weight[w_off + i]
			}
			outp[y_off + o] = acc
		}
	}
}

mhsa_block :: proc "contextless" (blk: ^EncoderBlockWeights, sc: ^EncoderScratch) -> bool {
	layer_norm_seq(sc.hidden[:], blk.ln1_g[:], blk.ln1_b[:], sc.normed[:], T_CTX, D_MODEL)

	linear_seq(sc.normed[:], blk.wq[:], blk.bq[:], true, sc.q[:], T_CTX, D_MODEL, D_MODEL)
	linear_seq(sc.normed[:], blk.wk[:], nil, false, sc.k[:], T_CTX, D_MODEL, D_MODEL)
	linear_seq(sc.normed[:], blk.wv[:], blk.bv[:], true, sc.v[:], T_CTX, D_MODEL, D_MODEL)

	scale := f32(1.0) / det_sqrt_f32(f32(D_HEAD))

	for h := 0; h < N_HEADS; h += 1 {
		h_off := h * D_HEAD
		// Attention scores + softmax
		for i := 0; i < T_CTX; i += 1 {
			q_off := i * D_MODEL + h_off
			p_off := i * T_CTX
			max_s: f32 = -1e30
			for j := 0; j < T_CTX; j += 1 {
				k_off := j * D_MODEL + h_off
				dot: f32 = 0.0
				for d := 0; d < D_HEAD; d += 1 {
					dot += sc.q[q_off + d] * sc.k[k_off + d]
				}
				s := dot * scale
				sc.attn_probs[p_off + j] = s
				if s > max_s do max_s = s
			}
			sum_e: f32 = 0.0
			for j := 0; j < T_CTX; j += 1 {
				e := det_exp_f32(sc.attn_probs[p_off + j] - max_s)
				sc.attn_probs[p_off + j] = e
				sum_e += e
			}
			inv_sum := f32(1.0) / sum_e
			prob_check: f32 = 0.0
			for j := 0; j < T_CTX; j += 1 {
				sc.attn_probs[p_off + j] *= inv_sum
				prob_check += sc.attn_probs[p_off + j]
			}
			if det_abs_f32(prob_check - 1.0) > 1e-3 {
				return false
			}
		}

		// Context = attn_probs * V
		for i := 0; i < T_CTX; i += 1 {
			p_off := i * T_CTX
			out_off := i * D_MODEL + h_off
			for d := 0; d < D_HEAD; d += 1 {
				sc.attn_ctx[out_off + d] = 0.0
			}
			for j := 0; j < T_CTX; j += 1 {
				p := sc.attn_probs[p_off + j]
				v_off := j * D_MODEL + h_off
				for d := 0; d < D_HEAD; d += 1 {
					sc.attn_ctx[out_off + d] += p * sc.v[v_off + d]
				}
			}
		}
	}

	// Output projection + residual add (reuse sc.q as temp proj buffer)
	linear_seq(sc.attn_ctx[:], blk.wo[:], blk.bo[:], true, sc.q[:], T_CTX, D_MODEL, D_MODEL)
	for i := 0; i < T_CTX * D_MODEL; i += 1 {
		sc.hidden[i] += sc.q[i]
	}

	// Pre-LN FFN: LN -> FC1 -> GELU -> FC2 + residual
	layer_norm_seq(sc.hidden[:], blk.ln2_g[:], blk.ln2_b[:], sc.normed[:], T_CTX, D_MODEL)
	linear_seq(sc.normed[:], blk.fc1_w[:], blk.fc1_b[:], true, sc.ffn_mid[:], T_CTX, D_MODEL, D_FFN)
	for i := 0; i < T_CTX * D_FFN; i += 1 {
		sc.ffn_mid[i] = det_gelu_f32(sc.ffn_mid[i])
	}
	linear_seq(sc.ffn_mid[:], blk.fc2_w[:], blk.fc2_b[:], true, sc.q[:], T_CTX, D_FFN, D_MODEL)
	for i := 0; i < T_CTX * D_MODEL; i += 1 {
		sc.hidden[i] += sc.q[i]
	}

	return true
}

whisper_encoder_run :: proc "contextless" (w: ^WhisperEncoderWeights, sc: ^EncoderScratch) -> bool {
	synthesize_log_mel(&sc.mel)

	// Conv1D stem: (80, 128) -> (96, 128) -> (64, 96)
	conv1d_k3_gelu(sc.mel[:], N_MELS, T_MEL, w.stem.conv1_w[:], w.stem.conv1_b[:], D_MODEL, 1, sc.conv1_out[:], T_MEL, false)
	conv1d_k3_gelu(sc.conv1_out[:], D_MODEL, T_MEL, w.stem.conv2_w[:], w.stem.conv2_b[:], D_MODEL, 2, sc.hidden[:], T_CTX, true)

	// Add sinusoidal positional embedding
	for i := 0; i < T_CTX * D_MODEL; i += 1 {
		sc.hidden[i] += w.stem.pos_emb[i]
	}

	// Transformer encoder blocks
	for l := 0; l < N_LAYERS; l += 1 {
		if !mhsa_block(&w.blocks[l], sc) {
			return false
		}
	}

	// Final LayerNorm (ln_post)
	layer_norm_seq(sc.hidden[:], w.ln_post_g[:], w.ln_post_b[:], sc.normed[:], T_CTX, D_MODEL)
	return true
}
