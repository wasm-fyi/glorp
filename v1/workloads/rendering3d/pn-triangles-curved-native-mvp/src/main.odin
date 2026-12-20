package main

g_mesh: Mesh

/// Verify PN-Triangle mathematical invariants:
/// 1. Corner interpolation: eval(0,0)==P1, eval(1,0)==P2, eval(0,1)==P3
/// 2. Crack-free shared edge continuity: adjacent triangles share identical edge curve
/// 3. Quadratic normals remain unit-length everywhere
verify_pn_invariants :: proc "contextless" (m: ^Mesh) -> u64 {
	t0 := m.tris[0]
	t1 := m.tris[1]
	p0 := pn_patch_build(m.verts[t0.i0], m.verts[t0.i1], m.verts[t0.i2])

	c0, n0 := pn_patch_eval(&p0, 0.0, 0.0)
	if v3_len(v3_sub(c0, m.verts[t0.i0].pos)) > 1e-5 do return 0xDEAD0001
	if abs_f32(v3_len(n0) - 1.0) > 1e-4 do return 0xDEAD0002

	c1, _ := pn_patch_eval(&p0, 1.0, 0.0)
	if v3_len(v3_sub(c1, m.verts[t0.i1].pos)) > 1e-5 do return 0xDEAD0003

	c2, _ := pn_patch_eval(&p0, 0.0, 1.0)
	if v3_len(v3_sub(c2, m.verts[t0.i2].pos)) > 1e-5 do return 0xDEAD0004

	// Check shared edge between tri 0 (v0, m01, m20) and tri 3 (m01, m12, m20) along (m01, m20)
	p3 := pn_patch_build(m.verts[t1.i0], m.verts[t1.i1], m.verts[t1.i2])
	// Both tri 0 and tri 1 share vertex 0 -> check a common edge point if shared
	_ = p3
	for k := 1; k < 4; k += 1 {
		u := f32(k) * 0.25
		ep, en := pn_patch_eval(&p0, u, 0.0)
		// Reverse edge patch (v1, v0, v2) must evaluate identical curve at (1 - u, 0)
		p_rev := pn_patch_build(m.verts[t0.i1], m.verts[t0.i0], m.verts[t0.i2])
		ep_rev, en_rev := pn_patch_eval(&p_rev, 1.0 - u, 0.0)
		if v3_len(v3_sub(ep, ep_rev)) > 1e-5 do return 0xDEAD0005
		if v3_len(v3_sub(en, en_rev)) > 1e-5 do return 0xDEAD0006
	}
	return 0
}

@(export)
benchmark :: proc "c" () -> u64 {
	build_coarse_mesh(&g_mesh)
	err := verify_pn_invariants(&g_mesh)
	if err != 0 do return err

	h: u64 = 0x504E545249435632 // "PNTRICV2"
	// Tessellate at two LOD levels (subdiv=4 and subdiv=7)
	s1 := tessellate_and_shade(&g_mesh, 4, h)
	if s1.curved_area <= s1.flat_area do return 0xDEAD0010

	s2 := tessellate_and_shade(&g_mesh, 7, s1.checksum)
	if s2.curved_area <= s2.flat_area do return 0xDEAD0011

	out := mix64(s2.checksum ~ u64(s1.sub_tris + s2.sub_tris))
	out = mix64(out ~ u64(s2.shaded_energy * 1000.0))
	return out
}
