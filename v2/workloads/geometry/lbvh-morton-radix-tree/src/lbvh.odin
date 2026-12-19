package main

import "base:intrinsics"
import "core:simd"

BVHNode :: struct {
	bounds:   AABB,
	left:     i32, // child index in unified node array [0..2N-2], or -1 for leaf
	right:    i32,
	parent:   i32,
	prim_idx: i32, // >= 0 for leaf, -1 for internal
	delta:    i32, // LCP bit depth for internal nodes
}

LBVH :: struct {
	nodes:      [MAX_NODES]BVHNode,
	visit_flag: [MAX_TRIS]u32,
	num_prims:  i32,
	root:       i32,
}

// Karras (2012) longest common prefix length on 30-bit Morton codes with index tie-breaking.
lcp_delta :: proc "contextless" (entries: []MortonEntry, i, j, n: i32) -> i32 {
	if j < 0 || j >= n {
		return -1
	}
	ci := entries[i].code
	cj := entries[j].code
	if ci != cj {
		return i32(intrinsics.count_leading_zeros(ci ~ cj))
	}
	return 32 + i32(intrinsics.count_leading_zeros(u32(i) ~ u32(j)))
}

build_lbvh :: proc "contextless" (bvh: ^LBVH, entries: []MortonEntry, prim_aabbs: []AABB) {
	n := i32(len(entries))
	bvh.num_prims = n
	if n == 0 {
		bvh.root = -1
		return
	}

	// Internal nodes occupy [0 .. n-2], leaf nodes occupy [n-1 .. 2n-2].
	leaf_offset := n - 1
	for i: i32 = 0; i < n; i += 1 {
		pid := i32(entries[i].prim_idx)
		bvh.nodes[leaf_offset + i] = BVHNode{
			bounds   = prim_aabbs[pid],
			left     = -1,
			right    = -1,
			parent   = -1,
			prim_idx = pid,
			delta    = 0,
		}
	}

	if n == 1 {
		bvh.root = 0
		return
	}

	for i: i32 = 0; i < n - 1; i += 1 {
		bvh.visit_flag[i] = 0
		bvh.nodes[i].parent = -1
	}

	// Construct binary radix tree topology in O(N)
	for i: i32 = 0; i < n - 1; i += 1 {
		d_pos := lcp_delta(entries, i, i + 1, n)
		d_neg := lcp_delta(entries, i, i - 1, n)
		d: i32 = 1 if (d_pos - d_neg) >= 0 else -1

		delta_min := lcp_delta(entries, i, i - d, n)
		l_max: i32 = 2
		for lcp_delta(entries, i, i + l_max * d, n) > delta_min {
			l_max *= 2
		}

		l: i32 = 0
		t := l_max >> 1
		for t >= 1 {
			if lcp_delta(entries, i, i + (l + t) * d, n) > delta_min {
				l += t
			}
			t >>= 1
		}
		j := i + l * d

		delta_node := lcp_delta(entries, i, j, n)
		s: i32 = 0
		div: i32 = 2
		for {
			step := (l + div - 1) / div
			if step == 0 {
				break
			}
			if lcp_delta(entries, i, i + (s + step) * d, n) > delta_node {
				s += step
			}
			if step == 1 && div > l {
				break
			}
			div *= 2
		}
		// Ensure exact binary split search convergence for small ranges
		// (Fallback refinement step if l == 1)
		gamma := i + s * d + min(d, 0)

		lo := min(i, j)
		hi := max(i, j)

		left_child := (leaf_offset + gamma) if (lo == gamma) else gamma
		right_child := (leaf_offset + gamma + 1) if (hi == gamma + 1) else (gamma + 1)

		bvh.nodes[i].left = left_child
		bvh.nodes[i].right = right_child
		bvh.nodes[i].prim_idx = -1
		bvh.nodes[i].delta = delta_node
		bvh.nodes[left_child].parent = i
		bvh.nodes[right_child].parent = i
	}

	bvh.root = 0

	// Bottom-up AABB refitting from leaves toward root (Karras atomic-counter style)
	for i: i32 = 0; i < n; i += 1 {
		cur := bvh.nodes[leaf_offset + i].parent
		for cur >= 0 {
			prev := bvh.visit_flag[cur]
			bvh.visit_flag[cur] = prev + 1
			if prev == 0 {
				// First child arrived; wait for sibling.
				break
			}
			lc := bvh.nodes[cur].left
			rc := bvh.nodes[cur].right
			bvh.nodes[cur].bounds = aabb_union(bvh.nodes[lc].bounds, bvh.nodes[rc].bounds)
			cur = bvh.nodes[cur].parent
		}
	}
}

verify_lbvh_invariants :: proc "contextless" (bvh: ^LBVH) -> (ok: bool, leaf_sum: u64) {
	n := bvh.num_prims
	if n == 0 {
		return false, 0
	}
	if n == 1 {
		return bvh.root == 0 && bvh.nodes[0].prim_idx == 0, 1
	}

	// Verify every internal node encloses both children's AABBs and visit all leaves via stack.
	stack: [128]i32
	sp: i32 = 0
	stack[sp] = bvh.root
	sp += 1

	visited_leaves: i32 = 0
	visited_internal: i32 = 0
	sum: u64 = 0

	for sp > 0 {
		sp -= 1
		idx := stack[sp]
		node := bvh.nodes[idx]
		if node.prim_idx >= 0 {
			visited_leaves += 1
			sum += u64(node.prim_idx) + 1
		} else {
			visited_internal += 1
			lc := bvh.nodes[node.left]
			rc := bvh.nodes[node.right]
			pmin := simd.to_array(node.bounds.bmin)
			pmax := simd.to_array(node.bounds.bmax)
			lmin := simd.to_array(lc.bounds.bmin)
			lmax := simd.to_array(lc.bounds.bmax)
			rmin := simd.to_array(rc.bounds.bmin)
			rmax := simd.to_array(rc.bounds.bmax)
			for k in 0 ..< 3 {
				if pmin[k] > lmin[k] + 1e-5 || pmin[k] > rmin[k] + 1e-5 {
					return false, 0
				}
				if pmax[k] + 1e-5 < lmax[k] || pmax[k] + 1e-5 < rmax[k] {
					return false, 0
				}
			}
			if sp + 2 > 128 {
				return false, 0
			}
			stack[sp] = node.right
			stack[sp + 1] = node.left
			sp += 2
		}
	}

	expected_sum := u64(n) * u64(n + 1) / 2
	ok = visited_leaves == n && visited_internal == n - 1 && sum == expected_sum
	return ok, sum
}
