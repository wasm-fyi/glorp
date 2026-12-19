package main

HUNG_MAX_N :: 64
HUNG_INF   :: i64(1 << 50)

Hungarian_State :: struct {
	cost: [HUNG_MAX_N + 1][HUNG_MAX_N + 1]i64, // 1-indexed
	u:    [HUNG_MAX_N + 1]i64,
	v:    [HUNG_MAX_N + 1]i64,
	p:    [HUNG_MAX_N + 1]i32,
	way:  [HUNG_MAX_N + 1]i32,
	minv: [HUNG_MAX_N + 1]i64,
	used: [HUNG_MAX_N + 1]bool,
	ans:  [HUNG_MAX_N + 1]i32, // ans[row] = matched col (1..n)
}

g_hung: Hungarian_State

// Exact O(n^3) Kuhn-Munkres (Hungarian) Minimum-Cost Bipartite Assignment Solver
hungarian_solve :: proc "contextless" (hs: ^Hungarian_State, n: i32) -> (i64, bool) {
	for i: i32 = 0; i <= n; i += 1 {
		hs.u[i] = 0
		hs.v[i] = 0
		hs.p[i] = 0
		hs.way[i] = 0
	}

	for i: i32 = 1; i <= n; i += 1 {
		hs.p[0] = i
		j0: i32 = 0
		for j: i32 = 0; j <= n; j += 1 {
			hs.minv[j] = HUNG_INF
			hs.used[j] = false
		}

		for {
			hs.used[j0] = true
			i0 := hs.p[j0]
			delta := HUNG_INF
			j1: i32 = 0
			for j: i32 = 1; j <= n; j += 1 {
				if !hs.used[j] {
					cur := hs.cost[i0][j] - hs.u[i0] - hs.v[j]
					if cur < hs.minv[j] {
						hs.minv[j] = cur
						hs.way[j] = j0
					}
					if hs.minv[j] < delta {
						delta = hs.minv[j]
						j1 = j
					}
				}
			}
			for j: i32 = 0; j <= n; j += 1 {
				if hs.used[j] {
					hs.u[hs.p[j]] += delta
					hs.v[j] -= delta
				} else {
					hs.minv[j] -= delta
				}
			}
			j0 = j1
			if hs.p[j0] == 0 do break
		}

		for {
			j1 := hs.way[j0]
			hs.p[j0] = hs.p[j1]
			j0 = j1
			if j0 == 0 do break
		}
	}

	// Build row->col matching and verify exact primal-dual optimality (complementary slackness)
	seen_row: [HUNG_MAX_N + 1]bool
	for j: i32 = 1; j <= n; j += 1 {
		r := hs.p[j]
		if r < 1 || r > n || seen_row[r] do return 0, false
		seen_row[r] = true
		hs.ans[r] = j
	}

	primal_cost: i64 = 0
	dual_sum: i64 = 0
	for i: i32 = 1; i <= n; i += 1 {
		primal_cost += hs.cost[i][hs.ans[i]]
		dual_sum += hs.u[i] + hs.v[i]
		for j: i32 = 1; j <= n; j += 1 {
			// Dual feasibility: u[i] + v[j] <= cost[i][j]
			if hs.u[i] + hs.v[j] > hs.cost[i][j] do return 0, false
		}
	}
	if primal_cost != dual_sum do return 0, false
	return primal_cost, true
}

run_hungarian_suite :: proc "contextless" (h_in: u64) -> (u64, bool) {
	h := h_in
	hs := &g_hung
	rng: u64 = 0x48554E4741524941

	// 1. 32x32 2D Euclidean-squared geometric matching
	{
		N :: 32
		px, py, qx, qy: [N + 1]i64
		for i: i32 = 1; i <= N; i += 1 {
			px[i] = i64(splitmix64(&rng) % 1000)
			py[i] = i64(splitmix64(&rng) % 1000)
			qx[i] = i64(splitmix64(&rng) % 1000)
			qy[i] = i64(splitmix64(&rng) % 1000)
		}
		for i: i32 = 1; i <= N; i += 1 {
			for j: i32 = 1; j <= N; j += 1 {
				dx := px[i] - qx[j]
				dy := py[i] - qy[j]
				hs.cost[i][j] = dx * dx + dy * dy
			}
		}
		cost, ok := hungarian_solve(hs, N)
		if !ok do return 0xDEAD4001, false
		h = fnv1a_u64(h, transmute(u64)cost)
		for i: i32 = 1; i <= N; i += 1 do h = fnv1a_i32(h, hs.ans[i])
	}

	// 2. 48x48 Clustered structured cost matrix
	{
		N :: 48
		for i: i32 = 1; i <= N; i += 1 {
			for j: i32 = 1; j <= N; j += 1 {
				base := i64(((i * 17 + j * 31) ~ (i * j)) & 1023)
				noise := i64(splitmix64(&rng) % 250)
				hs.cost[i][j] = base + noise
			}
		}
		cost, ok := hungarian_solve(hs, N)
		if !ok do return 0xDEAD4002, false
		h = fnv1a_u64(h, transmute(u64)cost)
		for i: i32 = 1; i <= N; i += 1 do h = fnv1a_i32(h, hs.ans[i])
	}

	// 3. 64x64 Max-Weight Bipartite Assignment (via M - w_ij transformation)
	{
		N :: 64
		MAX_W :: i64(10000)
		for i: i32 = 1; i <= N; i += 1 {
			for j: i32 = 1; j <= N; j += 1 {
				w := i64(splitmix64(&rng) % u64(MAX_W))
				hs.cost[i][j] = MAX_W - w
			}
		}
		cost, ok := hungarian_solve(hs, N)
		if !ok do return 0xDEAD4003, false
		max_weight := i64(N) * MAX_W - cost
		h = fnv1a_u64(h, transmute(u64)max_weight)
		for i: i32 = 1; i <= N; i += 1 do h = fnv1a_i32(h, hs.ans[i])
	}

	return h, true
}
