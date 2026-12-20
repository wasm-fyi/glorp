package main

import "core:simd"

N_POSES :: 128

g_cache: ManifoldCache
g_poses: [N_POSES]BodyPose

fnv1a_u32 :: #force_inline proc "contextless" (h: u64, v: u32) -> u64 {
	return (h ~ u64(v)) * 1099511628211
}

sat_quant_i32 :: #force_inline proc "contextless" (x: f32, scale: f32) -> i32 {
	v := x * scale
	if v > 1000000.0 do v = 1000000.0
	if v < -1000000.0 do v = -1000000.0
	return i32(v)
}

lcg_next :: #force_inline proc "contextless" (s: ^u32) -> u32 {
	s^ = s^ * 1664525 + 1013904223
	return s^
}

lcg_float :: #force_inline proc "contextless" (s: ^u32, lo, hi: f32) -> f32 {
	r := lcg_next(s) >> 8
	t := f32(r) * (1.0 / 16777216.0)
	return lo + (hi - lo) * t
}

@(export)
benchmark :: proc "c" () -> u64 {
	cache_reset(&g_cache)
	stats: CacheStats

	rng: u32 = 0xCA4E2026
	for i := 0; i < N_POSES; i += 1 {
		g_poses[i].pos = vec3(
			f32(i % 16) * 1.1,
			f32(i / 16) * 0.9,
			lcg_float(&rng, -0.3, 0.3),
		)
		g_poses[i].rot = F32x4{0, 0, 0, 1}
	}

	for frame: u32 = 0; frame < 20; frame += 1 {
		// Smoothly drift body poses (causing occasional contact pruning & new corner contacts)
		for i := 0; i < N_POSES; i += 1 {
			drift_x: f32 = (i % 7 == 0 && frame > 6) ? 0.012 : 0.0015
			drift_y: f32 = (i % 11 == 0 && frame > 10) ? 0.009 : -0.0004
			g_poses[i].pos += vec3(drift_x, drift_y, 0.0008)

			// Slight yaw perturbation
			s := 0.004 * f32((i % 5) - 2)
			q := g_poses[i].rot + F32x4{0, s, 0, 0}
			qa := simd.to_array(q)
			inv_l := 1.0 / (qa[0]*qa[0] + qa[1]*qa[1] + qa[2]*qa[2] + qa[3]*qa[3])
			// Normalize linearly around unit quat
			g_poses[i].rot = q * F32x4(0.5 * (1.0 + inv_l))
		}

		// Refresh cached manifolds & evict stale pairs
		cache_refresh_and_evict(&g_cache, g_poses[:], frame, &stats)

		// Emit 180 contact pairs per frame (some persist across frames, some cycle out)
		for p: u32 = 0; p < 180; p += 1 {
			// Skip a subset of pairs mid-sim to exercise stale eviction
			if p >= 150 && ((p + frame) % 4) == 0 do continue

			ba := (p * 3) % (N_POSES - 1)
			bb := (ba + 1 + (p % 5)) % N_POSES
			if ba == bb do bb = (ba + 1) % N_POSES

			mf := cache_get_or_insert(&g_cache, ba, bb, vec3(0, 1, 0), frame)
			if mf == nil do return 0xDEAD0001

			// Generate 2..5 contact points per pair to exercise both warm-start & 4-pt area reducer
			pts_this_frame := 2 + ((p + frame) % 4)
			for c: u32 = 0; c < pts_this_frame; c += 1 {
				feat := (p << 4) | ((c + (frame / 6)) & 7)
				lx := -0.4 + 0.27 * f32(c)
				lz := ((c & 1) == 0) ? f32(-0.35) : f32(0.35)
				la := vec3(lx, 0.45, lz)
				lb := vec3(lx, -0.45, lz)

				np := ManifoldPoint{
					local_a = la,
					local_b = lb,
					world_a = transform_point(&g_poses[ba], la),
					world_b = transform_point(&g_poses[bb], lb),
					normal_impulse = 1.25 + 0.1 * f32(c),
					tangent1_impulse = 0.22,
					tangent2_impulse = -0.14,
					depth = 0.008 + 0.002 * f32(c),
					feature_id = feat,
					life_frames = 1,
				}
				hit, rep := add_contact_point(mf, np)
				if hit do stats.warm_hits += 1
				else do stats.new_points += 1
				if rep do stats.area_replaced += 1
			}

			// Simulate sequential impulse solver updating cached impulses
			for k := i32(0); k < mf.point_count; k += 1 {
				mf.pts[k].normal_impulse += 0.35
				mf.pts[k].tangent1_impulse *= 0.92
				mf.pts[k].tangent2_impulse += 0.03
			}
		}
	}

	h: u64 = 14695981039346656037
	h = fnv1a_u32(h, stats.warm_hits)
	h = fnv1a_u32(h, stats.new_points)
	h = fnv1a_u32(h, stats.drift_pruned)
	h = fnv1a_u32(h, stats.area_replaced)
	h = fnv1a_u32(h, stats.evicted)
	h = fnv1a_u32(h, g_cache.active_count)

	for i := 0; i < TABLE_CAP; i += 1 {
		slot := &g_cache.slots[i]
		if slot.state == 1 {
			h = fnv1a_u32(h, u32(slot.key & 0xFFFFFFFF))
			h = fnv1a_u32(h, u32(slot.point_count))
			for k := i32(0); k < slot.point_count; k += 1 {
				h = fnv1a_u32(h, u32(sat_quant_i32(slot.pts[k].normal_impulse, 1000.0)))
				h = fnv1a_u32(h, u32(sat_quant_i32(slot.pts[k].depth, 10000.0)))
				h = fnv1a_u32(h, u32(slot.pts[k].life_frames))
			}
		}
	}
	return h
}
