package main

import "core:simd"

g_tris: [MAX_TRIS]Triangle
g_prim_aabbs: [MAX_TRIS]AABB
g_morton: [MAX_TRIS]MortonEntry
g_bvh: LBVH

PI :: 3.14159265358979323846

sin_approx :: proc "contextless" (x_in: f32) -> f32 {
	// Range reduce to [-PI, PI]
	two_pi := f32(2.0 * PI)
	pi := f32(PI)
	x := x_in
	for x > pi { x -= two_pi }
	for x < -pi { x += two_pi }
	// 7th-order minimax/Taylor polynomial
	x2 := x * x
	return x * (1.0 - x2 * (1.0 / 6.0 - x2 * (1.0 / 120.0 - x2 * (1.0 / 5040.0))))
}

cos_approx :: proc "contextless" (x_in: f32) -> f32 {
	return sin_approx(x_in + f32(PI * 0.5))
}

fnv1a64 :: proc "contextless" (h_in, v: u64) -> u64 {
	h := h_in
	for s: u32 = 0; s < 64; s += 8 {
		h ~= (v >> s) & 0xFF
		h *= 1099511628211
	}
	return h
}

// Procedural scene: torus knot ribbon + clustered polyhedral rings + spiral shells (1536 triangles)
build_scene :: proc "contextless" (seed_offset: u32) -> int {
	idx := 0

	// 1. Torus (p=3, q=2)-style twisted ribbon: 128 segments x 4 quads = 512 tris -> 256 quads = 512 tris
	segs := 256
	for i in 0 ..< segs {
		t0 := f32(i) * (f32(2.0 * PI) / f32(segs))
		t1 := f32(i + 1) * (f32(2.0 * PI) / f32(segs))
		phase := f32(seed_offset) * 0.25

		c0 := F32x4{
			(2.0 + 0.65 * cos_approx(3.0 * t0 + phase)) * cos_approx(2.0 * t0),
			(2.0 + 0.65 * cos_approx(3.0 * t0 + phase)) * sin_approx(2.0 * t0),
			0.85 * sin_approx(3.0 * t0 + phase),
			0.0,
		}
		c1 := F32x4{
			(2.0 + 0.65 * cos_approx(3.0 * t1 + phase)) * cos_approx(2.0 * t1),
			(2.0 + 0.65 * cos_approx(3.0 * t1 + phase)) * sin_approx(2.0 * t1),
			0.85 * sin_approx(3.0 * t1 + phase),
			0.0,
		}

		r := f32(0.18 + 0.04 * sin_approx(5.0 * t0))
		off_a := F32x4{r * cos_approx(t0), r * sin_approx(t0), 0.14, 0.0}
		off_b := F32x4{-r * cos_approx(t0), -r * sin_approx(t0), -0.14, 0.0}

		p00 := c0 + off_a
		p01 := c0 + off_b
		p10 := c1 + off_a
		p11 := c1 + off_b

		g_tris[idx] = Triangle{v0 = p00, v1 = p10, v2 = p11}
		idx += 1
		g_tris[idx] = Triangle{v0 = p00, v1 = p11, v2 = p01}
		idx += 1
	}

	// 2. Clustered tetrahedral/faceted spires across 3D lattice (1024 triangles)
	rng := u64(0x9E3779B97F4A7C15) ~ u64(seed_offset) * 0xBF58476D1CE4E5B9
	for i in 0 ..< 256 {
		rng = rng * 6364136223846793005 + 1442695040888963407
		fx := f32(i32((rng >> 16) & 0x3FF) - 512) * 0.012
		rng = rng * 6364136223846793005 + 1442695040888963407
		fy := f32(i32((rng >> 16) & 0x3FF) - 512) * 0.012
		rng = rng * 6364136223846793005 + 1442695040888963407
		fz := f32(i32((rng >> 16) & 0x3FF) - 512) * 0.012

		s := f32(0.08 + f32((rng >> 8) & 0x1F) * 0.006)
		base := F32x4{fx, fy, fz, 0.0}
		a := base + F32x4{s, 0.0, 0.0, 0.0}
		b := base + F32x4{-0.5 * s, 0.866 * s, 0.0, 0.0}
		c := base + F32x4{-0.5 * s, -0.866 * s, 0.0, 0.0}
		d := base + F32x4{0.0, 0.0, 1.4 * s, 0.0}

		g_tris[idx] = Triangle{v0 = a, v1 = b, v2 = d}; idx += 1
		g_tris[idx] = Triangle{v0 = b, v1 = c, v2 = d}; idx += 1
		g_tris[idx] = Triangle{v0 = c, v1 = a, v2 = d}; idx += 1
		g_tris[idx] = Triangle{v0 = a, v1 = c, v2 = b}; idx += 1
	}

	return idx
}

@(export)
benchmark :: proc "c" () -> u64 {
	h: u64 = 14695981039346656037

	for scene_id: u32 = 0; scene_id < 3; scene_id += 1 {
		n := build_scene(scene_id)
		tris := g_tris[:n]
		aabbs := g_prim_aabbs[:n]
		entries := g_morton[:n]

		cbounds := compute_morton_codes(tris, aabbs, entries)
		radix_sort_morton(entries)
		if !verify_morton_sorted(entries) {
			return 0xDEAD0001
		}

		build_lbvh(&g_bvh, entries, aabbs)
		ok, leaf_sum := verify_lbvh_invariants(&g_bvh)
		if !ok {
			return 0xDEAD0002
		}

		h = fnv1a64(h, leaf_sum)
		h = fnv1a64(h, u64(entries[0].code))
		h = fnv1a64(h, u64(entries[n - 1].code))

		// Hash root bounds
		rmin := simd.to_array(g_bvh.nodes[g_bvh.root].bounds.bmin)
		rmax := simd.to_array(g_bvh.nodes[g_bvh.root].bounds.bmax)
		cmin := simd.to_array(cbounds.bmin)
		_ = cmin
		for k in 0 ..< 3 {
			h = fnv1a64(h, u64(transmute(u32)rmin[k]))
			h = fnv1a64(h, u64(transmute(u32)rmax[k]))
		}

		// Cast 48 deterministic rays & cross-check first 8 against brute force
		hits_total: u64 = 0
		for r: u32 = 0; r < 48; r += 1 {
			ang := f32(r) * (f32(2.0 * PI) / 48.0)
			z_off := f32(i32(r % 7) - 3) * 0.55
			orig := F32x4{7.0 * cos_approx(ang), 7.0 * sin_approx(ang), z_off, 0.0}
			target := F32x4{0.4 * sin_approx(ang * 2.0), 0.4 * cos_approx(ang * 3.0), -0.3 * z_off, 0.0}
			ray := make_ray(orig, target - orig)

			hit, visited := bvh_raycast(&g_bvh, tris, ray)
			h = fnv1a64(h, u64(visited))
			if hit.hit {
				hits_total += 1
				h = fnv1a64(h, u64(hit.prim_idx))
				h = fnv1a64(h, u64(transmute(u32)hit.t))
			}

			// Brute-force KAT on first 8 rays
			if r < 8 {
				bf_t := f32(1e30)
				bf_prim := i32(-1)
				for ti in 0 ..< n {
					ok_t, t_val := ray_triangle_mt(ray, tris[ti], bf_t)
					if ok_t {
						bf_t = t_val
						bf_prim = i32(ti)
					}
				}
				if hit.prim_idx != bf_prim {
					return 0xDEAD0003
				}
			}
		}
		h = fnv1a64(h, hits_total)

		// 12 AABB overlap queries with brute-force KAT on first 3
		for q: u32 = 0; q < 12; q += 1 {
			cx := f32(i32(q % 4) - 2) * 1.1
			cy := f32(i32(q / 4) - 1) * 1.1
			qbox := AABB{
				bmin = F32x4{cx - 0.8, cy - 0.8, -0.9, 0.0},
				bmax = F32x4{cx + 0.8, cy + 0.8, 0.9, 0.0},
			}
			cnt := bvh_aabb_query(&g_bvh, aabbs, qbox)
			if q < 3 {
				bf_cnt: u32 = 0
				for ti in 0 ..< n {
					if aabb_overlaps(aabbs[ti], qbox) {
						bf_cnt += 1
					}
				}
				if cnt != bf_cnt {
					return 0xDEAD0004
				}
			}
			h = fnv1a64(h, u64(cnt))
		}
	}

	return h
}
