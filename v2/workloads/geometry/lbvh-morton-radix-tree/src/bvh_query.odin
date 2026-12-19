package main

import "core:simd"

Ray :: struct {
	orig:    F32x4,
	dir:     F32x4,
	inv_dir: F32x4,
}

RayHit :: struct {
	t:        f32,
	prim_idx: i32,
	hit:      bool,
}

dot3 :: proc "contextless" (a, b: F32x4) -> f32 {
	p := simd.to_array(a * b)
	return p[0] + p[1] + p[2]
}

cross3 :: proc "contextless" (a, b: F32x4) -> F32x4 {
	aa := simd.to_array(a)
	bb := simd.to_array(b)
	return F32x4{
		aa[1] * bb[2] - aa[2] * bb[1],
		aa[2] * bb[0] - aa[0] * bb[2],
		aa[0] * bb[1] - aa[1] * bb[0],
		0.0,
	}
}

make_ray :: proc "contextless" (orig, dir: F32x4) -> Ray {
	d := simd.to_array(dir)
	ix := abs(d[0]) > 1e-8 ? (1.0 / d[0]) : 1e8
	iy := abs(d[1]) > 1e-8 ? (1.0 / d[1]) : 1e8
	iz := abs(d[2]) > 1e-8 ? (1.0 / d[2]) : 1e8
	return Ray{orig = orig, dir = dir, inv_dir = F32x4{ix, iy, iz, 0.0}}
}

ray_aabb_hit :: proc "contextless" (ray: Ray, box: AABB, t_max: f32) -> (hit: bool, t_enter: f32) {
	t0 := (box.bmin - ray.orig) * ray.inv_dir
	t1 := (box.bmax - ray.orig) * ray.inv_dir
	tmin4 := simd.to_array(simd.min(t0, t1))
	tmax4 := simd.to_array(simd.max(t0, t1))

	t_near := max(0.0, max(tmin4[0], max(tmin4[1], tmin4[2])))
	t_far := min(t_max, min(tmax4[0], min(tmax4[1], tmax4[2])))
	return t_far >= t_near, t_near
}

ray_triangle_mt :: proc "contextless" (ray: Ray, tri: Triangle, t_max: f32) -> (hit: bool, t_out: f32) {
	e1 := tri.v1 - tri.v0
	e2 := tri.v2 - tri.v0
	pvec := cross3(ray.dir, e2)
	det := dot3(e1, pvec)
	if abs(det) < 1e-7 {
		return false, 0.0
	}
	inv_det := 1.0 / det
	tvec := ray.orig - tri.v0
	u := dot3(tvec, pvec) * inv_det
	if u < 0.0 || u > 1.0 {
		return false, 0.0
	}
	qvec := cross3(tvec, e1)
	v := dot3(ray.dir, qvec) * inv_det
	if v < 0.0 || u + v > 1.0 {
		return false, 0.0
	}
	t := dot3(e2, qvec) * inv_det
	if t <= 1e-5 || t >= t_max {
		return false, 0.0
	}
	return true, t
}

bvh_raycast :: proc "contextless" (bvh: ^LBVH, tris: []Triangle, ray: Ray) -> (res: RayHit, nodes_visited: u32) {
	res = RayHit{t = 1e30, prim_idx = -1, hit = false}
	if bvh.root < 0 {
		return res, 0
	}

	stack: [128]i32
	sp: i32 = 0
	ok_root, _ := ray_aabb_hit(ray, bvh.nodes[bvh.root].bounds, res.t)
	if !ok_root {
		return res, 1
	}
	stack[sp] = bvh.root
	sp += 1

	for sp > 0 {
		sp -= 1
		idx := stack[sp]
		nodes_visited += 1
		node := bvh.nodes[idx]
		if node.prim_idx >= 0 {
			ok, t := ray_triangle_mt(ray, tris[node.prim_idx], res.t)
			if ok {
				res.t = t
				res.prim_idx = node.prim_idx
				res.hit = true
			}
			continue
		}

		lc := node.left
		rc := node.right
		hit_l, tl := ray_aabb_hit(ray, bvh.nodes[lc].bounds, res.t)
		hit_r, tr := ray_aabb_hit(ray, bvh.nodes[rc].bounds, res.t)

		if hit_l && hit_r {
			// Push farther child first so nearer is popped first
			if tl < tr {
				stack[sp] = rc
				stack[sp + 1] = lc
			} else {
				stack[sp] = lc
				stack[sp + 1] = rc
			}
			sp += 2
		} else if hit_l {
			stack[sp] = lc
			sp += 1
		} else if hit_r {
			stack[sp] = rc
			sp += 1
		}
	}
	return res, nodes_visited
}

aabb_overlaps :: proc "contextless" (a, b: AABB) -> bool {
	amax := simd.to_array(a.bmax)
	bmin := simd.to_array(b.bmin)
	amin := simd.to_array(a.bmin)
	bmax := simd.to_array(b.bmax)
	return (amax[0] >= bmin[0] && amin[0] <= bmax[0]) &&
		(amax[1] >= bmin[1] && amin[1] <= bmax[1]) &&
		(amax[2] >= bmin[2] && amin[2] <= bmax[2])
}

bvh_aabb_query :: proc "contextless" (bvh: ^LBVH, prim_aabbs: []AABB, query: AABB) -> u32 {
	if bvh.root < 0 {
		return 0
	}
	stack: [128]i32
	sp: i32 = 0
	if !aabb_overlaps(bvh.nodes[bvh.root].bounds, query) {
		return 0
	}
	stack[sp] = bvh.root
	sp += 1
	count: u32 = 0
	for sp > 0 {
		sp -= 1
		node := bvh.nodes[stack[sp]]
		if node.prim_idx >= 0 {
			if aabb_overlaps(prim_aabbs[node.prim_idx], query) {
				count += 1
			}
		} else {
			if aabb_overlaps(bvh.nodes[node.left].bounds, query) {
				stack[sp] = node.left
				sp += 1
			}
			if aabb_overlaps(bvh.nodes[node.right].bounds, query) {
				stack[sp] = node.right
				sp += 1
			}
		}
	}
	return count
}
