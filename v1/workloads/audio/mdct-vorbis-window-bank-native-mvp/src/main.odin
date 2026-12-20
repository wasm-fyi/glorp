package main

PCM_LEN :: 8192

g_bank_long:  MdctBank
g_bank_short: MdctBank

g_pcm_in:     [PCM_LEN]f32
g_pcm_tdac:   [PCM_LEN]f32
g_pcm_quant:  [PCM_LEN]f32
g_spec:       [MAX_M]f32
g_qbins:      [MAX_M]i32

fnv1a64 :: proc "contextless" (h_in: u64, v: u64) -> u64 {
	h := h_in
	for s: u32 = 0; s < 64; s += 8 {
		h ~= (v >> s) & 0xFF
		h *= 1099511628211
	}
	return h
}

synth_audio_corpus :: proc "contextless" () #no_bounds_check {
	// Synthesize rich multi-component audio: swept chirp + harmonic chord + percussive transients
	for i in 0 ..< PCM_LEN {
		t := f64(i) / 44100.0
		chirp := 0.38 * sin_f64(TAU_F64 * (220.0 + 1800.0 * t) * t)
		chord := 0.25 * sin_f64(TAU_F64 * 440.0 * t) +
		         0.18 * sin_f64(TAU_F64 * 554.37 * t) +
		         0.14 * sin_f64(TAU_F64 * 659.25 * t)
		// Periodic transient burst every 1024 samples
		phase := i & 1023
		env := phase < 96 ? (1.0 - f64(phase) / 96.0) : 0.0
		transient := 0.22 * env * cos_f64(TAU_F64 * 3100.0 * t)
		g_pcm_in[i] = f32(chirp + chord + transient)
	}
}

// KAT 1: Compare fast N/2-twiddle MDCT against naive direct MDCT cosine matrix on a 256-sample block.
// KAT 2: Verify Princen-Bradley TDAC perfect reconstruction across overlapping Vorbis frames.
verify_kat :: proc "contextless" () -> u64 #no_bounds_check {
	n := g_bank_short.n
	m := g_bank_short.m
	half_n := n / 2

	mdct_forward(&g_bank_short, &g_pcm_in[512], &g_spec[0])

	// Check 16 representative bins against direct MDCT formula
	max_spec_err: f32 = 0.0
	for b_idx in 0 ..< 16 {
		k := b_idx * 7 + 3
		if k >= m { continue }
		acc: f64 = 0.0
		for j in 0 ..< n {
			xw := f64(g_pcm_in[512 + j]) * f64(g_bank_short.win[j])
			ang := (TAU_F64 / f64(n)) * (f64(j) + 0.5 + f64(n) * 0.25) * (f64(k) + 0.5)
			acc += xw * cos_f64(ang)
		}
		err := abs_f32(g_spec[k] - f32(acc))
		if err > max_spec_err { max_spec_err = err }
	}
	if max_spec_err > 1.0e-3 {
		return 0xDEAD0001
	}

	// Verify TDAC on long block (N=1024) unquantized overlap-add
	for i in 0 ..< PCM_LEN { g_pcm_tdac[i] = 0.0 }
	ln := g_bank_long.n
	lhop := ln / 2
	for off := 0; off + ln <= PCM_LEN; off += lhop {
		mdct_forward(&g_bank_long, &g_pcm_in[off], &g_spec[0])
		imdct_overlap_add(&g_bank_long, &g_spec[0], &g_pcm_tdac[off])
	}

	max_tdac_err: f32 = 0.0
	for i in lhop ..< (PCM_LEN - lhop) {
		err := abs_f32(g_pcm_tdac[i] - g_pcm_in[i])
		if err > max_tdac_err { max_tdac_err = err }
	}
	if max_tdac_err > 1.0e-4 {
		return 0xDEAD0002
	}

	_ = half_n
	return 0
}

@(export)
benchmark :: proc "c" () -> u64 #no_bounds_check {
	mdct_init(&g_bank_long, 1024)
	mdct_init(&g_bank_short, 256)
	synth_audio_corpus()

	err := verify_kat()
	if err != 0 { return err }

	h: u64 = 14695981039346656037

	// Run 3 passes of hybrid long/short Vorbis MDCT analysis, psychoacoustic-weighted
	// saturating quantization, dequantization, IMDCT synthesis, and TDAC overlap-add.
	for pass in 0 ..< 3 {
		for i in 0 ..< PCM_LEN { g_pcm_quant[i] = 0.0 }

		// Pass 0 & 2: Long block (N=1024); Pass 1: Short block (N=256) transient-switched bank
		bank := (pass == 1) ? &g_bank_short : &g_bank_long
		n := bank.n
		m := bank.m
		hop := n / 2
		qscale := f32(64.0 + f32(pass) * 32.0)
		inv_qscale := 1.0 / qscale

		for off := 0; off + n <= PCM_LEN; off += hop {
			mdct_forward(bank, &g_pcm_in[off], &g_spec[0])

			// Bark-like high-frequency masking curve + simd128 saturating float-to-int quantization
			for k := 0; k < m; k += 4 {
				// Mild psychoacoustic tilt across subbands
				tilt := 1.0 - 0.35 * (f32(k) / f32(m))
				v := load_f32x4(&g_spec[k])
				qv := sat_f32x4_to_i32x4(v, qscale * tilt, 32767.0)
				qarr := transmute([4]i32)qv
				g_qbins[k]     = qarr[0]
				g_qbins[k + 1] = qarr[1]
				g_qbins[k + 2] = qarr[2]
				g_qbins[k + 3] = qarr[3]

				// Dequantize back to float32 spectrum
				inv_t := inv_qscale / tilt
				dq := F32x4{f32(qarr[0]), f32(qarr[1]), f32(qarr[2]), f32(qarr[3])} * F32x4{inv_t, inv_t, inv_t, inv_t}
				store_f32x4(&g_spec[k], dq)
			}

			imdct_overlap_add(bank, &g_spec[0], &g_pcm_quant[off])

			// Mix quantized bins into checksum
			for k := 0; k < m; k += 8 {
				h = fnv1a64(h, u64(u32(g_qbins[k])))
			}
		}

		// Quantize reconstructed PCM to 16-bit integer samples using simd128 saturating f2i
		for i := hop; i + 4 <= PCM_LEN - hop; i += 4 {
			pv := load_f32x4(&g_pcm_quant[i])
			iv := sat_f32x4_to_i32x4(pv, 32767.0, 32767.0)
			iarr := transmute([4]i32)iv
			packed := (u64(u16(i16(iarr[0]))) << 48) |
			          (u64(u16(i16(iarr[1]))) << 32) |
			          (u64(u16(i16(iarr[2]))) << 16) |
			           u64(u16(i16(iarr[3])))
			h = fnv1a64(h, packed)
		}
	}

	return h
}
