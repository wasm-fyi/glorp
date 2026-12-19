package main

g_orig:   [FRAME_W * FRAME_H]u8
g_rec:    [FRAME_W * FRAME_H]u8
g_out:    [FRAME_W * FRAME_H]u8
g_params: [NUM_CTUS]SaoCtuParams
g_stats:  SaoStats

fnv1a64_u32 :: #force_inline proc "contextless" (h: u64, v: u32) -> u64 {
	return (h ~ u64(v)) * 1099511628211
}

// Synthesizes original luma frame and reconstructed frame with banding + ringing artifacts
synthesize_sao_frames :: proc "contextless" (frame_idx: int) {
	for y := 0; y < FRAME_H; y += 1 {
		for x := 0; x < FRAME_W; x += 1 {
			idx := y * FRAME_W + x
			// Smooth sky/gradient on left half, crisp geometric edges on right half
			val: i32
			if x < 128 {
				val = i32(28 + ((x * 140 + y * 50 + frame_idx * 17) >> 7))
			} else {
				diag := ((x - 160) * 3 + (y - 128) * 2 + frame_idx * 9)
				if diag > 0 {
					val = i32(196 - ((y >> 2) & 31))
				} else {
					val = i32(62 + ((x >> 3) & 15))
				}
			}
			val = clip_i32(val, 16, 235)
			g_orig[idx] = u8(val)

			// Inject quantization banding in smooth region & Gibbs ringing near diagonal edges
			rec_val := val
			if x < 128 {
				// Coarse 8-level banding + subtle negative bias in band 8..11
				rec_val = (val & ~i32(7)) + 2
				if (rec_val >> 3) >= 10 && (rec_val >> 3) <= 13 {
					rec_val -= 4
				}
			} else {
				// Ringing oscillation near sharp transition
				d := ((x - 160) * 3 + (y - 128) * 2 + frame_idx * 9)
				if d > -12 && d < 12 {
					ring := ((x + y) & 1) == 0 ? i32(5) : i32(-5)
					rec_val += ring
				} else {
					rec_val += i32((x ~ y) & 3) - 1
				}
			}
			g_rec[idx] = u8(clip_i32(rec_val, 0, 255))
		}
	}
}

compute_ssd :: proc "contextless" (a, b: []u8) -> u64 {
	ssd: u64 = 0
	for i := 0; i < len(a); i += 1 {
		d := i64(a[i]) - i64(b[i])
		ssd += u64(d * d)
	}
	return ssd
}

@(export)
benchmark :: proc "c" () -> u64 {
	hash: u64 = 14695981039346656037
	lambda_q: i32 = 18

	for frame := 0; frame < 3; frame += 1 {
		synthesize_sao_frames(frame)
		// Bulk-memory copy reconstructed frame to output staging buffer
		copy(g_out[:], g_rec[:])

		ssd_before := compute_ssd(g_orig[:], g_rec[:])

		for cy := 0; cy < CTU_ROWS; cy += 1 {
			for cx := 0; cx < CTU_COLS; cx += 1 {
				ctu_idx := cy * CTU_COLS + cx
				x0 := cx * CTU_SIZE
				y0 := cy * CTU_SIZE
				p := select_best_ctu_sao(g_orig[:], g_rec[:], x0, y0, lambda_q, &g_stats)
				g_params[ctu_idx] = p
				apply_ctu_sao(g_rec[:], g_out[:], x0, y0, p)

				packed_p := u32(p.mode) |
					(u32(p.band_pos) << 8) |
					(u32(u8(p.offsets[0])) << 16) |
					(u32(u8(p.offsets[1])) << 24)
				hash = fnv1a64_u32(hash, packed_p)
			}
		}

		ssd_after := compute_ssd(g_orig[:], g_out[:])
		if ssd_after >= ssd_before {
			return 0xDEAD0002
		}
		hash = fnv1a64_u32(hash, u32(ssd_before - ssd_after))

		// Hash reconstructed output 32-bit words
		for i := 0; i < FRAME_W * FRAME_H; i += 4 {
			w := u32(g_out[i]) |
				(u32(g_out[i + 1]) << 8) |
				(u32(g_out[i + 2]) << 16) |
				(u32(g_out[i + 3]) << 24)
			hash = fnv1a64_u32(hash, w)
		}
	}

	return hash
}
