package main

IMG_W :: 160
IMG_H :: 120
IMG_PIXELS :: IMG_W * IMG_H
MAX_KEYPOINTS :: 4096

Keypoint :: struct {
	x:     i32,
	y:     i32,
	score: i32,
}

// 16-pixel Bresenham circle of radius 3 around center (0, 0), clockwise from 12 o'clock.
FAST_CIRCLE_DX := [16]i32{0, 1, 2, 3, 3, 3, 2, 1, 0, -1, -2, -3, -3, -3, -2, -1}
FAST_CIRCLE_DY := [16]i32{-3, -3, -2, -1, 0, 1, 2, 3, 3, 3, 2, 1, 0, -1, -2, -3}

// Linear byte offsets for IMG_W stride, precomputed before each detection pass.
g_circle_off: [16]i32
g_scores: [IMG_PIXELS]i32
g_keypoints: [MAX_KEYPOINTS]Keypoint

init_circle_offsets :: proc "contextless" (stride: i32) {
	for i := 0; i < 16; i += 1 {
		g_circle_off[i] = FAST_CIRCLE_DY[i] * stride + FAST_CIRCLE_DX[i]
	}
}

// Check if at least 9 contiguous circle pixels are strictly > center + thresh OR < center - thresh.
is_fast9_corner :: proc "contextless" (img: []u8, idx: i32, thresh: i32) -> bool {
	p := i32(img[idx])
	hi := p + thresh
	lo := p - thresh

	// High-speed cardinal pre-test on pixels 0, 4, 8, 12.
	// Any contiguous 9-of-16 arc must contain at least one adjacent cardinal pair:
	// (0,4), (4,8), (8,12), or (12,0).
	p0 := i32(img[idx + g_circle_off[0]])
	p8 := i32(img[idx + g_circle_off[8]])

	b0 := p0 > hi
	b8 := p8 > hi
	d0 := p0 < lo
	d8 := p8 < lo

	if !(b0 || b8 || d0 || d8) {
		return false
	}

	p4 := i32(img[idx + g_circle_off[4]])
	p12 := i32(img[idx + g_circle_off[12]])

	b4 := p4 > hi
	b12 := p12 > hi
	d4 := p4 < lo
	d12 := p12 < lo

	has_bright := (b0 && b4) || (b4 && b8) || (b8 && b12) || (b12 && b0)
	has_dark := (d0 && d4) || (d4 && d8) || (d8 && d12) || (d12 && d0)

	if !has_bright && !has_dark {
		return false
	}

	// Full 16-pixel circular arc scan (scan 24 steps for wrap-around of length 9)
	if has_bright {
		run := 0
		for k := 0; k < 24; k += 1 {
			v := i32(img[idx + g_circle_off[k & 15]])
			if v > hi {
				run += 1
				if run >= 9 {
					return true
				}
			} else {
				run = 0
			}
		}
	}

	if has_dark {
		run := 0
		for k := 0; k < 24; k += 1 {
			v := i32(img[idx + g_circle_off[k & 15]])
			if v < lo {
				run += 1
				if run >= 9 {
					return true
				}
			} else {
				run = 0
			}
		}
	}

	return false
}

// Compute exact FAST-9 corner response score:
// max_{start in 0..15} min_{k in 0..8} (circle[(start+k)%16] - p - 1) for bright arc,
// and similarly for dark arc (p - circle - 1).
compute_fast9_score :: proc "contextless" (img: []u8, idx: i32) -> i32 {
	p := i32(img[idx])
	diff: [16]i32 = ---
	for i := 0; i < 16; i += 1 {
		diff[i] = i32(img[idx + g_circle_off[i]]) - p
	}

	best_score: i32 = 0

	// Bright arc maximum of 9-element window minimum
	for start := 0; start < 16; start += 1 {
		min_b := diff[start]
		for k := 1; k < 9; k += 1 {
			v := diff[(start + k) & 15]
			if v < min_b {
				min_b = v
			}
		}
		if min_b - 1 > best_score {
			best_score = min_b - 1
		}
	}

	// Dark arc maximum of 9-element window minimum of (-diff)
	for start := 0; start < 16; start += 1 {
		min_d := -diff[start]
		for k := 1; k < 9; k += 1 {
			v := -diff[(start + k) & 15]
			if v < min_d {
				min_d = v
			}
		}
		if min_d - 1 > best_score {
			best_score = min_d - 1
		}
	}

	return best_score
}

detect_fast9_nms :: proc "contextless" (img: []u8, w: i32, h: i32, thresh: i32) -> i32 {
	init_circle_offsets(w)

	total := int(w * h)
	for i := 0; i < total; i += 1 {
		g_scores[i] = 0
	}

	// Pass 1: FAST-9 detection + score computation inside 3-pixel border
	raw_count: i32 = 0
	for y: i32 = 3; y < h - 3; y += 1 {
		row_base := y * w
		for x: i32 = 3; x < w - 3; x += 1 {
			idx := row_base + x
			if is_fast9_corner(img, idx, thresh) {
				g_scores[idx] = compute_fast9_score(img, idx)
				raw_count += 1
			}
		}
	}

	// Pass 2: 3x3 Non-Maximum Suppression (tie-break: strictly greater than prior/upper-left, >= lower-right)
	kp_count: i32 = 0
	for y: i32 = 3; y < h - 3; y += 1 {
		row_base := y * w
		for x: i32 = 3; x < w - 3; x += 1 {
			idx := row_base + x
			s := g_scores[idx]
			if s <= 0 {
				continue
			}

			// Must be >= all 8 neighbors and strictly > top/left 4 neighbors to break plateaus deterministically
			if s <= g_scores[idx - w - 1] || s <= g_scores[idx - w] ||
			   s <= g_scores[idx - w + 1] || s <= g_scores[idx - 1] ||
			   s < g_scores[idx + 1] || s < g_scores[idx + w - 1] ||
			   s < g_scores[idx + w] || s < g_scores[idx + w + 1] {
				continue
			}

			if kp_count < MAX_KEYPOINTS {
				g_keypoints[kp_count] = Keypoint{x = x, y = y, score = s}
				kp_count += 1
			}
		}
	}

	return kp_count
}
