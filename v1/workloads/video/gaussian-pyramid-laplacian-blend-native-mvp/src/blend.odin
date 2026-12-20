package main

import "core:simd"

// Blend every Laplacian frequency band using the Gaussian-blurred mask at that scale
blend_laplacian_pyramids :: proc "contextless" (
	lap_a: ^Pyramid,
	lap_b: ^Pyramid,
	mask_g: ^Pyramid,
	lap_out: ^Pyramid,
) {
	ONE := F32x4{1.0, 1.0, 1.0, 1.0}
	for lvl := 0; lvl < PYR_LEVELS; lvl += 1 {
		info := lap_out.levels[lvl]
		n := info.width * info.height
		off := info.offset
		a_s := lap_a.data[off : off + n]
		b_s := lap_b.data[off : off + n]
		m_s := mask_g.data[off : off + n]
		o_s := lap_out.data[off : off + n]
		for i := 0; i < n; i += 1 {
			m := m_s[i]
			o_s[i] = m * a_s[i] + (ONE - m) * b_s[i]
		}
	}
}

// Collapse blended Laplacian pyramid from coarsest band down to full-res output
collapse_laplacian_pyramid :: proc "contextless" (
	lap_out: ^Pyramid,
	recon_a: []F32x4,
	recon_b: []F32x4,
) -> int {
	top := lap_out.levels[PYR_LEVELS - 1]
	top_n := top.width * top.height
	copy(recon_a[0:top_n], lap_out.data[top.offset : top.offset + top_n])

	for lvl := PYR_LEVELS - 2; lvl >= 0; lvl -= 1 {
		nxt := lap_out.levels[lvl + 1]
		cur := lap_out.levels[lvl]
		cur_n := cur.width * cur.height
		gaussian_upsample_2x(recon_a[0 : nxt.width * nxt.height], nxt.width, nxt.height, recon_b[0:cur_n], cur.width, cur.height)

		l_s := lap_out.data[cur.offset : cur.offset + cur_n]
		for i := 0; i < cur_n; i += 1 {
			recon_a[i] = l_s[i] + recon_b[i]
		}
	}
	return W0 * H0
}

// Quantize signed level-0 Laplacian band to i16 Q10 and accumulate sign-extended energy
// (exercises sign-extension instructions cleanly alongside SIMD128)
laplacian_band0_signature :: proc "contextless" (
	lap_out: ^Pyramid,
	q16_buf: []i16,
) -> u64 {
	n := W0 * H0
	SCALE := F32x4{1024.0, 1024.0, 1024.0, 1024.0}
	for i := 0; i < n; i += 1 {
		v := simd.to_array(lap_out.data[i] * SCALE)
		for c := 0; c < 3; c += 1 {
			q := i32(v[c])
			if q > 32767 { q = 32767 }
			if q < -32768 { q = -32768 }
			q16_buf[i * 3 + c] = i16(q)
		}
	}
	// Sign-extend i16 residuals -> i64 energy sum
	acc: i64 = 0
	for i := 0; i < n * 3; i += 1 {
		s := i32(q16_buf[i])
		acc += i64(s < 0 ? -s : s)
	}
	return u64(acc)
}
