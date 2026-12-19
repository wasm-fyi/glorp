package main

import "core:math"

MlaScratch :: struct {
	norm_x:   [D_MODEL]f32,
	cq_raw:   [D_Q_LATENT]f32,
	cq:       [D_Q_LATENT]f32,
	ckv_raw:  [D_KV_LATENT]f32,
	ckv:      [D_KV_LATENT]f32,
	kr:       [D_ROPE]f32,
	q_nope:   [N_HEADS][D_NOPE]f32,
	q_rope:   [N_HEADS][D_ROPE]f32,
	q_abs:    [N_HEADS][D_KV_LATENT]f32,
	scores:   [MAX_SEQ]f32,
	o_lat:    [D_KV_LATENT]f32,
	attn_out: [D_MODEL]f32,

	// Reference explicit-decompression check scratch
	k_full:   [D_NOPE]f32,
	v_full:   [D_VAL]f32,
	o_heads:  [N_HEADS * D_VAL]f32,
	ref_out:  [D_MODEL]f32,
}

// Compute absorbed MLA forward step for layer `l` at position `pos` and append to compressed KV cache.
mla_layer_step :: proc "contextless" (
	lw: ^MlaLayerWeights,
	cache: ^MlaKvCache,
	rope_inv_freq: ^[D_ROPE / 2]f32,
	sc: ^MlaScratch,
	x: []f32,
	layer_idx: int,
	pos: int,
) {
	rmsnorm_simd(x, lw.rms_attn[:], sc.norm_x[:], D_MODEL)

	// 1. Query low-rank down-projection + RMSNorm
	for r := 0; r < D_Q_LATENT; r += 1 {
		sc.cq_raw[r] = simd_dot(lw.w_dq[r][:], sc.norm_x[:], D_MODEL)
	}
	rmsnorm_simd(sc.cq_raw[:], lw.rms_q[:], sc.cq[:], D_Q_LATENT)

	// 2. KV low-rank compression + RMSNorm -> store c_KV in compressed cache
	for r := 0; r < D_KV_LATENT; r += 1 {
		sc.ckv_raw[r] = simd_dot(lw.w_dkv[r][:], sc.norm_x[:], D_MODEL)
	}
	rmsnorm_simd(sc.ckv_raw[:], lw.rms_kv[:], sc.ckv[:], D_KV_LATENT)
	for r := 0; r < D_KV_LATENT; r += 1 {
		cache.c_kv[layer_idx][pos][r] = sc.ckv[r]
	}

	// 3. Shared decoupled RoPE key head k_t^R -> apply RoPE -> store in cache
	for r := 0; r < D_ROPE; r += 1 {
		sc.kr[r] = simd_dot(lw.w_kr[r][:], sc.norm_x[:], D_MODEL)
	}
	apply_rope_inplace(sc.kr[:], pos, rope_inv_freq)
	for r := 0; r < D_ROPE; r += 1 {
		cache.k_rope[layer_idx][pos][r] = sc.kr[r]
	}

	// 4. Up-project query nope + decoupled RoPE, and absorb (W^{UK}_h)^T into q_nope
	for h := 0; h < N_HEADS; h += 1 {
		for r := 0; r < D_NOPE; r += 1 {
			sc.q_nope[h][r] = simd_dot(lw.w_uq[h][r][:], sc.cq[:], D_Q_LATENT)
		}
		for r := 0; r < D_ROPE; r += 1 {
			sc.q_rope[h][r] = simd_dot(lw.w_qr[h][r][:], sc.cq[:], D_Q_LATENT)
		}
		apply_rope_inplace(sc.q_rope[h][:], pos, rope_inv_freq)

		// Absorbed query in compressed latent space: q_abs = W_uk^T @ q_nope
		for c := 0; c < D_KV_LATENT; c += 1 {
			sc.q_abs[h][c] = simd_dot(lw.w_uk_t[h][c][:], sc.q_nope[h][:], D_NOPE)
		}
	}

	// 5. Causal attention over compressed KV cache [0..pos] using absorbed matrices
	for d := 0; d < D_MODEL; d += 1 {
		sc.attn_out[d] = 0.0
	}
	inv_sqrt_d := 1.0 / math.sqrt(f32(D_NOPE + D_ROPE))

	for h := 0; h < N_HEADS; h += 1 {
		max_s: f32 = -1e30
		for j := 0; j <= pos; j += 1 {
			s_nope := simd_dot(sc.q_abs[h][:], cache.c_kv[layer_idx][j][:], D_KV_LATENT)
			s_rope := simd_dot(sc.q_rope[h][:], cache.k_rope[layer_idx][j][:], D_ROPE)
			s := (s_nope + s_rope) * inv_sqrt_d
			sc.scores[j] = s
			if s > max_s {
				max_s = s
			}
		}

		sum_exp: f32 = 0.0
		for j := 0; j <= pos; j += 1 {
			p := exp_det(sc.scores[j] - max_s)
			sc.scores[j] = p
			sum_exp += p
		}
		inv_sum := 1.0 / sum_exp
		for j := 0; j <= pos; j += 1 {
			sc.scores[j] *= inv_sum
		}

		// Accumulate attention output directly in D_KV_LATENT compressed space
		for c := 0; c < D_KV_LATENT; c += 1 {
			sc.o_lat[c] = 0.0
		}
		for j := 0; j <= pos; j += 1 {
			simd_axpy(sc.o_lat[:], sc.scores[j], cache.c_kv[layer_idx][j][:], D_KV_LATENT)
		}

		// Direct absorbed W^O * W^{UV} projection to D_MODEL
		for d := 0; d < D_MODEL; d += 1 {
			sc.attn_out[d] += simd_dot(lw.w_o_uv[h][d][:], sc.o_lat[:], D_KV_LATENT)
		}
	}

	// Residual connection
	simd_add_inplace(x, sc.attn_out[:], D_MODEL)
}

// Verify absorbed MLA attention equals explicit KV decompression at the current position.
verify_mla_absorption_equivalence :: proc "contextless" (
	lw: ^MlaLayerWeights,
	cache: ^MlaKvCache,
	sc: ^MlaScratch,
	layer_idx: int,
	pos: int,
) -> f32 {
	inv_sqrt_d := 1.0 / math.sqrt(f32(D_NOPE + D_ROPE))
	for i := 0; i < N_HEADS * D_VAL; i += 1 {
		sc.o_heads[i] = 0.0
	}

	for h := 0; h < N_HEADS; h += 1 {
		max_s: f32 = -1e30
		for j := 0; j <= pos; j += 1 {
			// Explicitly decompress K_nope = W^{UK}_h @ c_KV[j]
			for r := 0; r < D_NOPE; r += 1 {
				sc.k_full[r] = simd_dot(lw.w_uk[h][r][:], cache.c_kv[layer_idx][j][:], D_KV_LATENT)
			}
			s_nope := simd_dot(sc.q_nope[h][:], sc.k_full[:], D_NOPE)
			s_rope := simd_dot(sc.q_rope[h][:], cache.k_rope[layer_idx][j][:], D_ROPE)
			s := (s_nope + s_rope) * inv_sqrt_d
			sc.scores[j] = s
			if s > max_s {
				max_s = s
			}
		}

		sum_exp: f32 = 0.0
		for j := 0; j <= pos; j += 1 {
			p := exp_det(sc.scores[j] - max_s)
			sc.scores[j] = p
			sum_exp += p
		}
		inv_sum := 1.0 / sum_exp
		for j := 0; j <= pos; j += 1 {
			sc.scores[j] *= inv_sum
		}

		v_off := h * D_VAL
		for j := 0; j <= pos; j += 1 {
			// Explicitly decompress V = W^{UV}_h @ c_KV[j]
			for r := 0; r < D_VAL; r += 1 {
				sc.v_full[r] = simd_dot(lw.w_uv[h][r][:], cache.c_kv[layer_idx][j][:], D_KV_LATENT)
			}
			simd_axpy(sc.o_heads[v_off:v_off + D_VAL], sc.scores[j], sc.v_full[:], D_VAL)
		}
	}

	max_err: f32 = 0.0
	for d := 0; d < D_MODEL; d += 1 {
		ref := simd_dot(lw.w_o[d][:], sc.o_heads[:], N_HEADS * D_VAL)
		sc.ref_out[d] = ref
		err := math.abs(ref - sc.attn_out[d])
		if err > max_err {
			max_err = err
		}
	}
	return max_err
}
