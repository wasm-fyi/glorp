package main

import "core:simd"

g_dataset: Dataset
g_ws: LassoWorkspace
g_lasso_metrics: PathMetrics
g_enet_metrics: PathMetrics

fnv1a64_u64 :: proc "contextless" (h: u64, val: u64) -> u64 {
	x := h ~ val
	x *= 1099511628211
	return x
}

hash_f32_quad :: proc "contextless" (h: u64, v: F32x4, scale: f32) -> u64 {
	vs := F32x4{scale, scale, scale, scale}
	scaled := v * vs
	// Clamp to safe i32 range before saturating f32->i32 conversion
	lo := F32x4{-1000000000.0, -1000000000.0, -1000000000.0, -1000000000.0}
	hi := F32x4{ 1000000000.0,  1000000000.0,  1000000000.0,  1000000000.0}
	clamped := simd.min(simd.max(scaled, lo), hi)
	arr := simd.to_array(clamped)
	qi := I32x4{i32(arr[0]), i32(arr[1]), i32(arr[2]), i32(arr[3])}
	qarr := simd.to_array(qi)
	acc := h
	for lane := 0; lane < 4; lane += 1 {
		acc = fnv1a64_u64(acc, u64(u32(qarr[lane])))
	}
	return acc
}

hash_path_metrics :: proc "contextless" (h: u64, m: ^PathMetrics) -> u64 {
	acc := h
	for k := 0; k < N_LAMBDAS; k += 1 {
		acc = fnv1a64_u64(acc, u64(m.nnz[k]))
		acc = fnv1a64_u64(acc, u64(m.screened_cnt[k]))
		acc = fnv1a64_u64(acc, u64(i32(m.train_mse[k] * 10000.0)))
		acc = fnv1a64_u64(acc, u64(i32(m.val_mse[k] * 10000.0)))
		acc = fnv1a64_u64(acc, u64(i32(m.duality_gaps[k] * 100000.0)))
	}
	for j := 0; j < P_FEATS; j += 4 {
		vb := F32x4{m.final_beta[j], m.final_beta[j + 1], m.final_beta[j + 2], m.final_beta[j + 3]}
		acc = hash_f32_quad(acc, vb, 100000.0)
	}
	return acc
}

@(export)
benchmark :: proc "c" () -> u64 {
	build_synthetic_dataset(&g_dataset, 0xCAFEBABE12345678)

	// 1. Pure Lasso regularization path (alpha = 1.0)
	solve_elastic_net_path(&g_dataset, &g_ws, 1.0, &g_lasso_metrics)

	// 2. Elastic-Net regularization path (alpha = 0.70)
	solve_elastic_net_path(&g_dataset, &g_ws, 0.70, &g_enet_metrics)

	// Sanity check: final duality gap must be tight (< 0.05) and support non-trivial
	if g_lasso_metrics.duality_gaps[N_LAMBDAS - 1] > 0.05 || g_lasso_metrics.nnz[N_LAMBDAS - 1] == 0 {
		return 0xDEAD0001
	}
	if g_enet_metrics.duality_gaps[N_LAMBDAS - 1] > 0.05 || g_enet_metrics.nnz[N_LAMBDAS - 1] == 0 {
		return 0xDEAD0002
	}

	h: u64 = 14695981039346656037
	h = hash_path_metrics(h, &g_lasso_metrics)
	h = hash_path_metrics(h, &g_enet_metrics)
	return h
}
