package main

NUM_STRANDS :: 72
STRAND_SEGS :: 16
VERTS_PER_STRAND :: (STRAND_SEGS + 1) * 2
TRIS_PER_STRAND :: STRAND_SEGS * 2
MAX_HAIR_VERTS :: NUM_STRANDS * VERTS_PER_STRAND + 512
MAX_HAIR_TRIS :: NUM_STRANDS * TRIS_PER_STRAND + 1024

HairVertex :: struct {
	pos: Vec3,
	normal: Vec3,
	tangent: Vec3,
	u, v: f32,
	is_hair: f32,
}

HairMesh :: struct {
	verts: [MAX_HAIR_VERTS]HairVertex,
	indices: [MAX_HAIR_TRIS * 3]u32,
	vert_count: i32,
	tri_count: i32,
}

hash_u32 :: proc "contextless" (x: u32) -> f32 {
	v := (x ~ (x >> 16)) * 0x45d9f3b
	v = (v ~ (v >> 16)) * 0x45d9f3b
	v = v ~ (v >> 16)
	return f32(v & 0xFFFF) / 65535.0
}

add_hair_tri :: proc "contextless" (mesh: ^HairMesh, i0, i1, i2: u32) {
	if mesh.tri_count >= MAX_HAIR_TRIS do return
	base := mesh.tri_count * 3
	mesh.indices[base + 0] = i0
	mesh.indices[base + 1] = i1
	mesh.indices[base + 2] = i2
	mesh.tri_count += 1
}

build_head_and_hair_mesh :: proc "contextless" (mesh: ^HairMesh) {
	mesh.vert_count = 0
	mesh.tri_count = 0

	// 1. Subtle dark scalp/head proxy sphere (lat/lon 10x16)
	RINGS :: 10
	SECTORS :: 16
	head_base := u32(mesh.vert_count)
	for r := 0; r <= RINGS; r += 1 {
		theta := f32(r) / f32(RINGS) * f32(PI)
		st := m_sin(theta)
		ct := m_cos(theta)
		for s := 0; s <= SECTORS; s += 1 {
			phi := f32(s) / f32(SECTORS) * f32(TWO_PI)
			sp := m_sin(phi)
			cp := m_cos(phi)
			n := Vec3{st * cp, ct, st * sp}
			p := Vec3{n.x * 0.92, n.y * 1.02, n.z * 0.94}
			idx := mesh.vert_count
			mesh.vert_count += 1
			mesh.verts[idx] = HairVertex{
				pos = p,
				normal = v3_norm(n),
				tangent = v3_norm(Vec3{-sp, 0.0, cp}),
				u = f32(s) / f32(SECTORS),
				v = f32(r) / f32(RINGS),
				is_hair = 0.0,
			}
		}
	}
	for r := 0; r < RINGS; r += 1 {
		for s := 0; s < SECTORS; s += 1 {
			i0 := head_base + u32(r * (SECTORS + 1) + s)
			i1 := i0 + 1
			i2 := i0 + u32(SECTORS + 1)
			i3 := i2 + 1
			add_hair_tri(mesh, i0, i2, i1)
			add_hair_tri(mesh, i1, i2, i3)
		}
	}

	// 2. 72 layered hair ribbon strands draping over the crown in 3 radial tiers
	for st := 0; st < NUM_STRANDS; st += 1 {
		tier := st / 24
		slot := st % 24
		seed := u32(st * 977 + 17)

		az := (f32(slot) + (f32(tier) * 0.37) + (hash_u32(seed) - 0.5) * 0.28) / 24.0 * f32(TWO_PI)
		// Leave a slight face opening around az near 0 (+Z front face)
		if m_abs(m_sin(az - f32(HALF_PI))) < 0.22 && m_cos(az - f32(HALF_PI)) > 0.0 {
			az += 0.35
		}

		radius := 1.02 + f32(tier) * 0.065 + hash_u32(seed + 1) * 0.03
		wave_amp := 0.07 + 0.05 * hash_u32(seed + 2)
		wave_freq := 4.5 + 2.5 * hash_u32(seed + 3)
		wave_phase := hash_u32(seed + 4) * f32(TWO_PI)
		width := 0.13 + 0.04 * hash_u32(seed + 5)

		// Compute centerline points & tangents
		centers: [STRAND_SEGS + 1]Vec3
		normals: [STRAND_SEGS + 1]Vec3
		for k := 0; k <= STRAND_SEGS; k += 1 {
			t := f32(k) / f32(STRAND_SEGS) // 0 at crown, 1 at tips
			theta := 0.16 + t * (2.25 + f32(tier) * 0.12)
			s_th := m_sin(theta)
			c_th := m_cos(theta)

			// Gentle flare & curl wave as strands drape downward
			flare := radius + t * t * (0.28 + 0.08 * f32(tier)) + wave_amp * m_sin(t * wave_freq + wave_phase) * t
			swirl := az + 0.22 * m_sin(t * 3.2 + wave_phase)

			px := flare * s_th * m_cos(swirl)
			py := 1.08 * c_th - t * 0.32
			pz := flare * s_th * m_sin(swirl)
			centers[k] = Vec3{px, py, pz}
			normals[k] = v3_norm(Vec3{px, m_max(py, -0.2), pz})
		}

		strand_base := u32(mesh.vert_count)
		for k := 0; k <= STRAND_SEGS; k += 1 {
			t := f32(k) / f32(STRAND_SEGS)
			tang: Vec3
			if k == 0 {
				tang = v3_norm(v3_sub(centers[1], centers[0]))
			} else if k == STRAND_SEGS {
				tang = v3_norm(v3_sub(centers[STRAND_SEGS], centers[STRAND_SEGS - 1]))
			} else {
				tang = v3_norm(v3_sub(centers[k + 1], centers[k - 1]))
			}
			n := normals[k]
			side := v3_norm(v3_cross(tang, n))
			// Taper width toward tip
			half_w := width * (1.0 - 0.55 * t * t)

			p_left := v3_sub(centers[k], v3_scale(side, half_w))
			p_right := v3_add(centers[k], v3_scale(side, half_w))

			v_idx_l := mesh.vert_count
			mesh.vert_count += 1
			mesh.verts[v_idx_l] = HairVertex{
				pos = p_left,
				normal = n,
				tangent = tang,
				u = f32(st) * 0.137,
				v = t,
				is_hair = 1.0,
			}

			v_idx_r := mesh.vert_count
			mesh.vert_count += 1
			mesh.verts[v_idx_r] = HairVertex{
				pos = p_right,
				normal = n,
				tangent = tang,
				u = f32(st) * 0.137 + 0.11,
				v = t,
				is_hair = 1.0,
			}
		}

		for k := 0; k < STRAND_SEGS; k += 1 {
			l0 := strand_base + u32(k * 2)
			r0 := l0 + 1
			l1 := l0 + 2
			r1 := l0 + 3
			add_hair_tri(mesh, l0, r0, l1)
			add_hair_tri(mesh, r0, r1, l1)
		}
	}
}
