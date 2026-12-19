package main

g_frame: [IMG_PIXELS]u8

fnv1a64_u64 :: proc "contextless" (h: u64, v: u64) -> u64 {
	acc := h
	for s: u32 = 0; s < 64; s += 8 {
		acc ~= (v >> s) & 0xFF
		acc *= 1099511628211
	}
	return acc
}

clear_frame :: proc "contextless" (val: u8) {
	for i := 0; i < IMG_PIXELS; i += 1 {
		g_frame[i] = val
	}
}

draw_rect :: proc "contextless" (x0, y0, rw, rh: i32, val: u8) {
	for y := y0; y < y0 + rh; y += 1 {
		if y < 0 || y >= IMG_H { continue }
		for x := x0; x < x0 + rw; x += 1 {
			if x < 0 || x >= IMG_W { continue }
			g_frame[y * IMG_W + x] = val
		}
	}
}

// Render synthetic architectural + checkerboard + rotated diamond video frame
render_scene :: proc "contextless" (frame_idx: i32) {
	dx := frame_idx * 3
	dy := frame_idx * 2

	for y: i32 = 0; y < IMG_H; y += 1 {
		for x: i32 = 0; x < IMG_W; x += 1 {
			// Smooth background sky/ground gradient
			bg := i32(40 + (y * 65) / IMG_H + ((x * 20) / IMG_W))

			// Checkerboard calibration target in upper-left moving with (dx, dy)
			cx := x - (16 + dx)
			cy := y - (14 + dy)
			if cx >= 0 && cx < 56 && cy >= 0 && cy < 48 {
				cell := ((cx >> 3) ~ (cy >> 3)) & 1
				bg = cell != 0 ? 220 : 30
			}

			// Diamond / rotated square in center-right
			rx := x - (112 - dx / 2)
			ry := y - (56 + dy / 2)
			ax := rx < 0 ? -rx : rx
			ay := ry < 0 ? -ry : ry
			if ax + ay <= 26 {
				bg = 235
				if ax + ay <= 14 {
					bg = 50
				}
			}

			// Stepped silhouette blocks
			if x >= 20 && x < 55 && y >= 78 && y < 110 {
				bg = 190
			}
			if x >= 45 && x < 85 && y >= 86 && y < 114 {
				bg = 25
			}
			if x >= 95 && x < 142 && y >= 82 && y < 108 {
				bg = ((x + y + frame_idx) & 7) == 0 ? 240 : 145
			}

			if bg < 0 { bg = 0 }
			if bg > 255 { bg = 255 }
			g_frame[y * IMG_W + x] = u8(bg)
		}
	}
}

verify_kat :: proc "contextless" () -> bool {
	// 1. Flat uniform frame -> 0 corners
	clear_frame(120)
	if detect_fast9_nms(g_frame[:], IMG_W, IMG_H, 20) != 0 {
		return false
	}

	// 2. Straight step edge across entire frame -> max 7 circle pixels differ, so 0 FAST-9 corners
	draw_rect(0, 60, IMG_W, IMG_H - 60, 220)
	if detect_fast9_nms(g_frame[:], IMG_W, IMG_H, 20) != 0 {
		return false
	}

	// 3. Sharp bright rectangle [40..80, 30..70] on dark background -> detects 4 sharp corners
	clear_frame(20)
	draw_rect(40, 30, 40, 40, 220)
	cnt := detect_fast9_nms(g_frame[:], IMG_W, IMG_H, 30)
	if cnt < 4 {
		return false
	}
	// Verify corner near (40, 30) has high score (~199)
	found_tl := false
	for i: i32 = 0; i < cnt; i += 1 {
		kp := g_keypoints[i]
		if kp.x >= 39 && kp.x <= 41 && kp.y >= 29 && kp.y <= 31 && kp.score >= 180 {
			found_tl = true
		}
	}
	if !found_tl {
		return false
	}

	return true
}

@(export)
benchmark :: proc "c" () -> u64 {
	if !verify_kat() {
		return 0xDEAD0001
	}

	h: u64 = 14695981039346656037
	thresholds := [2]i32{20, 38}

	for frame: i32 = 0; frame < 8; frame += 1 {
		render_scene(frame)
		for t_idx := 0; t_idx < 2; t_idx += 1 {
			cnt := detect_fast9_nms(g_frame[:], IMG_W, IMG_H, thresholds[t_idx])
			h = fnv1a64_u64(h, u64(cnt))
			for i: i32 = 0; i < cnt; i += 1 {
				kp := g_keypoints[i]
				h = fnv1a64_u64(h, u64(kp.x))
				h = fnv1a64_u64(h, u64(kp.y))
				h = fnv1a64_u64(h, u64(kp.score))
			}
		}
	}

	return h
}
