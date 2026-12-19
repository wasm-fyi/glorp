package main

import "core:simd"

MAX_BVH_NODES :: 512
SAH_BINS :: 8

Aabb :: struct {
	bmin: Vec3,
	bmax: Vec3,
}

Ray :: struct {
	orig:    Vec3,
	dir:     Vec3,
	inv_dir: Vec3,
}

HitInfo :: struct {
	t:        f32,
	pos:      Vec3,
	normal:   Vec3,
	mat_id:   i32,
	light_id: i32,
	prim_id:  i32,
	hit:      bool,
}

BvhNode :: struct {
	bmin:        F32x4, // SIMD128 padded (x, y, z, 0)
	bmax:        F32x4,
	left_first:  i32,   // left child index if count == 0, else first prim idx
	prim_count:  i32,   // > 0 means leaf
}

Bvh :: struct {
	nodes:      [MAX_BVH_NODES]BvhNode,
	node_count: i32,
	prim_idx:   [MAX_PRIMS]i32,
	prim_aabb:  [MAX_PRIMS]Aabb,
	prim_cent:  [MAX_PRIMS]Vec3,
}

aabb_empty :: #force_inline proc "contextless" () -> Aabb {
	return Aabb{bmin = Vec3{1e30, 1e30, 1e30}, bmax = Vec3{-1e30, -1e30, -1e30}}
}

aabb_grow_pt :: #force_inline proc "contextless" (b: Aabb, p: Vec3) -> Aabb {
	return Aabb{bmin = v3_min(b.bmin, p), bmax = v3_max(b.bmax, p)}
}

aabb_grow_box :: #force_inline proc "contextless" (a, b: Aabb) -> Aabb {
	return Aabb{bmin = v3_min(a.bmin, b.bmin), bmax = v3_max(a.bmax, b.bmax)}
}

aabb_surface_area :: #force_inline proc "contextless" (b: Aabb) -> f32 {
	e := b.bmax - b.bmin
	if e[0] < 0.0 || e[1] < 0.0 || e[2] < 0.0 do return 0.0
	return 2.0 * (e[0] * e[1] + e[1] * e[2] + e[2] * e[0])
}

prim_compute_bounds :: proc "contextless" (p: Primitive) -> (Aabb, Vec3) {
	if p.kind == PRIM_SPHERE {
		r := p.e1[0]
		rv := Vec3{r, r, r}
		return Aabb{bmin = p.v0 - rv, bmax = p.v0 + rv}, p.v0
	}
	v1 := p.v0 + p.e1
	v2 := p.v0 + p.e2
	b := aabb_empty()
	b = aabb_grow_pt(b, p.v0)
	b = aabb_grow_pt(b, v1)
	b = aabb_grow_pt(b, v2)
	// Pad thin axis-aligned triangles slightly so slabs never degenerate
	eps := Vec3{1e-4, 1e-4, 1e-4}
	b.bmin -= eps
	b.bmax += eps
	c := (p.v0 + v1 + v2) * (1.0 / 3.0)
	return b, c
}

bvh_update_node_bounds :: proc "contextless" (bvh: ^Bvh, node_idx: i32) {
	node := &bvh.nodes[node_idx]
	b := aabb_empty()
	first := node.left_first
	for i: i32 = 0; i < node.prim_count; i += 1 {
		pid := bvh.prim_idx[first + i]
		b = aabb_grow_box(b, bvh.prim_aabb[pid])
	}
	node.bmin = F32x4{b.bmin[0], b.bmin[1], b.bmin[2], 0.0}
	node.bmax = F32x4{b.bmax[0], b.bmax[1], b.bmax[2], 0.0}
}

SahBin :: struct {
	bounds: Aabb,
	count:  i32,
}

bvh_subdivide :: proc "contextless" (bvh: ^Bvh, node_idx: i32) {
	node := &bvh.nodes[node_idx]
	if node.prim_count <= 2 || bvh.node_count + 2 >= MAX_BVH_NODES {
		return
	}

	first := node.left_first
	count := node.prim_count

	// Compute centroid bounding box
	cb := aabb_empty()
	for i: i32 = 0; i < count; i += 1 {
		cb = aabb_grow_pt(cb, bvh.prim_cent[bvh.prim_idx[first + i]])
	}

	best_axis: i32 = -1
	best_pos: f32 = 0.0
	bmin_arr := simd.to_array(node.bmin)
	bmax_arr := simd.to_array(node.bmax)
	parent_area := aabb_surface_area(Aabb{
		bmin = Vec3{bmin_arr[0], bmin_arr[1], bmin_arr[2]},
		bmax = Vec3{bmax_arr[0], bmax_arr[1], bmax_arr[2]},
	})
	best_cost := f32(count) * parent_area

	// 8-bin Surface Area Heuristic (SAH) sweep across X, Y, Z axes
	for axis: i32 = 0; axis < 3; axis += 1 {
		b_min := cb.bmin[axis]
		b_max := cb.bmax[axis]
		extent := b_max - b_min
		if extent <= 1e-6 do continue

		bins: [SAH_BINS]SahBin
		for k := 0; k < SAH_BINS; k += 1 {
			bins[k].bounds = aabb_empty()
			bins[k].count = 0
		}

		scale := f32(SAH_BINS) / extent
		for i: i32 = 0; i < count; i += 1 {
			pid := bvh.prim_idx[first + i]
			bi := i32((bvh.prim_cent[pid][axis] - b_min) * scale)
			if bi < 0 do bi = 0
			if bi >= SAH_BINS do bi = SAH_BINS - 1
			bins[bi].count += 1
			bins[bi].bounds = aabb_grow_box(bins[bi].bounds, bvh.prim_aabb[pid])
		}

		left_area: [SAH_BINS - 1]f32
		left_cnt: [SAH_BINS - 1]i32
		right_area: [SAH_BINS - 1]f32
		right_cnt: [SAH_BINS - 1]i32

		lb := aabb_empty()
		lc: i32 = 0
		for k := 0; k < SAH_BINS - 1; k += 1 {
			lb = aabb_grow_box(lb, bins[k].bounds)
			lc += bins[k].count
			left_area[k] = aabb_surface_area(lb)
			left_cnt[k] = lc
		}

		rb := aabb_empty()
		rc: i32 = 0
		for k := SAH_BINS - 1; k >= 1; k -= 1 {
			rb = aabb_grow_box(rb, bins[k].bounds)
			rc += bins[k].count
			right_area[k - 1] = aabb_surface_area(rb)
			right_cnt[k - 1] = rc
		}

		bin_width := extent / f32(SAH_BINS)
		for k := 0; k < SAH_BINS - 1; k += 1 {
			if left_cnt[k] == 0 || right_cnt[k] == 0 do continue
			cost := f32(left_cnt[k]) * left_area[k] + f32(right_cnt[k]) * right_area[k]
			if cost < best_cost {
				best_cost = cost
				best_axis = axis
				best_pos = b_min + f32(k + 1) * bin_width
			}
		}
	}

	if best_axis < 0 do return

	// In-place partition of prim_idx[first .. first+count]
	i := first
	j := first + count - 1
	for i <= j {
		if bvh.prim_cent[bvh.prim_idx[i]][best_axis] < best_pos {
			i += 1
		} else {
			tmp := bvh.prim_idx[i]
			bvh.prim_idx[i] = bvh.prim_idx[j]
			bvh.prim_idx[j] = tmp
			j -= 1
		}
	}

	left_count := i - first
	if left_count == 0 || left_count == count do return

	left_idx := bvh.node_count
	right_idx := bvh.node_count + 1
	bvh.node_count += 2

	bvh.nodes[left_idx].left_first = first
	bvh.nodes[left_idx].prim_count = left_count
	bvh.nodes[right_idx].left_first = i
	bvh.nodes[right_idx].prim_count = count - left_count

	node.left_first = left_idx
	node.prim_count = 0

	bvh_update_node_bounds(bvh, left_idx)
	bvh_update_node_bounds(bvh, right_idx)
	bvh_subdivide(bvh, left_idx)
	bvh_subdivide(bvh, right_idx)
}

bvh_build :: proc "contextless" (bvh: ^Bvh, s: ^Scene) {
	n := s.prim_count
	for i: i32 = 0; i < n; i += 1 {
		bvh.prim_idx[i] = i
		bvh.prim_aabb[i], bvh.prim_cent[i] = prim_compute_bounds(s.prims[i])
	}
	bvh.node_count = 1
	bvh.nodes[0].left_first = 0
	bvh.nodes[0].prim_count = n
	bvh_update_node_bounds(bvh, 0)
	bvh_subdivide(bvh, 0)
}

make_ray :: #force_inline proc "contextless" (orig, dir: Vec3) -> Ray {
	safe_inv :: #force_inline proc "contextless" (d: f32) -> f32 {
		if abs_f32(d) < 1e-12 do return d >= 0.0 ? 1e12 : -1e12
		return 1.0 / d
	}
	return Ray{
		orig = orig,
		dir = dir,
		inv_dir = Vec3{safe_inv(dir[0]), safe_inv(dir[1]), safe_inv(dir[2])},
	}
}

// Wasm SIMD128 slab ray-AABB intersection returning (hit, t_near) via multi-value
simd_aabb_hit :: #force_inline proc "contextless" (
	orig4, inv4, bmin4, bmax4: F32x4,
	t_min, t_max: f32,
) -> (bool, f32) {
	t0 := (bmin4 - orig4) * inv4
	t1 := (bmax4 - orig4) * inv4
	v_lo := simd.min(t0, t1)
	v_hi := simd.max(t0, t1)
	lo := simd.to_array(v_lo)
	hi := simd.to_array(v_hi)

	tn := max_f32(t_min, max_f32(lo[0], max_f32(lo[1], lo[2])))
	tf := min_f32(t_max, min_f32(hi[0], min_f32(hi[1], hi[2])))
	return tf >= tn, tn
}

intersect_prim :: #force_inline proc "contextless" (p: Primitive, r: Ray, t_min, t_max: f32) -> (bool, f32, Vec3) {
	if p.kind == PRIM_SPHERE {
		oc := r.orig - p.v0
		b := v3_dot(oc, r.dir)
		c := v3_dot(oc, oc) - p.e1[1]
		disc := b * b - c
		if disc < 0.0 do return false, t_max, Vec3{}
		sq := sqrt_f32(disc)
		t := -b - sq
		if t < t_min || t > t_max {
			t = -b + sq
			if t < t_min || t > t_max do return false, t_max, Vec3{}
		}
		hp := r.orig + r.dir * t
		n := (hp - p.v0) * (1.0 / p.e1[0])
		return true, t, n
	}

	// Möller-Trumbore ray-triangle intersection
	h := v3_cross(r.dir, p.e2)
	a := v3_dot(p.e1, h)
	if abs_f32(a) < 1e-8 do return false, t_max, Vec3{}
	f := 1.0 / a
	s := r.orig - p.v0
	u := f * v3_dot(s, h)
	if u < 0.0 || u > 1.0 do return false, t_max, Vec3{}
	q := v3_cross(s, p.e1)
	v := f * v3_dot(r.dir, q)
	if v < 0.0 || u + v > 1.0 do return false, t_max, Vec3{}
	t := f * v3_dot(p.e2, q)
	if t < t_min || t > t_max do return false, t_max, Vec3{}
	return true, t, p.n
}

bvh_intersect :: proc "contextless" (bvh: ^Bvh, s: ^Scene, r: Ray, t_min, t_max: f32) -> HitInfo {
	best := HitInfo{t = t_max, hit = false, mat_id = -1, light_id = -1, prim_id = -1}
	orig4 := F32x4{r.orig[0], r.orig[1], r.orig[2], 0.0}
	inv4 := F32x4{r.inv_dir[0], r.inv_dir[1], r.inv_dir[2], 0.0}

	ok_root, _ := simd_aabb_hit(orig4, inv4, bvh.nodes[0].bmin, bvh.nodes[0].bmax, t_min, best.t)
	if !ok_root do return best

	stack: [64]i32
	sp: i32 = 0
	stack[sp] = 0
	sp += 1

	for sp > 0 {
		sp -= 1
		idx := stack[sp]
		node := bvh.nodes[idx]
		if node.prim_count > 0 {
			for i: i32 = 0; i < node.prim_count; i += 1 {
				pid := bvh.prim_idx[node.left_first + i]
				p := s.prims[pid]
				hit, th, nh := intersect_prim(p, r, t_min, best.t)
				if hit {
					best.t = th
					best.hit = true
					best.normal = nh
					best.mat_id = p.mat_id
					best.light_id = p.light_id
					best.prim_id = pid
				}
			}
		} else {
			l_idx := node.left_first
			r_idx := l_idx + 1
			hl, dl := simd_aabb_hit(orig4, inv4, bvh.nodes[l_idx].bmin, bvh.nodes[l_idx].bmax, t_min, best.t)
			hr, dr := simd_aabb_hit(orig4, inv4, bvh.nodes[r_idx].bmin, bvh.nodes[r_idx].bmax, t_min, best.t)
			if hl && hr {
				// Push farther child first so nearer child is popped first
				if dl < dr {
					stack[sp] = r_idx; sp += 1
					stack[sp] = l_idx; sp += 1
				} else {
					stack[sp] = l_idx; sp += 1
					stack[sp] = r_idx; sp += 1
				}
			} else if hl {
				stack[sp] = l_idx; sp += 1
			} else if hr {
				stack[sp] = r_idx; sp += 1
			}
		}
	}

	if best.hit {
		best.pos = r.orig + r.dir * best.t
		if v3_dot(best.normal, r.dir) > 0.0 {
			best.normal = -best.normal
		}
	}
	return best
}

// Fast early-out shadow ray occlusion query for Next Event Estimation (NEE)
bvh_occluded :: proc "contextless" (bvh: ^Bvh, s: ^Scene, r: Ray, t_min, t_max: f32) -> bool {
	orig4 := F32x4{r.orig[0], r.orig[1], r.orig[2], 0.0}
	inv4 := F32x4{r.inv_dir[0], r.inv_dir[1], r.inv_dir[2], 0.0}

	ok_root, _ := simd_aabb_hit(orig4, inv4, bvh.nodes[0].bmin, bvh.nodes[0].bmax, t_min, t_max)
	if !ok_root do return false

	stack: [64]i32
	sp: i32 = 0
	stack[sp] = 0
	sp += 1

	for sp > 0 {
		sp -= 1
		node := bvh.nodes[stack[sp]]
		if node.prim_count > 0 {
			for i: i32 = 0; i < node.prim_count; i += 1 {
				pid := bvh.prim_idx[node.left_first + i]
				hit, _, _ := intersect_prim(s.prims[pid], r, t_min, t_max)
				if hit do return true
			}
		} else {
			l_idx := node.left_first
			r_idx := l_idx + 1
			hl, _ := simd_aabb_hit(orig4, inv4, bvh.nodes[l_idx].bmin, bvh.nodes[l_idx].bmax, t_min, t_max)
			hr, _ := simd_aabb_hit(orig4, inv4, bvh.nodes[r_idx].bmin, bvh.nodes[r_idx].bmax, t_min, t_max)
			if hl { stack[sp] = l_idx; sp += 1 }
			if hr { stack[sp] = r_idx; sp += 1 }
		}
	}
	return false
}

// Reference brute-force intersection (for BVH self-check verification)
scene_intersect_bruteforce :: proc "contextless" (s: ^Scene, r: Ray, t_min, t_max: f32) -> HitInfo {
	best := HitInfo{t = t_max, hit = false, mat_id = -1, light_id = -1, prim_id = -1}
	for i: i32 = 0; i < s.prim_count; i += 1 {
		p := s.prims[i]
		hit, th, nh := intersect_prim(p, r, t_min, best.t)
		if hit {
			best.t = th
			best.hit = true
			best.normal = nh
			best.mat_id = p.mat_id
			best.light_id = p.light_id
			best.prim_id = i
		}
	}
	if best.hit {
		best.pos = r.orig + r.dir * best.t
		if v3_dot(best.normal, r.dir) > 0.0 {
			best.normal = -best.normal
		}
	}
	return best
}
