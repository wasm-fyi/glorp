package main

MAX_LINE_LEN :: 512

MorphOp :: enum u8 {
	Erode,
	Dilate,
}

g_pad: [MAX_LINE_LEN]u8
g_pre: [MAX_LINE_LEN]u8
g_suf: [MAX_LINE_LEN]u8

// Van Herk / Gil-Werman O(1)-per-pixel 1D morphological filter along a strided line.
// Performs exactly 3 comparisons per pixel independent of structuring element radius `r`.
vhgw_1d_strided :: proc "contextless" (
	src: [^]u8,
	dst: [^]u8,
	n: int,
	stride: int,
	radius: int,
	op: MorphOp,
) {
	k := 2 * radius + 1
	raw_len := n + 2 * radius
	num_blocks := (raw_len + k - 1) / k
	total_len := num_blocks * k

	// Build shifted clamped-border line buffer: padded[i + r] = src[i * stride]
	for j in 0 ..< total_len {
		si := j - radius
		if si < 0 {
			si = 0
		} else if si >= n {
			si = n - 1
		}
		g_pad[j] = src[si * stride]
	}

	if op == .Erode {
		for b in 0 ..< num_blocks {
			base := b * k
			g_pre[base] = g_pad[base]
			for t in 1 ..< k {
				a := g_pre[base + t - 1]
				v := g_pad[base + t]
				g_pre[base + t] = a < v ? a : v
			}

			end := base + k - 1
			g_suf[end] = g_pad[end]
			for t := k - 2; t >= 0; t -= 1 {
				a := g_suf[base + t + 1]
				v := g_pad[base + t]
				g_suf[base + t] = a < v ? a : v
			}
		}

		for i in 0 ..< n {
			a := g_suf[i]
			b := g_pre[i + k - 1]
			dst[i * stride] = a < b ? a : b
		}
	} else {
		for b in 0 ..< num_blocks {
			base := b * k
			g_pre[base] = g_pad[base]
			for t in 1 ..< k {
				a := g_pre[base + t - 1]
				v := g_pad[base + t]
				g_pre[base + t] = a > v ? a : v
			}

			end := base + k - 1
			g_suf[end] = g_pad[end]
			for t := k - 2; t >= 0; t -= 1 {
				a := g_suf[base + t + 1]
				v := g_pad[base + t]
				g_suf[base + t] = a > v ? a : v
			}
		}

		for i in 0 ..< n {
			a := g_suf[i]
			b := g_pre[i + k - 1]
			dst[i * stride] = a > b ? a : b
		}
	}
}

morph_2d_box :: proc "contextless" (
	src: []u8,
	tmp: []u8,
	dst: []u8,
	w: int,
	h: int,
	radius: int,
	op: MorphOp,
) {
	// Horizontal 1D pass
	for y in 0 ..< h {
		off := y * w
		vhgw_1d_strided(&src[off], &tmp[off], w, 1, radius, op)
	}
	// Vertical 1D pass
	for x in 0 ..< w {
		vhgw_1d_strided(&tmp[x], &dst[x], h, w, radius, op)
	}
}

morph_open :: proc "contextless" (
	src: []u8,
	tmp1: []u8,
	tmp2: []u8,
	dst: []u8,
	w: int,
	h: int,
	radius: int,
) {
	morph_2d_box(src, tmp2, tmp1, w, h, radius, .Erode)
	morph_2d_box(tmp1, tmp2, dst, w, h, radius, .Dilate)
}

morph_close :: proc "contextless" (
	src: []u8,
	tmp1: []u8,
	tmp2: []u8,
	dst: []u8,
	w: int,
	h: int,
	radius: int,
) {
	morph_2d_box(src, tmp2, tmp1, w, h, radius, .Dilate)
	morph_2d_box(tmp1, tmp2, dst, w, h, radius, .Erode)
}

naive_2d_box_ref :: proc "contextless" (
	src: []u8,
	w: int,
	h: int,
	cx: int,
	cy: int,
	radius: int,
	op: MorphOp,
) -> u8 {
	best: u8 = op == .Erode ? 255 : 0
	for dy in -radius ..= radius {
		sy := cy + dy
		if sy < 0 { sy = 0 }
		if sy >= h { sy = h - 1 }
		for dx in -radius ..= radius {
			sx := cx + dx
			if sx < 0 { sx = 0 }
			if sx >= w { sx = w - 1 }
			v := src[sy * w + sx]
			if op == .Erode {
				if v < best { best = v }
			} else {
				if v > best { best = v }
			}
		}
	}
	return best
}
