package main

MAX_PROBES :: 136   // 4 super-tet vertices (0..3) + 128 real probes (4..131)
MAX_TETS   :: 4096
MAX_BAD    :: 512
MAX_CAVITY :: 1024

Tet :: struct {
	v:      [4]i32,
	nbr:    [4]i32,
	active: bool,
}

CavityFace :: struct {
	va, vb, vc: i32,
	outer_tet:  i32,
	outer_slot: i32,
	new_tet:    i32,
}

DelaunayMesh :: struct {
	pts:          [MAX_PROBES]Vec3,
	pts_d:        [MAX_PROBES]Vec3d,
	sh:           [MAX_PROBES]SHProbe,
	num_pts:      i32,
	tets:         [MAX_TETS]Tet,
	num_tets:     i32,
	free_stack:   [MAX_TETS]i32,
	free_top:     i32,
	bad_list:     [MAX_BAD]i32,
	is_bad:       [MAX_TETS]bool,
	cavity:       [MAX_CAVITY]CavityFace,
	first_active: i32,
}

// Local face opposite vertex f: ordered so (v[a], v[b], v[c]) is CCW viewed from v[f]
// when orient3d(v0, v1, v2, v3) > 0.
FACE_VERTS :: [4][3]i32{
	{1, 3, 2}, // opposite v0
	{0, 2, 3}, // opposite v1
	{0, 3, 1}, // opposite v2
	{0, 1, 2}, // opposite v3
}

alloc_tet :: proc "contextless" (m: ^DelaunayMesh) -> i32 {
	if m.free_top > 0 {
		m.free_top -= 1
		idx := m.free_stack[m.free_top]
		m.tets[idx].active = true
		return idx
	}
	idx := m.num_tets
	m.num_tets += 1
	m.tets[idx].active = true
	return idx
}

free_tet :: proc "contextless" (m: ^DelaunayMesh, idx: i32) {
	m.tets[idx].active = false
	m.free_stack[m.free_top] = idx
	m.free_top += 1
}

init_probe_cloud :: proc "contextless" (m: ^DelaunayMesh) {
	m.num_tets = 0
	m.free_top = 0
	m.first_active = -1
	for i := 0; i < MAX_TETS; i += 1 {
		m.tets[i].active = false
		m.is_bad[i] = false
	}

	// Super-tetrahedron enclosing [-20, 20]^3 with huge radius
	super := [4]Vec3d{
		{  0.0,  200.0,   0.0},
		{-200.0, -100.0, -200.0},
		{ 200.0, -100.0, -200.0},
		{  0.0, -100.0,  250.0},
	}
	if orient3d(super[0], super[1], super[2], super[3]) < 0 {
		tmp := super[1]
		super[1] = super[2]
		super[2] = tmp
	}
	for i := 0; i < 4; i += 1 {
		m.pts_d[i] = super[i]
		m.pts[i] = Vec3{f32(super[i].x), f32(super[i].y), f32(super[i].z)}
	}

	// 100 jittered 5x4x5 grid probes + 28 architectural alcove probes = 128 probes
	rng := pcg_seed(0x44454C41554E4159, 13)
	idx := 4
	for gz := 0; gz < 5; gz += 1 {
		for gy := 0; gy < 4; gy += 1 {
			for gx := 0; gx < 5; gx += 1 {
				jx := (pcg_f32(&rng) - 0.5) * 1.4
				jy := (pcg_f32(&rng) - 0.5) * 0.9
				jz := (pcg_f32(&rng) - 0.5) * 1.4
				px := f32(gx - 2) * 5.0 + jx
				py := f32(gy) * 3.0 + 0.5 + jy
				pz := f32(gz - 2) * 5.0 + jz
				m.pts[idx] = Vec3{px, py, pz}
				m.pts_d[idx] = Vec3d{f64(px), f64(py), f64(pz)}
				m.sh[idx] = sh_project_probe(m.pts[idx])
				idx += 1
			}
		}
	}
	for k := 0; k < 28; k += 1 {
		px := (pcg_f32(&rng) * 2.0 - 1.0) * 9.5
		py := pcg_f32(&rng) * 8.5 + 0.8
		pz := (pcg_f32(&rng) * 2.0 - 1.0) * 9.5
		m.pts[idx] = Vec3{px, py, pz}
		m.pts_d[idx] = Vec3d{f64(px), f64(py), f64(pz)}
		m.sh[idx] = sh_project_probe(m.pts[idx])
		idx += 1
	}
	m.num_pts = i32(idx)

	t0 := alloc_tet(m)
	m.tets[t0].v = [4]i32{0, 1, 2, 3}
	m.tets[t0].nbr = [4]i32{-1, -1, -1, -1}
}

// Find slot s in tet u such that u.nbr[s] == target
find_nbr_slot :: #force_inline proc "contextless" (m: ^DelaunayMesh, u, target: i32) -> i32 {
	if u < 0 { return -1 }
	for s := i32(0); s < 4; s += 1 {
		if m.tets[u].nbr[s] == target {
			return s
		}
	}
	return -1
}

// Check if two unordered vertex triples share an undirected edge
match_shared_faces :: proc "contextless" (m: ^DelaunayMesh, cav_count: i32) {
	// For each pair of cavity faces, match shared undirected edges (u, w) across new tets.
	// Cavity size in 3D Bowyer-Watson is small (typically 12..48 faces), so O(F^2) edge matching is fast & exact.
	for i := i32(0); i < cav_count; i += 1 {
		ti := m.cavity[i].new_tet
		// Local edge opposite vertex slot k (0, 1, 2) in tet (va, vb, vc, pi):
		// slot 0 -> edge (vb, vc), slot 1 -> edge (vc, va), slot 2 -> edge (va, vb)
		edges_i := [3][2]i32{
			{m.cavity[i].vb, m.cavity[i].vc},
			{m.cavity[i].vc, m.cavity[i].va},
			{m.cavity[i].va, m.cavity[i].vb},
		}
		for ei := i32(0); ei < 3; ei += 1 {
			if m.tets[ti].nbr[ei] >= 0 { continue }
			u0 := edges_i[ei][0]
			u1 := edges_i[ei][1]
			for j := i + 1; j < cav_count; j += 1 {
				tj := m.cavity[j].new_tet
				edges_j := [3][2]i32{
					{m.cavity[j].vb, m.cavity[j].vc},
					{m.cavity[j].vc, m.cavity[j].va},
					{m.cavity[j].va, m.cavity[j].vb},
				}
				for ej := i32(0); ej < 3; ej += 1 {
					w0 := edges_j[ej][0]
					w1 := edges_j[ej][1]
					if (u0 == w0 && u1 == w1) || (u0 == w1 && u1 == w0) {
						m.tets[ti].nbr[ei] = tj
						m.tets[tj].nbr[ej] = ti
						break
					}
				}
			}
		}
	}
}

build_delaunay_3d :: proc "contextless" (m: ^DelaunayMesh) -> bool {
	init_probe_cloud(m)

	for pi := i32(4); pi < m.num_pts; pi += 1 {
		p := m.pts_d[pi]
		bad_cnt := i32(0)

		for ti := i32(0); ti < m.num_tets; ti += 1 {
			if !m.tets[ti].active { continue }
			tv := m.tets[ti].v
			if insphere(m.pts_d[tv[0]], m.pts_d[tv[1]], m.pts_d[tv[2]], m.pts_d[tv[3]], p) > 1e-12 {
				if bad_cnt >= MAX_BAD { return false }
				m.bad_list[bad_cnt] = ti
				m.is_bad[ti] = true
				bad_cnt += 1
			}
		}
		if bad_cnt == 0 { return false }

		cav_cnt := i32(0)
		face_verts := FACE_VERTS
		for bi := i32(0); bi < bad_cnt; bi += 1 {
			bt := m.bad_list[bi]
			for f := i32(0); f < 4; f += 1 {
				nb := m.tets[bt].nbr[f]
				if nb >= 0 && m.is_bad[nb] { continue }
				if cav_cnt >= MAX_CAVITY { return false }
				fv := face_verts[f]
				va := m.tets[bt].v[fv[0]]
				vb := m.tets[bt].v[fv[1]]
				vc := m.tets[bt].v[fv[2]]
				// Ensure orient3d(va, vb, vc, p) > 0
				if orient3d(m.pts_d[va], m.pts_d[vb], m.pts_d[vc], p) < 0 {
					tmp := vb; vb = vc; vc = tmp
				}
				oslot := find_nbr_slot(m, nb, bt)
				m.cavity[cav_cnt] = CavityFace{
					va = va, vb = vb, vc = vc,
					outer_tet = nb, outer_slot = oslot, new_tet = -1,
				}
				cav_cnt += 1
			}
		}

		// Delete all bad tets before allocating new ones
		for bi := i32(0); bi < bad_cnt; bi += 1 {
			bt := m.bad_list[bi]
			m.is_bad[bt] = false
			free_tet(m, bt)
		}

		// Create new tets connecting cavity boundary faces to pi
		for ci := i32(0); ci < cav_cnt; ci += 1 {
			nt := alloc_tet(m)
			if nt >= MAX_TETS { return false }
			cf := &m.cavity[ci]
			cf.new_tet = nt
			m.tets[nt].v = [4]i32{cf.va, cf.vb, cf.vc, pi}
			m.tets[nt].nbr = [4]i32{-1, -1, -1, cf.outer_tet}
			if cf.outer_tet >= 0 && cf.outer_slot >= 0 {
				m.tets[cf.outer_tet].nbr[cf.outer_slot] = nt
			}
		}

		match_shared_faces(m, cav_cnt)
	}

	// Strip all tetrahedra touching the 4 super-tetrahedron vertices (indices 0..3)
	for ti := i32(0); ti < m.num_tets; ti += 1 {
		if !m.tets[ti].active { continue }
		tv := m.tets[ti].v
		if tv[0] < 4 || tv[1] < 4 || tv[2] < 4 || tv[3] < 4 {
			for f := i32(0); f < 4; f += 1 {
				nb := m.tets[ti].nbr[f]
				if nb >= 0 {
					slot := find_nbr_slot(m, nb, ti)
					if slot >= 0 {
						m.tets[nb].nbr[slot] = -1
					}
				}
			}
			free_tet(m, ti)
		} else if m.first_active < 0 {
			m.first_active = ti
		}
	}

	return m.first_active >= 0
}

verify_delaunay_invariants :: proc "contextless" (m: ^DelaunayMesh) -> (bool, i32) {
	active_cnt := i32(0)
	for ti := i32(0); ti < m.num_tets; ti += 1 {
		if !m.tets[ti].active { continue }
		active_cnt += 1
		tv := m.tets[ti].v
		if orient3d(m.pts_d[tv[0]], m.pts_d[tv[1]], m.pts_d[tv[2]], m.pts_d[tv[3]]) <= 0 {
			return false, 0
		}
		for f := i32(0); f < 4; f += 1 {
			nb := m.tets[ti].nbr[f]
			if nb >= 0 {
				if !m.tets[nb].active { return false, 0 }
				if find_nbr_slot(m, nb, ti) < 0 { return false, 0 }
			}
		}
		// Spot-check empty circumsphere against probes on every 8th tet
		if (ti & 7) == 0 {
			for pi := i32(4); pi < m.num_pts; pi += 1 {
				if pi == tv[0] || pi == tv[1] || pi == tv[2] || pi == tv[3] { continue }
				if insphere(m.pts_d[tv[0]], m.pts_d[tv[1]], m.pts_d[tv[2]], m.pts_d[tv[3]], m.pts_d[pi]) > 1e-6 {
					return false, 0
				}
			}
		}
	}
	return active_cnt > 200, active_cnt
}
