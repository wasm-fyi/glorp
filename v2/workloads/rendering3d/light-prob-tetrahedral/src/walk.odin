package main

import "core:simd"

WalkResult :: struct {
	tet_idx:  i32,
	w:        [4]f32,
	steps:    i32,
	enclosed: bool,
}

// Compute 4 barycentric coordinates of point q inside positively oriented tet (p0, p1, p2, p3)
// using SIMD128 vector lanes for sub-tetrahedron signed volumes.
compute_barycentric_simd :: proc "contextless" (p0, p1, p2, p3, q: Vec3) -> [4]f32 {
	a := p0 - q
	b := p1 - q
	c := p2 - q
	d := p3 - q

	// Compute cross products of edges for opposite face normals
	c_bc := v3_cross(b, c)
	c_cd := v3_cross(c, d)
	c_db := v3_cross(d, b)
	c_ac := v3_cross(a, c)
	c_ad := v3_cross(a, d)
	c_ab := v3_cross(a, b)

	// Sub-tet signed volumes proportional to barycentric weights:
	// w0 ~ dot(d, b x c) = dot(q->d, (q->b) x (q->c))? Wait:
	// For oriented tet (p0, p1, p2, p3) with orient3d(p0, p1, p2, p3) > 0:
	// orient3d(q, p1, p2, p3) = det([q-p3, p1-p3, p2-p3])
	// = -det([p1-q, p2-q, p3-q])? Let's verify with standard (p1-p0, p2-p0, p3-p0):
	// det(b, c, d) = dot(b, c x d) = w0 * V6? Let's check with canonical tet:
	// p0=(1,0,0), p1=(0,1,0), p2=(0,0,1), p3=(0,0,0), q=(0.25, 0.25, 0.25).
	// a=(0.75,-0.25,-0.25), b=(-0.25,0.75,-0.25), c=(-0.25,-0.25,0.75), d=(-0.25,-0.25,-0.25).
	// Note orient3d(p0,p1,p2,p3) = det([1,0,0; 0,1,0; 0,0,1]) = +1 > 0.
	// det(b, c, d) = dot(b, c x d):
	// c x d = ((-0.25)(-0.25) - (0.75)(-0.25), (0.75)(-0.25) - (-0.25)(-0.25), (-0.25)(-0.25)-(-0.25)(-0.25))
	//       = (0.25, -0.25, 0.0).
	// dot(b, c x d) = (-0.25)(0.25) + (0.75)(-0.25) + 0 = -0.25! (Negative!)
	// Wait: so -det(b, c, d) = +0.25 = w0!
	// Let's check w1 = +det(a, c, d):
	// dot(a, c x d) = (0.75)(0.25) + (-0.25)(-0.25) = +0.25 = w1!
	// Let's check w2 = -det(a, b, d) = +det(a, d, b):
	// a x d = ((-0.25)(-0.25)-(-0.25)(-0.25), (-0.25)(-0.25)-(0.75)(-0.25), (0.75)(-0.25)-(-0.25)(-0.25))
	//       = (0, +0.25, -0.25).
	// dot(a x d, b) = (0.25)(0.75) + (-0.25)(-0.25) = +0.25 = w2!
	// Let's check w3 = +det(a, b, c) = dot(a x b, c):
	// a x b = ((-0.25)(-0.25)-(-0.25)(0.75), (-0.25)(-0.25)-(0.75)(-0.25), (0.75)(0.75)-(-0.25)(-0.25))
	//       = (+0.25, +0.25, +0.50).
	// dot(a x b, c) = (0.25)(-0.25) + (0.25)(-0.25) + (0.50)(0.75) = +0.25 = w3!
	_ = c_ac
	vx := F32x4{c_cd.x, c_cd.x, c_ad.x, c_ab.x}
	vy := F32x4{c_cd.y, c_cd.y, c_ad.y, c_ab.y}
	vz := F32x4{c_cd.z, c_cd.z, c_ad.z, c_ab.z}
	px := F32x4{-b.x, a.x, b.x, c.x}
	py := F32x4{-b.y, a.y, b.y, c.y}
	pz := F32x4{-b.z, a.z, b.z, c.z}
	_ = c_bc
	_ = c_db

	vols := vx * px + vy * py + vz * pz
	v0 := simd.extract(vols, 0)
	v1 := simd.extract(vols, 1)
	v2 := simd.extract(vols, 2)
	v3 := simd.extract(vols, 3)

	sum := v0 + v1 + v2 + v3
	if abs_f32(sum) <= 1e-18 {
		return [4]f32{0.25, 0.25, 0.25, 0.25}
	}
	inv := 1.0 / sum
	nvols := vols * F32x4{inv, inv, inv, inv}
	return [4]f32{
		simd.extract(nvols, 0),
		simd.extract(nvols, 1),
		simd.extract(nvols, 2),
		simd.extract(nvols, 3),
	}
}

walk_locate_tetrahedron :: proc "contextless" (
	m: ^DelaunayMesh,
	start_tet: i32,
	q: Vec3,
) -> WalkResult {
	cur := start_tet
	if cur < 0 || !m.tets[cur].active {
		cur = m.first_active
	}

	steps := i32(0)
	prev := i32(-1)

	for steps < 256 {
		steps += 1
		t := &m.tets[cur]
		w := compute_barycentric_simd(
			m.pts[t.v[0]], m.pts[t.v[1]], m.pts[t.v[2]], m.pts[t.v[3]], q,
		)

		min_i := i32(0)
		min_w := w[0]
		for k := i32(1); k < 4; k += 1 {
			if w[k] < min_w {
				min_w = w[k]
				min_i = k
			}
		}

		if min_w >= -1e-4 {
			// Clamp tiny negative epsilons and renormalize
			cw: [4]f32
			sum := f32(0.0)
			for k := 0; k < 4; k += 1 {
				cw[k] = w[k] < 0 ? 0 : w[k]
				sum += cw[k]
			}
			if sum > 1e-8 {
				inv := 1.0 / sum
				for k := 0; k < 4; k += 1 { cw[k] *= inv }
			}
			return WalkResult{tet_idx = cur, w = cw, steps = steps, enclosed = true}
		}

		// Try stepping across the most-negative barycentric face; avoid immediate 2-cycle
		next := t.nbr[min_i]
		if next == prev || next < 0 {
			// Pick best remaining negative-face neighbor that isn't prev
			alt_next := i32(-1)
			alt_w := f32(0.0)
			for k := i32(0); k < 4; k += 1 {
				if w[k] < -1e-4 && t.nbr[k] >= 0 && t.nbr[k] != prev {
					if w[k] < alt_w {
						alt_w = w[k]
						alt_next = t.nbr[k]
					}
				}
			}
			if alt_next >= 0 {
				next = alt_next
			}
		}

		if next < 0 {
			// Hit convex-hull boundary: clamp barycentric weights onto boundary face
			cw: [4]f32
			sum := f32(0.0)
			for k := 0; k < 4; k += 1 {
				cw[k] = w[k] < 0 ? 0 : w[k]
				sum += cw[k]
			}
			if sum > 1e-8 {
				inv := 1.0 / sum
				for k := 0; k < 4; k += 1 { cw[k] *= inv }
			} else {
				cw = [4]f32{0.25, 0.25, 0.25, 0.25}
			}
			return WalkResult{tet_idx = cur, w = cw, steps = steps, enclosed = false}
		}

		prev = cur
		cur = next
	}

	return WalkResult{tet_idx = cur, w = [4]f32{0.25, 0.25, 0.25, 0.25}, steps = steps, enclosed = false}
}
