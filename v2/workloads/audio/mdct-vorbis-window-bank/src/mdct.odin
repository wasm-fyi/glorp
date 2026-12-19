package main

import "base:intrinsics"

MAX_N :: 1024
MAX_M :: MAX_N / 2 // 512 spectral bins
MAX_Q :: MAX_N / 4 // 256 complex FFT points (N/2 real/imag buffer)

MdctBank :: struct {
	n:         int,
	m:         int, // n / 2
	q:         int, // n / 4
	log2_q:    int,
	win:       [MAX_N]f32,
	// Pre/post-twiddle buffers (N/2 floats total: q real + q imag)
	tw_pre_re: [MAX_Q]f32,
	tw_pre_im: [MAX_Q]f32,
	// Radix-2 FFT twiddles for stages up to Q
	fft_re:    [MAX_Q]f32,
	fft_im:    [MAX_Q]f32,
	bitrev:    [MAX_Q]u16,
	// Scratch buffers
	u_buf:     [MAX_M]f32,
	re_buf:    [MAX_Q]f32,
	im_buf:    [MAX_Q]f32,
}

mdct_init :: proc "contextless" (b: ^MdctBank, n: int) #no_bounds_check {
	b.n = n
	b.m = n / 2
	b.q = n / 4

	lg := 0
	t := b.q
	for t > 1 {
		t >>= 1
		lg += 1
	}
	b.log2_q = lg

	// Vorbis slope window: sin(pi/2 * sin^2(pi * (i + 0.5) / N))
	nf := f64(n)
	for i in 0 ..< n {
		s := sin_f64(PI_F64 * (f64(i) + 0.5) / nf)
		b.win[i] = f32(sin_f64(HALF_PI * s * s))
	}

	// N/2 pre/post-twiddle: exp(-i * pi * (j + 0.125) / M)
	mf := f64(b.m)
	for j in 0 ..< b.q {
		ang := -PI_F64 * (f64(j) + 0.125) / mf
		b.tw_pre_re[j] = f32(cos_f64(ang))
		b.tw_pre_im[j] = f32(sin_f64(ang))
	}

	// Complex FFT twiddle table: exp(-2*pi*i * k / Q) for k in 0..Q/2-1 (repeated per stage)
	qf := f64(b.q)
	half_q := b.q / 2
	for k in 0 ..< half_q {
		ang := -TAU_F64 * f64(k) / qf
		b.fft_re[k] = f32(cos_f64(ang))
		b.fft_im[k] = f32(sin_f64(ang))
	}

	// Bit-reversal permutation for size Q
	for i in 0 ..< b.q {
		rev := 0
		x := i
		for _ in 0 ..< lg {
			rev = (rev << 1) | (x & 1)
			x >>= 1
		}
		b.bitrev[i] = u16(rev)
	}
}

// Forward complex radix-2 DIT FFT on b.re_buf / b.im_buf of length Q, using simd128 butterflies for half >= 4.
fft_q_simd :: proc "contextless" (b: ^MdctBank) #no_bounds_check {
	q := b.q

	// Bit-reversed permutation in-place
	for i in 0 ..< q {
		j := int(b.bitrev[i])
		if i < j {
			tr := b.re_buf[i]
			ti := b.im_buf[i]
			b.re_buf[i] = b.re_buf[j]
			b.im_buf[i] = b.im_buf[j]
			b.re_buf[j] = tr
			b.im_buf[j] = ti
		}
	}

	// Stage 1 (half = 1): trivial twiddle (1, 0)
	for base := 0; base < q; base += 2 {
		ar := b.re_buf[base]
		ai := b.im_buf[base]
		br := b.re_buf[base + 1]
		bi := b.im_buf[base + 1]
		b.re_buf[base]     = ar + br
		b.im_buf[base]     = ai + bi
		b.re_buf[base + 1] = ar - br
		b.im_buf[base + 1] = ai - bi
	}

	// Stage 2 (half = 2): twiddles (1, 0) and (0, -1)
	if q >= 4 {
		for base := 0; base < q; base += 4 {
			// k = 0: tw = (1, 0)
			a0r := b.re_buf[base]
			a0i := b.im_buf[base]
			b0r := b.re_buf[base + 2]
			b0i := b.im_buf[base + 2]
			b.re_buf[base]     = a0r + b0r
			b.im_buf[base]     = a0i + b0i
			b.re_buf[base + 2] = a0r - b0r
			b.im_buf[base + 2] = a0i - b0i

			// k = 1: tw = (0, -1) -> (br + i*bi)*(0 - i) = bi - i*br
			a1r := b.re_buf[base + 1]
			a1i := b.im_buf[base + 1]
			b1r := b.re_buf[base + 3]
			b1i := b.im_buf[base + 3]
			tr := b1i
			ti := -b1r
			b.re_buf[base + 1] = a1r + tr
			b.im_buf[base + 1] = a1i + ti
			b.re_buf[base + 3] = a1r - tr
			b.im_buf[base + 3] = a1i - ti
		}
	}

	// Stages >= 3 (half >= 4): simd128 4-lane complex butterflies!
	stride_step := q >> 3
	half := 4
	for half < q {
		step := half * 2
		for base := 0; base < q; base += step {
			for k := 0; k < half; k += 4 {
				idx_t0 := k * stride_step
				idx_t1 := (k + 1) * stride_step
				idx_t2 := (k + 2) * stride_step
				idx_t3 := (k + 3) * stride_step
				wr := F32x4{b.fft_re[idx_t0], b.fft_re[idx_t1], b.fft_re[idx_t2], b.fft_re[idx_t3]}
				wi := F32x4{b.fft_im[idx_t0], b.fft_im[idx_t1], b.fft_im[idx_t2], b.fft_im[idx_t3]}

				ar := load_f32x4(&b.re_buf[base + k])
				ai := load_f32x4(&b.im_buf[base + k])
				br := load_f32x4(&b.re_buf[base + k + half])
				bi := load_f32x4(&b.im_buf[base + k + half])

				tr := br * wr - bi * wi
				ti := br * wi + bi * wr

				store_f32x4(&b.re_buf[base + k], ar + tr)
				store_f32x4(&b.im_buf[base + k], ai + ti)
				store_f32x4(&b.re_buf[base + k + half], ar - tr)
				store_f32x4(&b.im_buf[base + k + half], ai - ti)
			}
		}
		half = step
		stride_step >>= 1
	}
}

// Applies Vorbis analysis window to input[0..N-1], folds into u[0..M-1], and computes MDCT spectrum[0..M-1].
mdct_forward :: proc "contextless" (b: ^MdctBank, input: [^]f32, spectrum: [^]f32) #no_bounds_check {
	n := b.n
	m := b.m
	q := b.q

	// Windowed folding using simd128:
	// First apply Vorbis window into temporary folded u_buf
	// u[i]     = -(xw[3Q - 1 - i] + xw[3Q + i])
	// u[Q + i] =   xw[i] - xw[2Q - 1 - i]
	for i := 0; i < q; i += 4 {
		x3a := F32x4{
			input[3*q - 1 - i] * b.win[3*q - 1 - i],
			input[3*q - 2 - i] * b.win[3*q - 2 - i],
			input[3*q - 3 - i] * b.win[3*q - 3 - i],
			input[3*q - 4 - i] * b.win[3*q - 4 - i],
		}
		x3b := load_f32x4(&input[3*q + i]) * load_f32x4(&b.win[3*q + i])
		store_f32x4(&b.u_buf[i], -(x3a + x3b))

		x0 := load_f32x4(&input[i]) * load_f32x4(&b.win[i])
		x1 := F32x4{
			input[2*q - 1 - i] * b.win[2*q - 1 - i],
			input[2*q - 2 - i] * b.win[2*q - 2 - i],
			input[2*q - 3 - i] * b.win[2*q - 3 - i],
			input[2*q - 4 - i] * b.win[2*q - 4 - i],
		}
		store_f32x4(&b.u_buf[q + i], x0 - x1)
	}

	// Pre-twiddle: z[j] = (u[2j] + i*u[M - 1 - 2j]) * tw_pre[j]
	for j := 0; j < q; j += 4 {
		ar := F32x4{b.u_buf[2*j], b.u_buf[2*j + 2], b.u_buf[2*j + 4], b.u_buf[2*j + 6]}
		ai := F32x4{b.u_buf[m - 1 - 2*j], b.u_buf[m - 3 - 2*j], b.u_buf[m - 5 - 2*j], b.u_buf[m - 7 - 2*j]}
		wr := load_f32x4(&b.tw_pre_re[j])
		wi := load_f32x4(&b.tw_pre_im[j])
		store_f32x4(&b.re_buf[j], ar * wr - ai * wi)
		store_f32x4(&b.im_buf[j], ar * wi + ai * wr)
	}

	fft_q_simd(b)

	// Post-twiddle: out[2r] = Re(Z[r]*tw), out[M-1-2r] = -Im(Z[r]*tw)
	for r := 0; r < q; r += 4 {
		zr := load_f32x4(&b.re_buf[r])
		zi := load_f32x4(&b.im_buf[r])
		wr := load_f32x4(&b.tw_pre_re[r])
		wi := load_f32x4(&b.tw_pre_im[r])
		vr := zr * wr - zi * wi
		vi := zr * wi + zi * wr
		varr := transmute([4]f32)vr
		vaii := transmute([4]f32)vi
		spectrum[2*r]         = varr[0]
		spectrum[2*r + 2]     = varr[1]
		spectrum[2*r + 4]     = varr[2]
		spectrum[2*r + 6]     = varr[3]
		spectrum[m - 1 - 2*r] = -vaii[0]
		spectrum[m - 3 - 2*r] = -vaii[1]
		spectrum[m - 5 - 2*r] = -vaii[2]
		spectrum[m - 7 - 2*r] = -vaii[3]
	}
}

// Fast inverse MDCT synthesis + Vorbis synthesis windowing & overlap-add into output[0..N-1].
imdct_overlap_add :: proc "contextless" (b: ^MdctBank, spectrum: [^]f32, output: [^]f32) #no_bounds_check {
	m := b.m
	q := b.q
	scale := 2.0 / f32(m)
	vscale := F32x4{scale, scale, scale, scale}

	// Pre-twiddle spectrum[0..M-1]
	for j := 0; j < q; j += 4 {
		ar := F32x4{spectrum[2*j], spectrum[2*j + 2], spectrum[2*j + 4], spectrum[2*j + 6]}
		ai := F32x4{spectrum[m - 1 - 2*j], spectrum[m - 3 - 2*j], spectrum[m - 5 - 2*j], spectrum[m - 7 - 2*j]}
		wr := load_f32x4(&b.tw_pre_re[j])
		wi := load_f32x4(&b.tw_pre_im[j])
		store_f32x4(&b.re_buf[j], ar * wr - ai * wi)
		store_f32x4(&b.im_buf[j], ar * wi + ai * wr)
	}

	fft_q_simd(b)

	// Post-twiddle & scale by 2/M
	for r := 0; r < q; r += 4 {
		zr := load_f32x4(&b.re_buf[r])
		zi := load_f32x4(&b.im_buf[r])
		wr := load_f32x4(&b.tw_pre_re[r])
		wi := load_f32x4(&b.tw_pre_im[r])
		vr := (zr * wr - zi * wi) * vscale
		vi := (zr * wi + zi * wr) * vscale
		varr := transmute([4]f32)vr
		vaii := transmute([4]f32)vi
		b.u_buf[2*r]         = varr[0]
		b.u_buf[2*r + 2]     = varr[1]
		b.u_buf[2*r + 4]     = varr[2]
		b.u_buf[2*r + 6]     = varr[3]
		b.u_buf[m - 1 - 2*r] = -vaii[0]
		b.u_buf[m - 3 - 2*r] = -vaii[1]
		b.u_buf[m - 5 - 2*r] = -vaii[2]
		b.u_buf[m - 7 - 2*r] = -vaii[3]
	}

	// Unfold + Vorbis synthesis window + overlap-add using simd128
	for i := 0; i < q; i += 4 {
		uq := load_f32x4(&b.u_buf[q + i])
		u0 := load_f32x4(&b.u_buf[i])

		// output[i..i+3] += u[Q+i] * win[i]
		o0 := load_f32x4(&output[i]) + uq * load_f32x4(&b.win[i])
		store_f32x4(&output[i], o0)

		// output[3Q+i..3Q+i+3] += -u[i] * win[3Q+i]
		o3 := load_f32x4(&output[3*q + i]) - u0 * load_f32x4(&b.win[3*q + i])
		store_f32x4(&output[3*q + i], o3)

		// Reverse-indexed quadrants (2Q-1-i and 3Q-1-i)
		uqr := transmute([4]f32)uq
		u0r := transmute([4]f32)u0
		for lane in 0 ..< 4 {
			idx1 := 2*q - 1 - (i + lane)
			idx2 := 3*q - 1 - (i + lane)
			output[idx1] += -uqr[lane] * b.win[idx1]
			output[idx2] += -u0r[lane] * b.win[idx2]
		}
	}
}
