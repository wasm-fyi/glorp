package main

g_ws: Hager_Workspace

splitmix64 :: proc "contextless" (state: ^u64) -> u64 {
	state^ += 0x9e3779b97f4a7c15
	z := state^
	z = (z ~ (z >> 30)) * 0xbf58476d1ce4e5b9
	z = (z ~ (z >> 27)) * 0x94d049bb133111eb
	return z ~ (z >> 31)
}

fnv_mix_u64 :: proc "contextless" (h_in, v: u64) -> u64 {
	h := h_in ~ v
	h *= 0x100000001b3
	h ~= h >> 33
	h *= 0xff51afd7ed558ccd
	h ~= h >> 33
	return h
}

fnv_mix_f64 :: proc "contextless" (h_in: u64, x: f64) -> u64 {
	scaled := x * 1e6
	q := i64(scaled + (scaled >= 0.0 ? 0.5 : -0.5))
	return fnv_mix_u64(h_in, u64(q))
}

build_advection_dense :: proc "contextless" (ws: ^Hager_Workspace, n: int, seed: u64) {
	rng := seed
	for i in 0 ..< n {
		for j in 0 ..< n {
			v := 0.0
			if i == j {
				v = 4.2 + 0.1 * f64(i % 7)
			} else if j == i + 1 {
				v = -1.1
			} else if i == j + 1 {
				v = -1.8
			} else if j == i + 3 || i == j + 3 {
				v = -0.35
			} else {
				r := f64(splitmix64(&rng) % 1000) / 1000.0
				v = (r - 0.5) * 0.04
			}
			ws.a[i * n + j] = v
		}
	}
}

build_ill_conditioned_banded :: proc "contextless" (ws: ^Hager_Workspace, n: int, diag_shift: f64) {
	for i in 0 ..< n {
		for j in 0 ..< n {
			v := 0.0
			if i == j {
				v = 2.0 + diag_shift + 0.00001 * f64(i)
			} else if j == i + 1 {
				v = -1.002
			} else if i == j + 1 {
				v = -0.998
			} else if j == i + 2 {
				v = -0.001
			}
			ws.a[i * n + j] = v
		}
	}
}

build_dense_skew_perturbed :: proc "contextless" (ws: ^Hager_Workspace, n: int, seed: u64) {
	rng := seed
	for i in 0 ..< n {
		for j in 0 ..< n {
			if i == j {
				ws.a[i * n + j] = 3.5 + 4.0 * f64(i) / f64(n)
			} else {
				r := f64(splitmix64(&rng) % 2001) - 1000.0
				skew := (i < j) ? 0.08 : -0.05
				ws.a[i * n + j] = skew + r * 0.00018
			}
		}
	}
}

verify_transpose_solve :: proc "contextless" (ws: ^Hager_Workspace, n: int) -> bool {
	for i in 0 ..< n {
		ws.xi[i] = f64((i % 7) - 3) * 0.5
	}
	lu_solve_transpose(&ws.lu, ws.xi[:n], ws.z[:n])
	max_err := 0.0
	for j in 0 ..< n {
		sum := 0.0
		for i in 0 ..< n {
			sum += ws.a[i * n + j] * ws.z[i]
		}
		err := abs_f64(sum - ws.xi[j])
		if err > max_err do max_err = err
	}
	return max_err < 1e-10
}

@(export)
benchmark :: proc "c" () -> u64 {
	digest: u64 = 0xcbf29ce484222325

	// Case 1: n=32 nonsymmetric matrix, verify against exact ||A^-1||_1 and A^T solve
	build_advection_dense(&g_ws, 32, 0x1122334455667788)
	r1, ok1 := hager_higham_estimate(&g_ws, 32)
	if !ok1 || !verify_transpose_solve(&g_ws, 32) do return 0xDEAD0001
	exact1 := exact_inv_norm1(&g_ws, 32)
	if r1.inv_norm1_est > exact1 * (1.0 + 1e-10) || r1.inv_norm1_est < exact1 * 0.5 {
		return 0xDEAD0002
	}
	digest = fnv_mix_u64(digest, u64(r1.iters))
	digest = fnv_mix_f64(digest, r1.kappa1_est)

	// Case 2: n=48 ill-conditioned nearly-singular tridiagonal-plus matrix
	build_ill_conditioned_banded(&g_ws, 48, 0.004)
	r2, ok2 := hager_higham_estimate(&g_ws, 48)
	if !ok2 do return 0xDEAD0003
	exact2 := exact_inv_norm1(&g_ws, 48)
	if r2.inv_norm1_est > exact2 * (1.0 + 1e-9) || r2.inv_norm1_est < exact2 * 0.5 {
		return 0xDEAD0004
	}
	digest = fnv_mix_u64(digest, u64(r2.iters))
	digest = fnv_mix_f64(digest, r2.kappa1_est)

	// Case 3: n=64 dense nonsymmetric matrix
	build_dense_skew_perturbed(&g_ws, 64, 0x9988776655443322)
	r3, ok3 := hager_higham_estimate(&g_ws, 64)
	if !ok3 do return 0xDEAD0005
	digest = fnv_mix_u64(digest, u64(r3.iters))
	digest = fnv_mix_f64(digest, r3.kappa1_est)

	// Case 4: n=80 dense + banded ill-conditioned matrix
	build_ill_conditioned_banded(&g_ws, 80, 0.0015)
	r4, ok4 := hager_higham_estimate(&g_ws, 80)
	if !ok4 || r4.kappa1_est < 500.0 do return 0xDEAD0006
	digest = fnv_mix_u64(digest, u64(r4.iters))
	digest = fnv_mix_f64(digest, r4.kappa1_est)

	return digest
}
