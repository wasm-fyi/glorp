package main

import "base:intrinsics"

BriefPair :: struct {
	x1, y1, x2, y2: i8,
}

BriefTable :: struct {
	pairs: [256]BriefPair,
}

init_brief_table :: proc "contextless" (tbl: ^BriefTable) {
	rng: u32 = 0x736F6D65
	next_coord :: proc "contextless" (r: ^u32) -> i8 {
		// Sum of 3 centered uniforms approximates Gaussian in [-7, +7]
		s: i32 = 0
		for _ in 0..<3 {
			r^ = r^ * 1664525 + 1013904223
			s += i32((r^ >> 24) % 11) - 5
		}
		v := s / 2
		if v < -7 { v = -7 }
		if v > 7 { v = 7 }
		return i8(v)
	}

	for i in 0..<256 {
		x1 := next_coord(&rng)
		y1 := next_coord(&rng)
		x2 := next_coord(&rng)
		y2 := next_coord(&rng)
		if x1 == x2 && y1 == y2 {
			x2 = x1 + 2
			if x2 > 7 { x2 = -7 }
		}
		tbl.pairs[i] = BriefPair{x1, y1, x2, y2}
	}
}

compute_rbrief_descriptors :: proc "contextless" (
	pyr: ^Pyramid,
	tbl: ^BriefTable,
	fset: ^FeatureSet,
) {
	dims := LEVEL_DIMS
	offs := LEVEL_OFFS

	for i in 0..<fset.count {
		kp := fset.kp[i]
		w := dims[kp.octave]
		smooth := pyr.smooth[offs[kp.octave]:offs[kp.octave] + w * w]

		kx := f32(kp.x)
		ky := f32(kp.y)
		c := kp.angle_cos
		s := kp.angle_sin

		desc: Descriptor
		for word in 0..<8 {
			bits: u32 = 0
			base := word * 32
			for bit in 0..<32 {
				p := tbl.pairs[base + bit]
				rx1 := f32(p.x1) * c - f32(p.y1) * s
				ry1 := f32(p.x1) * s + f32(p.y1) * c
				rx2 := f32(p.x2) * c - f32(p.y2) * s
				ry2 := f32(p.x2) * s + f32(p.y2) * c

				ix1 := int(kx + rx1 + 0.5)
				iy1 := int(ky + ry1 + 0.5)
				ix2 := int(kx + rx2 + 0.5)
				iy2 := int(ky + ry2 + 0.5)

				if ix1 < 0 { ix1 = 0 } else if ix1 >= w { ix1 = w - 1 }
				if iy1 < 0 { iy1 = 0 } else if iy1 >= w { iy1 = w - 1 }
				if ix2 < 0 { ix2 = 0 } else if ix2 >= w { ix2 = w - 1 }
				if iy2 < 0 { iy2 = 0 } else if iy2 >= w { iy2 = w - 1 }

				if smooth[iy1 * w + ix1] < smooth[iy2 * w + ix2] {
					bits |= (1 << u32(bit))
				}
			}
			desc[word] = bits
		}
		fset.desc[i] = desc
	}
}

hamming_256 :: proc "contextless" (a: Descriptor, b: Descriptor) -> u32 {
	v0 := #simd[4]u32{a[0], a[1], a[2], a[3]} ~ #simd[4]u32{b[0], b[1], b[2], b[3]}
	v1 := #simd[4]u32{a[4], a[5], a[6], a[7]} ~ #simd[4]u32{b[4], b[5], b[6], b[7]}
	arr0 := transmute([4]u32)v0
	arr1 := transmute([4]u32)v1
	dist: u32 = 0
	for k in 0..<4 {
		dist += intrinsics.count_ones(arr0[k])
		dist += intrinsics.count_ones(arr1[k])
	}
	return dist
}

// Brute-force cross-check descriptor matcher (mutual best match + max distance threshold)
match_orb_crosscheck :: proc "contextless" (
	set_a: ^FeatureSet,
	set_b: ^FeatureSet,
	max_dist: u32,
	out_matches: []Match,
) -> int {
	best_b_for_a: [MAX_KEYPOINTS]i32
	best_dist_a: [MAX_KEYPOINTS]u32
	best_a_for_b: [MAX_KEYPOINTS]i32
	best_dist_b: [MAX_KEYPOINTS]u32

	for i in 0..<set_a.count {
		best_b_for_a[i] = -1
		best_dist_a[i] = 999
	}
	for j in 0..<set_b.count {
		best_a_for_b[j] = -1
		best_dist_b[j] = 999
	}

	for i in 0..<set_a.count {
		da := set_a.desc[i]
		for j in 0..<set_b.count {
			d := hamming_256(da, set_b.desc[j])
			if d < best_dist_a[i] {
				best_dist_a[i] = d
				best_b_for_a[i] = i32(j)
			}
			if d < best_dist_b[j] {
				best_dist_b[j] = d
				best_a_for_b[j] = i32(i)
			}
		}
	}

	n_matches := 0
	for i in 0..<set_a.count {
		j := best_b_for_a[i]
		if j >= 0 && best_a_for_b[j] == i32(i) && best_dist_a[i] <= max_dist {
			if n_matches < len(out_matches) {
				out_matches[n_matches] = Match{
					idx_a = i32(i),
					idx_b = j,
					dist = best_dist_a[i],
				}
				n_matches += 1
			}
		}
	}
	return n_matches
}
