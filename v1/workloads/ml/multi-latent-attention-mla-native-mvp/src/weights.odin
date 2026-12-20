package main

import "core:math"

MlaLayerWeights :: struct {
	rms_attn: [D_MODEL]f32,
	rms_q:    [D_Q_LATENT]f32,
	rms_kv:   [D_KV_LATENT]f32,
	rms_ffn:  [D_MODEL]f32,

	// Query low-rank compression + up-projections
	w_dq:     [D_Q_LATENT][D_MODEL]f32,
	w_uq:     [N_HEADS][D_NOPE][D_Q_LATENT]f32,
	w_qr:     [N_HEADS][D_ROPE][D_Q_LATENT]f32,

	// KV low-rank compression + decoupled RoPE key + up-projections
	w_dkv:    [D_KV_LATENT][D_MODEL]f32,
	w_kr:     [D_ROPE][D_MODEL]f32,
	w_uk:     [N_HEADS][D_NOPE][D_KV_LATENT]f32,
	w_uv:     [N_HEADS][D_VAL][D_KV_LATENT]f32,
	w_o:      [D_MODEL][N_HEADS * D_VAL]f32,

	// Precomputed absorbed matrices for latent-space decode:
	// w_uk_t[h] = (W^{UK}_h)^T : [D_KV_LATENT][D_NOPE]
	// w_o_uv[h] = W^O[:, h*D_VAL:(h+1)*D_VAL] @ W^{UV}_h : [D_MODEL][D_KV_LATENT]
	w_uk_t:   [N_HEADS][D_KV_LATENT][D_NOPE]f32,
	w_o_uv:   [N_HEADS][D_MODEL][D_KV_LATENT]f32,

	// SwiGLU FFN
	w_gate:   [D_FFN][D_MODEL]f32,
	w_up:     [D_FFN][D_MODEL]f32,
	w_down:   [D_MODEL][D_FFN]f32,
}

MlaModel :: struct {
	emb:           [VOCAB_SIZE][D_MODEL]f32,
	layers:        [N_LAYERS]MlaLayerWeights,
	rms_final:     [D_MODEL]f32,
	lm_head:       [VOCAB_SIZE][D_MODEL]f32,
	rope_inv_freq: [D_ROPE / 2]f32,
}

splitmix64 :: proc "contextless" (state: ^u64) -> u64 {
	state^ += 0x9e3779b97f4a7c15
	z := state^
	z = (z ~ (z >> 30)) * 0xbf58476d1ce4e5b9
	z = (z ~ (z >> 27)) * 0x94d049bb133111eb
	return z ~ (z >> 31)
}

rand_unit :: proc "contextless" (rng: ^u64) -> f32 {
	u := f32(splitmix64(rng) >> 40) * (1.0 / 16777216.0)
	return u * 2.0 - 1.0
}

init_mla_model :: proc "contextless" (m: ^MlaModel, seed: u64) {
	rng := seed

	// RoPE inverse frequencies theta_k = 10000^(-2k/D_ROPE)
	for k := 0; k < D_ROPE / 2; k += 1 {
		m.rope_inv_freq[k] = 1.0 / math.pow(f32(10000.0), f32(2 * k) / f32(D_ROPE))
	}

	// Token embeddings & LM head
	emb_scale := f32(0.08)
	head_scale := 1.0 / math.sqrt(f32(D_MODEL))
	for tok := 0; tok < VOCAB_SIZE; tok += 1 {
		for d := 0; d < D_MODEL; d += 1 {
			ph := f32(tok) * 0.17 + f32(d) * 0.05
			m.emb[tok][d] = emb_scale * sin_poly(ph) + 0.03 * rand_unit(&rng)
			m.lm_head[tok][d] = rand_unit(&rng) * head_scale
		}
	}
	for d := 0; d < D_MODEL; d += 1 {
		m.rms_final[d] = 1.0 + 0.03 * f32((d % 5) - 2)
	}

	for l := 0; l < N_LAYERS; l += 1 {
		lw := &m.layers[l]
		for d := 0; d < D_MODEL; d += 1 {
			lw.rms_attn[d] = 1.0 + 0.02 * f32((d & 3) - 1)
			lw.rms_ffn[d]  = 1.0 - 0.02 * f32((d & 3) - 1)
		}
		for d := 0; d < D_Q_LATENT; d += 1 {
			lw.rms_q[d] = 1.0 + 0.015 * f32((d % 3) - 1)
		}
		for d := 0; d < D_KV_LATENT; d += 1 {
			lw.rms_kv[d] = 1.0 - 0.015 * f32((d % 3) - 1)
		}

		s_dm := 1.0 / math.sqrt(f32(D_MODEL))
		s_ql := 1.0 / math.sqrt(f32(D_Q_LATENT))
		s_kvl := 1.0 / math.sqrt(f32(D_KV_LATENT))
		s_val := 0.7 / math.sqrt(f32(N_HEADS * D_VAL))
		s_ffn := 0.65 / math.sqrt(f32(D_FFN))

		for r := 0; r < D_Q_LATENT; r += 1 {
			for c := 0; c < D_MODEL; c += 1 {
				lw.w_dq[r][c] = rand_unit(&rng) * s_dm
			}
		}
		for r := 0; r < D_KV_LATENT; r += 1 {
			for c := 0; c < D_MODEL; c += 1 {
				lw.w_dkv[r][c] = rand_unit(&rng) * s_dm
			}
		}
		for r := 0; r < D_ROPE; r += 1 {
			for c := 0; c < D_MODEL; c += 1 {
				lw.w_kr[r][c] = rand_unit(&rng) * s_dm
			}
		}

		for h := 0; h < N_HEADS; h += 1 {
			for r := 0; r < D_NOPE; r += 1 {
				for c := 0; c < D_Q_LATENT; c += 1 {
					lw.w_uq[h][r][c] = rand_unit(&rng) * s_ql
				}
				for c := 0; c < D_KV_LATENT; c += 1 {
					w := rand_unit(&rng) * s_kvl
					lw.w_uk[h][r][c] = w
					lw.w_uk_t[h][c][r] = w
				}
			}
			for r := 0; r < D_ROPE; r += 1 {
				for c := 0; c < D_Q_LATENT; c += 1 {
					lw.w_qr[h][r][c] = rand_unit(&rng) * s_ql
				}
			}
			for r := 0; r < D_VAL; r += 1 {
				for c := 0; c < D_KV_LATENT; c += 1 {
					lw.w_uv[h][r][c] = rand_unit(&rng) * s_kvl
				}
			}
		}

		for r := 0; r < D_MODEL; r += 1 {
			for c := 0; c < N_HEADS * D_VAL; c += 1 {
				lw.w_o[r][c] = rand_unit(&rng) * s_val
			}
		}

		// Precompute absorbed output-value projection:
		// w_o_uv[h][d_model][d_kv] = sum_{v=0..D_VAL-1} w_o[d_model][h*D_VAL + v] * w_uv[h][v][d_kv]
		for h := 0; h < N_HEADS; h += 1 {
			v_off := h * D_VAL
			for r := 0; r < D_MODEL; r += 1 {
				for c := 0; c < D_KV_LATENT; c += 1 {
					acc: f32 = 0.0
					for v := 0; v < D_VAL; v += 1 {
						acc += lw.w_o[r][v_off + v] * lw.w_uv[h][v][c]
					}
					lw.w_o_uv[h][r][c] = acc
				}
			}
		}

		for r := 0; r < D_FFN; r += 1 {
			for c := 0; c < D_MODEL; c += 1 {
				lw.w_gate[r][c] = rand_unit(&rng) * s_dm
				lw.w_up[r][c] = rand_unit(&rng) * s_dm
			}
		}
		for r := 0; r < D_MODEL; r += 1 {
			for c := 0; c < D_FFN; c += 1 {
				lw.w_down[r][c] = rand_unit(&rng) * s_ffn
			}
		}
	}
}
