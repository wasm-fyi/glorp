package main

import "core:simd"

NUM_CITIES    :: 128
MAX_DISK      :: 1024
MAX_COMPACT   :: 2048

g_city_cells:   [NUM_CITIES]H3Index
g_disk_cells:   [MAX_DISK]H3Index
g_batch_cells:  [MAX_COMPACT]H3Index
g_work_cells:   [MAX_COMPACT]H3Index
g_compacted:    [MAX_COMPACT]H3Index
g_uncompacted:  [MAX_COMPACT]H3Index

fnv_mix :: #force_inline proc "contextless" (h: u64, v: u64) -> u64 {
	return (h ~ v) * 1099511628211
}

xorshift64 :: #force_inline proc "contextless" (s: ^u64) -> u64 {
	x := s^
	x ~= x << 13
	x ~= x >> 7
	x ~= x << 17
	s^ = x
	return x
}

@(export)
benchmark :: proc "c" () -> u64 {
	init_icosahedron()
	hash: u64 = 14695981039346656037
	rng: u64 = 0x517CC1B727220A95

	// 1. Snap 128 global geographic coordinates to H3 cells across resolutions 2..8
	for i in 0 ..< NUM_CITIES {
		r1 := xorshift64(&rng)
		r2 := xorshift64(&rng)
		lat := (f64(r1 & 0xFFFF) / 65535.0) * 170.0 - 85.0
		lon := (f64(r2 & 0xFFFF) / 65535.0) * 360.0 - 180.0
		res := 6 + (i % 4) // resolutions 6..9
		cell := geo_to_hex(lat, lon, res)
		g_city_cells[i] = cell

		// Verify parent hierarchy down to resolution 0
		cur := cell
		for pr := res - 1; pr >= 0; pr -= 1 {
			par := h3_cell_to_parent(cur, pr)
			if h3_get_res(par) != pr || h3_get_base_cell(par) != h3_get_base_cell(cell) {
				return 0xDEAD0001
			}
			cur = par
		}
		hash = fnv_mix(hash, cell)
	}

	// 2. Perform k-ring spiral traversals (k = 4 -> 61 cells, k = 8 -> 217 cells)
	for c_idx in 0 ..< 16 {
		center := g_city_cells[c_idx * 4]
		k: i32 = (c_idx & 1) == 0 ? 4 : 8
		expected_cnt := int(1 + 3 * k * (k + 1))
		cnt := grid_disk_spiral(center, k, g_disk_cells[:])
		if cnt != expected_cnt {
			return 0xDEAD0002
		}

		// Verify all disk cells have axial distance <= k using SIMD128 4-wide batch check
		_, _, cq, cr := h3_to_local_axial(center)
		within: u32 = 0
		i := 0
		for i + 4 <= cnt {
			_, _, q0, r0 := h3_to_local_axial(g_disk_cells[i + 0])
			_, _, q1, r1 := h3_to_local_axial(g_disk_cells[i + 1])
			_, _, q2, r2 := h3_to_local_axial(g_disk_cells[i + 2])
			_, _, q3, r3 := h3_to_local_axial(g_disk_cells[i + 3])
			within += simd_count_within_radius4(
				cq, cr,
				simd.i32x4{q0, q1, q2, q3},
				simd.i32x4{r0, r1, r2, r3},
				k,
			)
			i += 4
		}
		for i < cnt {
			_, _, q, r := h3_to_local_axial(g_disk_cells[i])
			if hex_distance_axial(cq, cr, q, r) <= k {
				within += 1
			}
			i += 1
		}
		if int(within) != cnt {
			return 0xDEAD0003
		}

		for j in 0 ..< cnt {
			hash = fnv_mix(hash, g_disk_cells[j])
		}
	}

	// 3. Build a 3-level hierarchical cell region (12 * 7 * 7 = 588 cells + partial fringe = 620 cells),
	// compact it, and uncompact it back to verify lossless round-trip!
	base_res := 5
	target_res := 7
	n_batch := 0
	lvl1: [7]H3Index
	lvl2: [7]H3Index
	for b in 0 ..< 12 {
		seed_cell := h3_cell_to_parent(geo_to_hex(37.7749 + f64(b) * 0.5, -122.4194 + f64(b) * 0.7, base_res), base_res)
		c1 := h3_cell_to_children(seed_cell, lvl1[:])
		for i in 0 ..< c1 {
			c2 := h3_cell_to_children(lvl1[i], lvl2[:])
			// Keep all 7 children for first 10 parents (full compaction), drop last child on b>=10 (partial fringe)
			limit := b < 10 ? c2 : (i < 5 ? c2 : c2 - 2)
			for j in 0 ..< limit {
				g_batch_cells[n_batch] = lvl2[j]
				n_batch += 1
			}
		}
	}

	sort_h3(g_batch_cells[:n_batch])
	// Deduplicate sorted batch in case seed cells overlapped
	uniq_n := 0
	for i in 0 ..< n_batch {
		if uniq_n == 0 || g_batch_cells[i] != g_batch_cells[uniq_n - 1] {
			g_batch_cells[uniq_n] = g_batch_cells[i]
			uniq_n += 1
		}
	}

	comp_n := compact_cells(g_batch_cells[:uniq_n], g_work_cells[:], g_compacted[:])
	if comp_n >= uniq_n {
		return 0xDEAD0004
	}
	uncomp_n := uncompact_cells(g_compacted[:comp_n], target_res, g_uncompacted[:])
	if uncomp_n != uniq_n {
		return 0xDEAD0005
	}
	for i in 0 ..< uniq_n {
		if g_uncompacted[i] != g_batch_cells[i] {
			return 0xDEAD0006
		}
	}

	hash = fnv_mix(hash, u64(uniq_n))
	hash = fnv_mix(hash, u64(comp_n))
	for i in 0 ..< comp_n {
		hash = fnv_mix(hash, g_compacted[i])
	}
	return hash
}
