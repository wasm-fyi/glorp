package main

g_mesh: DelaunayMesh

@(export)
benchmark :: proc "c" () -> u64 {
	if !build_delaunay_3d(&g_mesh) {
		return 0xDEAD0030
	}

	ok_inv, active_tets := verify_delaunay_invariants(&g_mesh)
	if !ok_inv {
		return 0xDEAD0031
	}

	h := u64(14695981039346656037)
	h = fnv1a64_u64(h, u64(active_tets))

	cur_tet := g_mesh.first_active
	enclosed_cnt := u64(0)
	total_steps := u64(0)
	rng := pcg_seed(0x57414C4B33445348, 29)

	// 1. 2048 coherent receiver points along smooth 3D Lissajous path inside probe hull
	for i := 0; i < 2048; i += 1 {
		t := f32(i) * 0.015
		// Deterministic triangle-wave smooth path inside [-8.5, 8.5] x [1.0, 8.5] x [-8.5, 8.5]
		u1 := f32((i * 7) % 1000) * 0.001
		u2 := f32((i * 13) % 1000) * 0.001
		s1 := u1 < 0.5 ? (u1 * 4.0 - 1.0) : (3.0 - u1 * 4.0)
		s2 := u2 < 0.5 ? (u2 * 4.0 - 1.0) : (3.0 - u2 * 4.0)
		q := Vec3{
			s1 * 7.5 + (pcg_f32(&rng) - 0.5) * 0.25,
			4.5 + s2 * 3.2,
			s2 * 7.5 + (f32(i & 31) - 16.0) * 0.05,
		}
		_ = t

		res := walk_locate_tetrahedron(&g_mesh, cur_tet, q)
		cur_tet = res.tet_idx
		total_steps += u64(res.steps)
		if res.enclosed { enclosed_cnt += 1 }

		tv := g_mesh.tets[res.tet_idx].v
		sh := sh_interpolate_simd(
			&g_mesh.sh[tv[0]], &g_mesh.sh[tv[1]],
			&g_mesh.sh[tv[2]], &g_mesh.sh[tv[3]],
			res.w[0], res.w[1], res.w[2], res.w[3],
		)

		n := v3_norm(Vec3{s1, 0.75, s2})
		irr := sh_eval_irradiance(&sh, n)
		if (i & 3) == 0 {
			h = fnv1a64_u64(h, quant_f32_u64(irr.x, 10000.0))
			h = fnv1a64_u64(h, quant_f32_u64(irr.y, 10000.0))
			h = fnv1a64_u64(h, quant_f32_u64(irr.z, 10000.0))
			h = fnv1a64_u64(h, u64(res.tet_idx))
		}
	}

	// 2. 512 random-jump queries across probe volume
	for i := 0; i < 512; i += 1 {
		q := Vec3{
			(pcg_f32(&rng) * 2.0 - 1.0) * 8.0,
			pcg_f32(&rng) * 7.5 + 1.0,
			(pcg_f32(&rng) * 2.0 - 1.0) * 8.0,
		}
		res := walk_locate_tetrahedron(&g_mesh, cur_tet, q)
		cur_tet = res.tet_idx
		total_steps += u64(res.steps)
		if res.enclosed { enclosed_cnt += 1 }

		tv := g_mesh.tets[res.tet_idx].v
		sh := sh_interpolate_simd(
			&g_mesh.sh[tv[0]], &g_mesh.sh[tv[1]],
			&g_mesh.sh[tv[2]], &g_mesh.sh[tv[3]],
			res.w[0], res.w[1], res.w[2], res.w[3],
		)
		irr := sh_eval_irradiance(&sh, Vec3{0, 1, 0})
		h = fnv1a64_u64(h, quant_f32_u64(irr.x + irr.y + irr.z, 10000.0))
	}

	if enclosed_cnt < 2300 {
		return 0xDEAD0032
	}

	h = fnv1a64_u64(h, enclosed_cnt)
	h = fnv1a64_u64(h, total_steps)
	return h
}
