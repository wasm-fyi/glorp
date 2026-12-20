package main

import "core:simd"

g_model: MlaModel
g_cache: MlaKvCache
g_mla_sc: MlaScratch
g_ffn_sc: FfnScratch
g_x: [D_MODEL]f32
g_norm_out: [D_MODEL]f32
g_logits: [VOCAB_SIZE]f32

fnv1a64_u64 :: proc "contextless" (h: u64, val: u64) -> u64 {
	x := h ~ val
	x *= 1099511628211
	return x
}

hash_f32_slice :: proc "contextless" (h: u64, vals: []f32, scale: f32) -> u64 {
	vs := F32x4{scale, scale, scale, scale}
	lo := F32x4{-1000000000.0, -1000000000.0, -1000000000.0, -1000000000.0}
	hi := F32x4{ 1000000000.0,  1000000000.0,  1000000000.0,  1000000000.0}
	acc := h
	n := len(vals)
	for i := 0; i + 4 <= n; i += 4 {
		v := F32x4{vals[i], vals[i + 1], vals[i + 2], vals[i + 3]}
		clamped := simd.min(simd.max(v * vs, lo), hi)
		arr := simd.to_array(clamped)
		qi := I32x4{i32(arr[0]), i32(arr[1]), i32(arr[2]), i32(arr[3])}
		qarr := simd.to_array(qi)
		for lane := 0; lane < 4; lane += 1 {
			acc = fnv1a64_u64(acc, u64(u32(qarr[lane])))
		}
	}
	return acc
}

@(export)
benchmark :: proc "c" () -> u64 {
	init_mla_model(&g_model, 0x4D4C415F_44656570)
	kv_cache_reset(&g_cache)

	h: u64 = 14695981039346656037
	max_abs_equiv_err: f32 = 0.0

	for pos := 0; pos < MAX_SEQ; pos += 1 {
		tok: int
		if pos < PREFILL_LEN {
			tok = (pos * 29 + 7) % VOCAB_SIZE
		} else {
			best_i := 0
			best_v := g_logits[0]
			for v := 1; v < VOCAB_SIZE; v += 1 {
				if g_logits[v] > best_v {
					best_v = g_logits[v]
					best_i = v
				}
			}
			tok = best_i
		}

		for d := 0; d < D_MODEL; d += 1 {
			g_x[d] = g_model.emb[tok][d]
		}

		for l := 0; l < N_LAYERS; l += 1 {
			mla_layer_step(
				&g_model.layers[l],
				&g_cache,
				&g_model.rope_inv_freq,
				&g_mla_sc,
				g_x[:],
				l,
				pos,
			)

			// Verify absorbed latent attention == explicit KV decompression at prefill boundary
			if pos == PREFILL_LEN - 1 && l == 0 {
				err := verify_mla_absorption_equivalence(&g_model.layers[l], &g_cache, &g_mla_sc, l, pos)
				if err > max_abs_equiv_err {
					max_abs_equiv_err = err
				}
			}

			swiglu_ffn_step(&g_model.layers[l], &g_ffn_sc, g_x[:])
		}
		g_cache.len = pos + 1

		rmsnorm_simd(g_x[:], g_model.rms_final[:], g_norm_out[:], D_MODEL)
		for v := 0; v < VOCAB_SIZE; v += 1 {
			g_logits[v] = simd_dot(g_model.lm_head[v][:], g_norm_out[:], D_MODEL)
		}

		if (pos & 7) == 7 || pos == MAX_SEQ - 1 {
			h = hash_f32_slice(h, g_logits[:], 100000.0)
		}
	}

	if max_abs_equiv_err > 1e-4 {
		return 0xDEAD0001
	}

	// Hash compressed KV cache latents and decoupled RoPE keys across all layers and positions
	for l := 0; l < N_LAYERS; l += 1 {
		for pos := 0; pos < MAX_SEQ; pos += 1 {
			h = hash_f32_slice(h, g_cache.c_kv[l][pos][:], 100000.0)
			h = hash_f32_slice(h, g_cache.k_rope[l][pos][:], 100000.0)
		}
	}

	return h
}
