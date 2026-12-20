package main

import "core:simd"

MAX_BODIES :: 512
MAX_EDGES :: 2048

Edge :: struct {
	u: u16,
	v: u16,
}

Graph :: struct {
	n:     int,
	m:     int,
	px:    [MAX_BODIES]f32,
	py:    [MAX_BODIES]f32,
	fx:    [MAX_BODIES]f32,
	fy:    [MAX_BODIES]f32,
	mass:  [MAX_BODIES]f32,
	deg:   [MAX_BODIES]u16,
	edges: [MAX_EDGES]Edge,
}

xorshift32 :: proc "contextless" (s: ^u32) -> u32 {
	x := s^
	x ~= x << 13
	x ~= x >> 17
	x ~= x << 5
	s^ = x
	return x
}

rand_unit_f32 :: proc "contextless" (s: ^u32) -> f32 {
	r := xorshift32(s) & 0xFFFFFF
	return (f32(r) / f32(0x1000000)) * 2.0 - 1.0
}

add_edge :: proc "contextless" (g: ^Graph, u, v: int) {
	if g.m >= MAX_EDGES || u == v {
		return
	}
	g.edges[g.m] = Edge{u = u16(u), v = u16(v)}
	g.m += 1
	g.deg[u] += 1
	g.deg[v] += 1
}

init_positions :: proc "contextless" (g: ^Graph, seed: u32, spread: f32) {
	rng := seed
	for i := 0; i < g.n; i += 1 {
		g.px[i] = rand_unit_f32(&rng) * spread
		g.py[i] = rand_unit_f32(&rng) * spread
		g.fx[i] = 0.0
		g.fy[i] = 0.0
		g.mass[i] = 1.0 + 0.12 * f32(g.deg[i])
	}
}

// 1. Watts-Strogatz small-world clustered graph
build_watts_strogatz :: proc "contextless" (g: ^Graph, n: int, seed: u32) {
	g.n = n
	g.m = 0
	for i := 0; i < n; i += 1 {
		g.deg[i] = 0
	}
	rng := seed
	for i := 0; i < n; i += 1 {
		for step := 1; step <= 2; step += 1 {
			target := (i + step) % n
			if (xorshift32(&rng) & 7) == 0 {
				target = int(xorshift32(&rng) % u32(n))
			}
			add_edge(g, i, target)
		}
	}
	init_positions(g, seed ~ 0x9e3779b9, 120.0)
}

// 2. Barabasi-Albert preferential attachment scale-free graph
build_barabasi_albert :: proc "contextless" (g: ^Graph, n: int, seed: u32) {
	g.n = n
	g.m = 0
	for i := 0; i < n; i += 1 {
		g.deg[i] = 0
	}
	// Seed 4-clique core
	for i := 0; i < 4; i += 1 {
		for j := i + 1; j < 4; j += 1 {
			add_edge(g, i, j)
		}
	}
	rng := seed
	for i := 4; i < n; i += 1 {
		total_deg := u32(g.m * 2)
		for e := 0; e < 3; e += 1 {
			pick := xorshift32(&rng) % total_deg
			acc: u32 = 0
			target := 0
			for j := 0; j < i; j += 1 {
				acc += u32(g.deg[j]) + 1
				if acc > pick {
					target = j
					break
				}
			}
			add_edge(g, i, target)
		}
	}
	init_positions(g, seed ~ 0xa5a55a5a, 140.0)
}

// 3. 2D grid with diagonal and long-range bridge chords
build_bridged_mesh :: proc "contextless" (g: ^Graph, cols, rows: int, seed: u32) {
	n := cols * rows
	g.n = n
	g.m = 0
	for i := 0; i < n; i += 1 {
		g.deg[i] = 0
	}
	for r := 0; r < rows; r += 1 {
		for c := 0; c < cols; c += 1 {
			u := r * cols + c
			if c + 1 < cols { add_edge(g, u, u + 1) }
			if r + 1 < rows { add_edge(g, u, u + cols) }
			if (r & 1) == 0 && c + 1 < cols && r + 1 < rows {
				add_edge(g, u, u + cols + 1)
			}
		}
	}
	rng := seed
	for b := 0; b < 32; b += 1 {
		u := int(xorshift32(&rng) % u32(n))
		v := int(xorshift32(&rng) % u32(n))
		add_edge(g, u, v)
	}
	init_positions(g, seed ~ 0x13572468, 100.0)
}

// Run Fruchterman-Reingold + Barnes-Hut Quadtree cooling layout
run_layout :: proc "contextless" (g: ^Graph, qt: ^Quadtree, iters: int) -> (f32, f32, i32) {
	n := g.n
	area :: f32(480.0 * 480.0)
	k := sqrt_f32(area / f32(n))
	k2 := k * k
	inv_k := 1.0 / k
	theta2 :: f32(0.65 * 0.65)
	soft2 :: f32(0.25)
	temp0 := f32(36.0)

	first_disp: f32 = 0.0
	last_disp: f32 = 0.0
	total_qt_nodes: i32 = 0

	for iter := 0; iter < iters; iter += 1 {
		progress := f32(iter) / f32(iters)
		one_m := 1.0 - progress
		temp := temp0 * one_m * sqrt_f32(one_m) + 0.15

		// Zero forces via SIMD128
		zero := F32x4{0, 0, 0, 0}
		i := 0
		for ; i + 4 <= n; i += 4 {
			arr := simd.to_array(zero)
			g.fx[i+0] = arr[0]; g.fx[i+1] = arr[1]; g.fx[i+2] = arr[2]; g.fx[i+3] = arr[3]
			g.fy[i+0] = arr[0]; g.fy[i+1] = arr[1]; g.fy[i+2] = arr[2]; g.fy[i+3] = arr[3]
		}
		for ; i < n; i += 1 {
			g.fx[i] = 0.0
			g.fy[i] = 0.0
		}

		// 1. Build Barnes-Hut quadtree
		qt_build(qt, g.px[:n], g.py[:n], g.mass[:n], n)
		total_qt_nodes += qt.node_count

		// 2. Repulsive forces O(N log N) + central gravity
		for b := 0; b < n; b += 1 {
			rfx, rfy := qt_repulse_body(qt, i32(b), g.px[b], g.py[b], k2, theta2, soft2)
			// Weak central gravity keeps disconnected components centered
			g.fx[b] += rfx - 0.03 * g.px[b] * g.mass[b]
			g.fy[b] += rfy - 0.03 * g.py[b] * g.mass[b]
		}

		// 3. Attractive spring forces along edges
		for e := 0; e < g.m; e += 1 {
			u := int(g.edges[e].u)
			v := int(g.edges[e].v)
			dx := g.px[v] - g.px[u]
			dy := g.py[v] - g.py[u]
			d := sqrt_f32(dx * dx + dy * dy + soft2)
			fa := d * inv_k
			afx := dx * fa
			afy := dy * fa
			g.fx[u] += afx
			g.fy[u] += afy
			g.fx[v] -= afx
			g.fy[v] -= afy
		}

		// 4. SIMD128 velocity clamping & position integration
		step_disp_sum: f32 = 0.0
		vt := F32x4{temp, temp, temp, temp}
		veps := F32x4{1e-6, 1e-6, 1e-6, 1e-6}
		vmin_b := F32x4{-320.0, -320.0, -320.0, -320.0}
		vmax_b := F32x4{320.0, 320.0, 320.0, 320.0}

		idx := 0
		for ; idx + 4 <= n; idx += 4 {
			vfx := F32x4{g.fx[idx], g.fx[idx + 1], g.fx[idx + 2], g.fx[idx + 3]}
			vfy := F32x4{g.fy[idx], g.fy[idx + 1], g.fy[idx + 2], g.fy[idx + 3]}
			vpx := F32x4{g.px[idx], g.px[idx + 1], g.px[idx + 2], g.px[idx + 3]}
			vpy := F32x4{g.py[idx], g.py[idx + 1], g.py[idx + 2], g.py[idx + 3]}

			d2 := vfx * vfx + vfy * vfy + veps
			d2_arr := simd.to_array(d2)
			mag_arr := [4]f32{
				sqrt_f32(d2_arr[0]),
				sqrt_f32(d2_arr[1]),
				sqrt_f32(d2_arr[2]),
				sqrt_f32(d2_arr[3]),
			}
			vmag := F32x4{mag_arr[0], mag_arr[1], mag_arr[2], mag_arr[3]}
			vcap := simd.min(vmag, vt)
			vscale := vcap / vmag

			ndx := vfx * vscale
			ndy := vfy * vscale
			npx := simd.clamp(vpx + ndx, vmin_b, vmax_b)
			npy := simd.clamp(vpy + ndy, vmin_b, vmax_b)

			ax := simd.to_array(npx)
			ay := simd.to_array(npy)
			ac := simd.to_array(vcap)
			for lane := 0; lane < 4; lane += 1 {
				g.px[idx + lane] = ax[lane]
				g.py[idx + lane] = ay[lane]
				step_disp_sum += ac[lane]
			}
		}
		for ; idx < n; idx += 1 {
			fx := g.fx[idx]
			fy := g.fy[idx]
			mag := sqrt_f32(fx * fx + fy * fy + 1e-6)
			cap := mag if mag < temp else temp
			scale := cap / mag
			nx := g.px[idx] + fx * scale
			ny := g.py[idx] + fy * scale
			if nx < -320.0 { nx = -320.0 } else if nx > 320.0 { nx = 320.0 }
			if ny < -320.0 { ny = -320.0 } else if ny > 320.0 { ny = 320.0 }
			g.px[idx] = nx
			g.py[idx] = ny
			step_disp_sum += cap
		}

		if iter == 0 {
			first_disp = step_disp_sum
		}
		last_disp = step_disp_sum
	}

	return first_disp, last_disp, total_qt_nodes
}
