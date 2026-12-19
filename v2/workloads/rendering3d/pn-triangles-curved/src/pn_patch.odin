package main

import "core:simd"

MAX_VERTS :: 64
MAX_TRIS  :: 128

Vertex :: struct {
	pos: Vec3,
	nrm: Vec3,
}

TriIdx :: struct {
	i0, i1, i2: u16,
}

/// Vlachos PN-Triangle patch:
/// - 10 cubic Bézier geometry control points (b300..b111) stored as SIMD4 for vectorized eval
/// - 6 quadratic normal control points (n200..n101) stored as SIMD4
PNPatch :: struct {
	b300, b030, b003: F32x4,
	b210, b120, b021: F32x4,
	b012, b102, b201: F32x4,
	b111:             F32x4,
	n200, n020, n002: F32x4,
	n110, n011, n101: F32x4,
}

Mesh :: struct {
	verts:     [MAX_VERTS]Vertex,
	tris:      [MAX_TRIS]TriIdx,
	num_verts: int,
	num_tris:  int,
}

/// Build an icosahedron-derived low-poly geodesic mesh with analytic curved normals
/// and subtle harmonic displacement so curved PN patches differ meaningfully from flat faces.
build_coarse_mesh :: proc "contextless" (m: ^Mesh) {
	PHI :: f32(1.6180339887498948)
	base_pos := [12]Vec3{
		{-1,  PHI,  0}, { 1,  PHI,  0}, {-1, -PHI,  0}, { 1, -PHI,  0},
		{ 0, -1,  PHI}, { 0,  1,  PHI}, { 0, -1, -PHI}, { 0,  1, -PHI},
		{ PHI,  0, -1}, { PHI,  0,  1}, {-PHI,  0, -1}, {-PHI,  0,  1},
	}
	base_tris := [20][3]u16{
		{0, 11, 5}, {0, 5, 1}, {0, 1, 7}, {0, 7, 10}, {0, 10, 11},
		{1, 5, 9}, {5, 11, 4}, {11, 10, 2}, {10, 7, 6}, {7, 1, 8},
		{3, 9, 4}, {3, 4, 2}, {3, 2, 6}, {3, 6, 8}, {3, 8, 9},
		{4, 9, 5}, {2, 4, 11}, {6, 2, 10}, {8, 6, 7}, {9, 8, 1},
	}

	m.num_verts = 12
	for i := 0; i < 12; i += 1 {
		n := v3_norm(base_pos[i])
		// Anisotropic ellipsoid + subtle lobe modulation to exercise asymmetric tangent planes
		p := Vec3{n[0] * 1.25, n[1] * 0.92, n[2] * 1.12}
		grad := Vec3{p[0] / (1.25 * 1.25), p[1] / (0.92 * 0.92), p[2] / (1.12 * 1.12)}
		m.verts[i] = Vertex{pos = p, nrm = v3_norm(grad)}
	}

	// Subdivide once (1->4) into 42 vertices and 80 triangles? Wait: midpoint dedup for 20*4 = 80 tris, 42 verts
	// Use explicit edge midpoint table for crack-free shared vertex topology.
	m.num_tris = 0
	edge_mid_a: [30]u16
	edge_mid_b: [30]u16
	edge_mid_v: [30]u16
	num_edges := 0

	get_midpoint :: proc "contextless" (
		m: ^Mesh,
		a, b: u16,
		ea, eb, ev: ^[30]u16,
		ne: ^int,
	) -> u16 {
		lo := a < b ? a : b
		hi := a < b ? b : a
		for k := 0; k < ne^; k += 1 {
			if ea[k] == lo && eb[k] == hi do return ev[k]
		}
		p := v3_scale(v3_add(m.verts[lo].pos, m.verts[hi].pos), 0.5)
		// Project onto ellipsoid surface + slight pinched crease on equator
		n_dir := v3_norm(Vec3{p[0] / 1.25, p[1] / 0.92, p[2] / 1.12})
		r_mod := f32(1.0) + 0.14 * (n_dir[0] * n_dir[0] - n_dir[2] * n_dir[2])
		sp := Vec3{n_dir[0] * 1.25 * r_mod, n_dir[1] * 0.92 * r_mod, n_dir[2] * 1.12 * r_mod}
		grad := Vec3{sp[0] / (1.25 * 1.25), sp[1] / (0.92 * 0.92), sp[2] / (1.12 * 1.12)}
		idx := u16(m.num_verts)
		m.verts[m.num_verts] = Vertex{pos = sp, nrm = v3_norm(grad)}
		m.num_verts += 1

		ea[ne^] = lo
		eb[ne^] = hi
		ev[ne^] = idx
		ne^ += 1
		return idx
	}

	for t := 0; t < 20; t += 1 {
		v0 := base_tris[t][0]
		v1 := base_tris[t][1]
		v2 := base_tris[t][2]
		m01 := get_midpoint(m, v0, v1, &edge_mid_a, &edge_mid_b, &edge_mid_v, &num_edges)
		m12 := get_midpoint(m, v1, v2, &edge_mid_a, &edge_mid_b, &edge_mid_v, &num_edges)
		m20 := get_midpoint(m, v2, v0, &edge_mid_a, &edge_mid_b, &edge_mid_v, &num_edges)

		m.tris[m.num_tris] = TriIdx{v0, m01, m20}; m.num_tris += 1
		m.tris[m.num_tris] = TriIdx{v1, m12, m01}; m.num_tris += 1
		m.tris[m.num_tris] = TriIdx{v2, m20, m12}; m.num_tris += 1
		m.tris[m.num_tris] = TriIdx{m01, m12, m20}; m.num_tris += 1
	}
}

/// Construct Vlachos 10-point cubic Bézier geometry + 6-point quadratic normal patch.
pn_patch_build :: proc "contextless" (v0, v1, v2: Vertex) -> PNPatch {
	p1 := v0.pos
	p2 := v1.pos
	p3 := v2.pos
	n1 := v0.nrm
	n2 := v1.nrm
	n3 := v2.nrm

	w12 := v3_dot(v3_sub(p2, p1), n1)
	w21 := v3_dot(v3_sub(p1, p2), n2)
	w23 := v3_dot(v3_sub(p3, p2), n2)
	w32 := v3_dot(v3_sub(p2, p3), n3)
	w31 := v3_dot(v3_sub(p1, p3), n3)
	w13 := v3_dot(v3_sub(p3, p1), n1)

	inv3 :: f32(1.0 / 3.0)
	b210 := v3_scale(v3_sub(v3_add(v3_scale(p1, 2.0), p2), v3_scale(n1, w12)), inv3)
	b120 := v3_scale(v3_sub(v3_add(v3_scale(p2, 2.0), p1), v3_scale(n2, w21)), inv3)
	b021 := v3_scale(v3_sub(v3_add(v3_scale(p2, 2.0), p3), v3_scale(n2, w23)), inv3)
	b012 := v3_scale(v3_sub(v3_add(v3_scale(p3, 2.0), p2), v3_scale(n3, w32)), inv3)
	b102 := v3_scale(v3_sub(v3_add(v3_scale(p3, 2.0), p1), v3_scale(n3, w31)), inv3)
	b201 := v3_scale(v3_sub(v3_add(v3_scale(p1, 2.0), p3), v3_scale(n1, w13)), inv3)

	e := v3_scale(v3_add(v3_add(v3_add(b210, b120), v3_add(b021, b012)), v3_add(b102, b201)), 1.0 / 6.0)
	v := v3_scale(v3_add(v3_add(p1, p2), p3), inv3)
	b111 := v3_add(e, v3_scale(v3_sub(e, v), 0.5))

	// Quadratic normal control points
	calc_mid_normal :: proc "contextless" (pi, pj, ni, nj: Vec3) -> Vec3 {
		d := v3_sub(pj, pi)
		len2 := v3_dot(d, d)
		if len2 <= 1e-12 do return v3_norm(v3_add(ni, nj))
		vij := 2.0 * v3_dot(d, v3_add(ni, nj)) / len2
		return v3_norm(v3_sub(v3_add(ni, nj), v3_scale(d, vij)))
	}

	n110 := calc_mid_normal(p1, p2, n1, n2)
	n011 := calc_mid_normal(p2, p3, n2, n3)
	n101 := calc_mid_normal(p3, p1, n3, n1)

	return PNPatch{
		b300 = v3_to_simd4(p1),
		b030 = v3_to_simd4(p2),
		b003 = v3_to_simd4(p3),
		b210 = v3_to_simd4(b210),
		b120 = v3_to_simd4(b120),
		b021 = v3_to_simd4(b021),
		b012 = v3_to_simd4(b012),
		b102 = v3_to_simd4(b102),
		b201 = v3_to_simd4(b201),
		b111 = v3_to_simd4(b111),
		n200 = v3_to_simd4(n1),
		n020 = v3_to_simd4(n2),
		n002 = v3_to_simd4(n3),
		n110 = v3_to_simd4(n110),
		n011 = v3_to_simd4(n011),
		n101 = v3_to_simd4(n101),
	}
}

/// Evaluate cubic Bézier position and quadratic normal at barycentric (u, v, w), w = 1 - u - v,
/// using Wasm SIMD128 vector arithmetic across xyz lanes.
pn_patch_eval :: #force_inline proc "contextless" (patch: ^PNPatch, u, v: f32) -> (Vec3, Vec3) {
	w := 1.0 - u - v
	uu := u * u
	vv := v * v
	ww := w * w

	pos := patch.b300 * simd4_splat(ww * w) +
		patch.b030 * simd4_splat(uu * u) +
		patch.b003 * simd4_splat(vv * v) +
		patch.b210 * simd4_splat(3.0 * ww * u) +
		patch.b120 * simd4_splat(3.0 * w * uu) +
		patch.b201 * simd4_splat(3.0 * ww * v) +
		patch.b021 * simd4_splat(3.0 * uu * v) +
		patch.b102 * simd4_splat(3.0 * w * vv) +
		patch.b012 * simd4_splat(3.0 * u * vv) +
		patch.b111 * simd4_splat(6.0 * w * u * v)

	nrm := patch.n200 * simd4_splat(ww) +
		patch.n020 * simd4_splat(uu) +
		patch.n002 * simd4_splat(vv) +
		patch.n110 * simd4_splat(w * u) +
		patch.n011 * simd4_splat(u * v) +
		patch.n101 * simd4_splat(w * v)

	nrm = simd4_norm3(nrm)
	return simd4_to_v3(pos), simd4_to_v3(nrm)
}

TessStats :: struct {
	sub_tris:       u32,
	curved_area:    f32,
	flat_area:      f32,
	shaded_energy:  f32,
	checksum:       u64,
}

tessellate_and_shade :: proc "contextless" (m: ^Mesh, subdiv: int, init_hash: u64) -> TessStats {
	stats := TessStats{checksum = init_hash}
	light_dir := v3_norm(Vec3{0.577, 0.720, 0.385})
	view_dir  := v3_norm(Vec3{0.0, 0.25, 0.968})
	half_vec  := v3_norm(v3_add(light_dir, view_dir))

	// Grid of evaluated vertices for one patch: max (subdiv+1)*(subdiv+2)/2 <= 45 for subdiv<=8
	row_pos: [45]Vec3
	row_nrm: [45]Vec3

	inv_n := 1.0 / f32(subdiv)

	for t := 0; t < m.num_tris; t += 1 {
		tri := m.tris[t]
		v0 := m.verts[tri.i0]
		v1 := m.verts[tri.i1]
		v2 := m.verts[tri.i2]

		flat_cross := v3_cross(v3_sub(v1.pos, v0.pos), v3_sub(v2.pos, v0.pos))
		stats.flat_area += 0.5 * v3_len(flat_cross)

		patch := pn_patch_build(v0, v1, v2)

		// Evaluate triangular lattice (i + j <= subdiv)
		idx := 0
		row_start: [10]int
		for i := 0; i <= subdiv; i += 1 {
			row_start[i] = idx
			u := f32(i) * inv_n
			for j := 0; j <= subdiv - i; j += 1 {
				v := f32(j) * inv_n
				p, n := pn_patch_eval(&patch, u, v)
				row_pos[idx] = p
				row_nrm[idx] = n
				idx += 1
			}
		}

		// Assemble micro-triangles, compute curved surface area & Blinn-Phong radiance
		for i := 0; i < subdiv; i += 1 {
			r0 := row_start[i]
			r1 := row_start[i + 1]
			cnt := subdiv - i
			for j := 0; j < cnt; j += 1 {
				a := r0 + j
				b := r1 + j
				c := r0 + j + 1

				pa, pb, pc := row_pos[a], row_pos[b], row_pos[c]
				na, nb, nc := row_nrm[a], row_nrm[b], row_nrm[c]
				area := 0.5 * v3_len(v3_cross(v3_sub(pb, pa), v3_sub(pc, pa)))
				stats.curved_area += area
				stats.sub_tris += 1

				n_avg := v3_norm(v3_add(v3_add(na, nb), nc))
				ndotl := clamp_f32(v3_dot(n_avg, light_dir), 0.0, 1.0)
				ndoth := clamp_f32(v3_dot(n_avg, half_vec), 0.0, 1.0)
				spec := ndoth * ndoth
				spec = spec * spec
				spec = spec * spec
				rad := (0.12 + 0.72 * ndotl + 0.35 * spec) * area
				stats.shaded_energy += rad

				// Quantize centroid & normal into checksum using saturating f2i
				cent := v3_scale(v3_add(v3_add(pa, pb), pc), 1.0 / 3.0)
				qx := i32(clamp_f32(cent[0] * 4096.0, -32768.0, 32767.0))
				qy := i32(clamp_f32(cent[1] * 4096.0, -32768.0, 32767.0))
				qz := i32(clamp_f32(cent[2] * 4096.0, -32768.0, 32767.0))
				qrad := u32(clamp_f32(rad * 65536.0, 0.0, 16777215.0))
				packed := (u64(u16(qx)) << 48) | (u64(u16(qy)) << 32) | (u64(u16(qz)) << 16) | u64(u16(qrad))
				stats.checksum = mix64(stats.checksum ~ packed)

				if j + 1 < cnt {
					d := r1 + j + 1
					pd := row_pos[d]
					nd := row_nrm[d]
					area2 := 0.5 * v3_len(v3_cross(v3_sub(pb, pc), v3_sub(pd, pc)))
					stats.curved_area += area2
					stats.sub_tris += 1

					n_avg2 := v3_norm(v3_add(v3_add(nb, nc), nd))
					ndotl2 := clamp_f32(v3_dot(n_avg2, light_dir), 0.0, 1.0)
					rad2 := (0.12 + 0.72 * ndotl2) * area2
					stats.shaded_energy += rad2

					cent2 := v3_scale(v3_add(v3_add(pb, pc), pd), 1.0 / 3.0)
					q2 := u64(u32(clamp_f32((cent2[0] + cent2[1] + cent2[2] + 8.0) * 4096.0, 0.0, 1000000.0)))
					stats.checksum = mix64(stats.checksum ~ q2)
				}
			}
		}
	}
	return stats
}
