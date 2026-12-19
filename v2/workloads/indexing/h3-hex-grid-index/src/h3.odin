package main

import "core:simd"

H3Index :: u64

MAX_RES        :: 15
NUM_FACES      :: 20
INVALID_DIGIT  :: u64(7)
H3_MODE_CELL   :: u64(1)
SQRT7          :: 2.6457513110645906

// 20 Icosahedron face centers (pre-normalized 3D unit vectors) + tangent frames
FaceFrame :: struct {
	cx, cy, cz: f32,
	ux, uy, uz: f32,
	vx, vy, vz: f32,
}

g_faces: [NUM_FACES]FaceFrame
// Packed SOA face centers in 5 groups of 4 for SIMD128 4-way dot product
g_face_x: [5]simd.f32x4
g_face_y: [5]simd.f32x4
g_face_z: [5]simd.f32x4

// 6 axial/cube neighbor direction deltas: (dq, dr) with ds = -dq - dr
AXIAL_DIRS := [6][2]i32{
	{ 1,  0},
	{ 1, -1},
	{ 0, -1},
	{-1,  0},
	{-1,  1},
	{ 0,  1},
}

// Aperture-7 digit basis vectors in local axial (q, r) coordinates:
// 0 = center, 1..6 = ring neighbors; combined with sqrt(7) scale & rotation per level.
DIGIT_TO_AXIAL := [7][2]i32{
	{ 0,  0},
	{ 1,  0},
	{ 0,  1},
	{-1,  1},
	{-1,  0},
	{ 0, -1},
	{ 1, -1},
}

init_icosahedron :: proc "contextless" () {
	phi := (1.0 + m_sqrt(5.0)) * 0.5
	// 12 vertices of regular icosahedron
	raw_verts := [12][3]f64{
		{-1,  phi, 0}, { 1,  phi, 0}, {-1, -phi, 0}, { 1, -phi, 0},
		{ 0, -1,  phi}, { 0,  1,  phi}, { 0, -1, -phi}, { 0,  1, -phi},
		{ phi, 0, -1}, { phi, 0,  1}, {-phi, 0, -1}, {-phi, 0,  1},
	}
	verts: [12][3]f64
	for i in 0 ..< 12 {
		v := raw_verts[i]
		inv := 1.0 / m_sqrt(v[0]*v[0] + v[1]*v[1] + v[2]*v[2])
		verts[i] = {v[0] * inv, v[1] * inv, v[2] * inv}
	}

	// 20 triangular faces
	tri := [20][3]int{
		{0, 11, 5}, {0, 5, 1}, {0, 1, 7}, {0, 7, 10}, {0, 10, 11},
		{1, 5, 9}, {5, 11, 4}, {11, 10, 2}, {10, 7, 6}, {7, 1, 8},
		{3, 9, 4}, {3, 4, 2}, {3, 2, 6}, {3, 6, 8}, {3, 8, 9},
		{4, 9, 5}, {2, 4, 11}, {6, 2, 10}, {8, 6, 7}, {9, 8, 1},
	}

	for f in 0 ..< NUM_FACES {
		a := verts[tri[f][0]]
		b := verts[tri[f][1]]
		c := verts[tri[f][2]]
		cx := (a[0] + b[0] + c[0]) / 3.0
		cy := (a[1] + b[1] + c[1]) / 3.0
		cz := (a[2] + b[2] + c[2]) / 3.0
		cinv := 1.0 / m_sqrt(cx*cx + cy*cy + cz*cz)
		cx *= cinv; cy *= cinv; cz *= cinv

		// Local tangent u = normalize(b - a - dot(b - a, c) * c)
		dx := b[0] - a[0]; dy := b[1] - a[1]; dz := b[2] - a[2]
		d_dot_c := dx*cx + dy*cy + dz*cz
		ux := dx - d_dot_c*cx
		uy := dy - d_dot_c*cy
		uz := dz - d_dot_c*cz
		uinv := 1.0 / m_sqrt(ux*ux + uy*uy + uz*uz)
		ux *= uinv; uy *= uinv; uz *= uinv

		// v = c x u
		vx := cy*uz - cz*uy
		vy := cz*ux - cx*uz
		vz := cx*uy - cy*ux

		g_faces[f] = FaceFrame{
			cx = f32(cx), cy = f32(cy), cz = f32(cz),
			ux = f32(ux), uy = f32(uy), uz = f32(uz),
			vx = f32(vx), vy = f32(vy), vz = f32(vz),
		}
	}

	for grp in 0 ..< 5 {
		base := grp * 4
		g_face_x[grp] = simd.f32x4{g_faces[base+0].cx, g_faces[base+1].cx, g_faces[base+2].cx, g_faces[base+3].cx}
		g_face_y[grp] = simd.f32x4{g_faces[base+0].cy, g_faces[base+1].cy, g_faces[base+2].cy, g_faces[base+3].cy}
		g_face_z[grp] = simd.f32x4{g_faces[base+0].cz, g_faces[base+1].cz, g_faces[base+2].cz, g_faces[base+3].cz}
	}
}

h3_pack :: proc "contextless" (res: int, base_cell: int, digits: [MAX_RES]u64) -> H3Index {
	h: u64 = (H3_MODE_CELL << 59) | (u64(res & 0xF) << 52) | (u64(base_cell & 0x7F) << 45)
	for r in 0 ..< MAX_RES {
		d := r < res ? (digits[r] & 7) : INVALID_DIGIT
		shift := uint((MAX_RES - 1 - r) * 3)
		h |= d << shift
	}
	return h
}

h3_get_res :: #force_inline proc "contextless" (h: H3Index) -> int {
	return int((h >> 52) & 0xF)
}

h3_get_base_cell :: #force_inline proc "contextless" (h: H3Index) -> int {
	return int((h >> 45) & 0x7F)
}

h3_get_digit :: #force_inline proc "contextless" (h: H3Index, r: int) -> u64 {
	shift := uint((MAX_RES - 1 - r) * 3)
	return (h >> shift) & 7
}

h3_set_digit :: #force_inline proc "contextless" (h: H3Index, r: int, d: u64) -> H3Index {
	shift := uint((MAX_RES - 1 - r) * 3)
	mask := u64(7) << shift
	return (h & ~mask) | ((d & 7) << shift)
}

h3_cell_to_parent :: proc "contextless" (h: H3Index, parent_res: int) -> H3Index {
	cur_res := h3_get_res(h)
	if parent_res < 0 || parent_res > cur_res do return 0
	out := (h & ~u64(0xF << 52)) | (u64(parent_res) << 52)
	for r in parent_res ..< MAX_RES {
		out = h3_set_digit(out, r, INVALID_DIGIT)
	}
	return out
}

h3_cell_to_children :: proc "contextless" (h: H3Index, out: []H3Index) -> int {
	res := h3_get_res(h)
	if res >= MAX_RES do return 0
	next_res := res + 1
	base := (h & ~u64(0xF << 52)) | (u64(next_res) << 52)
	for d in u64(0) ..< 7 {
		out[d] = h3_set_digit(base, res, d)
	}
	return 7
}

// Find closest icosahedron face using SIMD128 4-way dot products
find_face_simd :: proc "contextless" (px, py, pz: f32) -> int {
	vx := simd.f32x4(px)
	vy := simd.f32x4(py)
	vz := simd.f32x4(pz)

	best_face := 0
	best_dot: f32 = -2.0
	for grp in 0 ..< 5 {
		dots := vx * g_face_x[grp] + vy * g_face_y[grp] + vz * g_face_z[grp]
		arr := transmute([4]f32)dots
		for lane in 0 ..< 4 {
			if arr[lane] > best_dot {
				best_dot = arr[lane]
				best_face = grp * 4 + lane
			}
		}
	}
	return best_face
}

// Round fractional axial coordinates (qf, rf) to exact nearest cube/axial hex (q, r)
cube_round :: proc "contextless" (qf, rf: f64) -> (i32, i32) {
	sf := -qf - rf
	q := m_round_i32(qf)
	r := m_round_i32(rf)
	s := m_round_i32(sf)

	dq := m_abs(f64(q) - qf)
	dr := m_abs(f64(r) - rf)
	ds := m_abs(f64(s) - sf)

	if dq > dr && dq > ds {
		q = -r - s
	} else if dr > ds {
		r = -q - s
	}
	return q, r
}

// Aperture-7 step decomposition: decompose (q, r) into parent (pq, pr) and remainder digit (0..6)
// Uses standard Eisenstein integer division by (2 + w) where norm(2 + w) = 7 (2^2 + 2 + 1 = 7)
// where w = e^(i*pi/3) corresponds to axial basis (1, 0) + w*(0, 1) -> q + r*w.
// Wait: in axial coords with 60-deg basis e1=(1,0), e2=(0,1):
// e1*w = (0,1), e2*w = (-1,1) (since w^2 = w - 1).
// Multiply (pq + pr*w) by (2 + w):
//   q' = 2*pq - pr
//   r' = pq + 3*pr
// Inverse:
//   7*pq = 3*q' + r'
//   7*pr = -q' + 2*r'
// Check: 7*(q' - (2*pq - pr)) gives small remainder in the 7-hex Voronoi cell!
eisenstein_div7 :: proc "contextless" (q, r: i32) -> (pq: i32, pr: i32, digit: u64) {
	num_q := 3 * q + r
	num_r := -q + 2 * r
	pq = m_round_i32(f64(num_q) / 7.0)
	pr = m_round_i32(f64(num_r) / 7.0)

	// Reconstruct parent center in child coordinates
	cq := 2 * pq - pr
	cr := pq + 3 * pr
	rem_q := q - cq
	rem_r := r - cr

	// Map remainder (rem_q, rem_r) in {-1, 0, 1} to digit 0..6
	for d in u64(0) ..< 7 {
		if DIGIT_TO_AXIAL[d][0] == rem_q && DIGIT_TO_AXIAL[d][1] == rem_r {
			return pq, pr, d
		}
	}
	// Fallback: nearest neighbor in case of boundary tie
	best_d := u64(0)
	best_dist: i32 = 999
	for d in u64(0) ..< 7 {
		dq := rem_q - DIGIT_TO_AXIAL[d][0]
		dr := rem_r - DIGIT_TO_AXIAL[d][1]
		ds := -dq - dr
		dist := (dq < 0 ? -dq : dq) + (dr < 0 ? -dr : dr) + (ds < 0 ? -ds : ds)
		if dist < best_dist {
			best_dist = dist
			best_d = d
		}
	}
	return pq, pr, best_d
}

// Geo (lat_deg, lon_deg) -> H3Index at resolution `res` (0..10)
geo_to_hex :: proc "contextless" (lat_deg, lon_deg: f64, res: int) -> H3Index {
	lat := lat_deg * DEG2RAD
	lon := lon_deg * DEG2RAD
	clat := m_cos(lat)
	px := clat * m_cos(lon)
	py := clat * m_sin(lon)
	pz := m_sin(lat)

	face := find_face_simd(f32(px), f32(py), f32(pz))
	ff := g_faces[face]

	// Gnomonic projection onto face tangent plane
	dot_c := px*f64(ff.cx) + py*f64(ff.cy) + pz*f64(ff.cz)
	if dot_c < 0.2 do dot_c = 0.2
	gx := (px*f64(ff.ux) + py*f64(ff.uy) + pz*f64(ff.uz)) / dot_c
	gy := (px*f64(ff.vx) + py*f64(ff.vy) + pz*f64(ff.vz)) / dot_c

	// Scale tangent coords to resolution-res hex grid (stay strictly inside base Voronoi cell)
	scale := 0.35
	for _ in 0 ..< res {
		scale *= SQRT7
	}
	sx := gx * scale
	sy := gy * scale

	// Cartesian -> 60-degree axial basis: e1=(1,0), e2=(1/2, sqrt(3)/2)
	INV_SQRT3 :: 0.57735026918962576451
	rf := sy * (2.0 * INV_SQRT3)
	qf := sx - 0.5 * rf
	q, r := cube_round(qf, rf)

	digits: [MAX_RES]u64
	for lv := res - 1; lv >= 0; lv -= 1 {
		pq, pr, d := eisenstein_div7(q, r)
		digits[lv] = d
		q = pq
		r = pr
	}

	// Encode coarse base offset (q, r) inside base_cell (20 faces * 6 sub-cells = 120 < 122)
	sub := int(((q + 3) * 7 + (r + 3)) % 6)
	if sub < 0 do sub += 6
	base_cell := face * 6 + sub
	return h3_pack(res, base_cell, digits)
}

// Reconstruct local axial (q, r) relative to base cell from H3Index digits
h3_to_local_axial :: proc "contextless" (h: H3Index) -> (face: int, res: int, q: i32, r: i32) {
	res = h3_get_res(h)
	bc := h3_get_base_cell(h)
	face = bc / 6
	q = 0
	r = 0
	for lv in 0 ..< res {
		d := h3_get_digit(h, lv)
		// Multiply (q, r) by (2 + w) and add remainder digit
		nq := 2*q - r + DIGIT_TO_AXIAL[d][0]
		nr := q + 3*r + DIGIT_TO_AXIAL[d][1]
		q = nq
		r = nr
	}
	return face, res, q, r
}

// Encode local axial (q, r) on a face at resolution `res` back into H3Index
local_axial_to_h3 :: proc "contextless" (face, res: int, q_in, r_in: i32, orig_base: int) -> H3Index {
	q := q_in
	r := r_in
	digits: [MAX_RES]u64
	for lv := res - 1; lv >= 0; lv -= 1 {
		pq, pr, d := eisenstein_div7(q, r)
		digits[lv] = d
		q = pq
		r = pr
	}
	_ = face
	return h3_pack(res, orig_base, digits)
}

hex_distance_axial :: #force_inline proc "contextless" (q1, r1, q2, r2: i32) -> i32 {
	dq := q1 - q2
	dr := r1 - r2
	ds := -dq - dr
	aq := dq < 0 ? -dq : dq
	ar := dr < 0 ? -dr : dr
	as := ds < 0 ? -ds : ds
	return (aq + ar + as) / 2
}

// K-ring spiral traversal around `center`, returning 1 + 3*k*(k+1) cells
grid_disk_spiral :: proc "contextless" (center: H3Index, k: i32, out: []H3Index) -> int {
	face, res, cq, cr := h3_to_local_axial(center)
	bc := h3_get_base_cell(center)
	idx := 0
	out[idx] = center
	idx += 1

	for ring: i32 = 1; ring <= k; ring += 1 {
		// Start at center + dir[4] * ring
		q := cq + AXIAL_DIRS[4][0] * ring
		r := cr + AXIAL_DIRS[4][1] * ring
		for side in 0 ..< 6 {
			dq := AXIAL_DIRS[side][0]
			dr := AXIAL_DIRS[side][1]
			for _ in 0 ..< ring {
				out[idx] = local_axial_to_h3(face, res, q, r, bc)
				idx += 1
				q += dq
				r += dr
			}
		}
	}
	return idx
}

// SIMD128 batch axial cube distance check for 4 candidate cells simultaneously
simd_count_within_radius4 :: proc "contextless" (cq, cr: i32, q4, r4: simd.i32x4, radius: i32) -> u32 {
	dq := simd.i32x4(cq) - q4
	dr := simd.i32x4(cr) - r4
	ds := -dq - dr
	dist := simd.shr(simd.abs(dq) + simd.abs(dr) + simd.abs(ds), 1)
	ok := simd.lanes_le(dist, simd.i32x4(radius))
	bs := simd.extract_msbs(ok)
	mask := u32(transmute(u8)bs)
	cnt: u32 = 0
	for b in 0 ..< 4 {
		cnt += (mask >> uint(b)) & 1
	}
	return cnt
}

// Sort H3Index slice (in-place quicksort)
sort_h3 :: proc "contextless" (arr: []H3Index) {
	n := len(arr)
	if n <= 1 do return
	if n <= 16 {
		for i in 1 ..< n {
			key := arr[i]
			j := i - 1
			for j >= 0 && arr[j] > key {
				arr[j + 1] = arr[j]
				j -= 1
			}
			arr[j + 1] = key
		}
		return
	}
	pivot := arr[n / 2]
	i := 0
	j := n - 1
	for i <= j {
		for arr[i] < pivot do i += 1
		for arr[j] > pivot do j -= 1
		if i <= j {
			arr[i], arr[j] = arr[j], arr[i]
			i += 1
			j -= 1
		}
	}
	if j > 0 do sort_h3(arr[:j + 1])
	if i < n - 1 do sort_h3(arr[i:])
}

// Compact a set of H3 cells at `res` by iteratively merging complete 7-child sibling groups
compact_cells :: proc "contextless" (in_cells: []H3Index, work: []H3Index, out: []H3Index) -> int {
	n := len(in_cells)
	if n == 0 do return 0
	for i in 0 ..< n {
		work[i] = in_cells[i]
	}
	sort_h3(work[:n])

	// Deduplicate sorted input
	uniq := 0
	for i in 0 ..< n {
		if uniq == 0 || work[i] != work[uniq - 1] {
			work[uniq] = work[i]
			uniq += 1
		}
	}

	out_n := 0
	cur_n := uniq
	for cur_n > 0 {
		next_n := 0
		i := 0
		for i < cur_n {
			c := work[i]
			r := h3_get_res(c)
			if r == 0 {
				out[out_n] = c
				out_n += 1
				i += 1
				continue
			}
			p := h3_cell_to_parent(c, r - 1)
			// Check if 7 consecutive elements share parent `p` with digits 0..6
			if i + 6 < cur_n {
				all_match := true
				for d in u64(0) ..< 7 {
					cand := work[i + int(d)]
					if h3_get_res(cand) != r || h3_cell_to_parent(cand, r - 1) != p || h3_get_digit(cand, r - 1) != d {
						all_match = false
						break
					}
				}
				if all_match {
					// Keep parent for next compaction pass in `work`
					work[next_n] = p
					next_n += 1
					i += 7
					continue
				}
			}
			out[out_n] = c
			out_n += 1
			i += 1
		}
		cur_n = next_n
		if cur_n > 1 {
			sort_h3(work[:cur_n])
		}
	}
	sort_h3(out[:out_n])
	return out_n
}

uncompact_cells :: proc "contextless" (compacted: []H3Index, target_res: int, out: []H3Index) -> int {
	// Iterative expansion queue using two buffers
	out_n := 0
	children: [7]H3Index
	for i in 0 ..< len(compacted) {
		c := compacted[i]
		r := h3_get_res(c)
		if r == target_res {
			out[out_n] = c
			out_n += 1
			continue
		}
		// Expand using small local stack (max depth <= 15 -> max 7^3=343 here, or iterative)
		stack: [512]H3Index
		sp := 1
		stack[0] = c
		for sp > 0 {
			sp -= 1
			cur := stack[sp]
			cr := h3_get_res(cur)
			if cr == target_res {
				out[out_n] = cur
				out_n += 1
			} else {
				cnt := h3_cell_to_children(cur, children[:])
				for j in 0 ..< cnt {
					stack[sp] = children[j]
					sp += 1
				}
			}
		}
	}
	sort_h3(out[:out_n])
	return out_n
}
