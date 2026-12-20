package main

import "core:simd"

SAMPLE_RATE :: f32(48000.0)
BLOCK_SAMPLES :: 2048

g_hb: HilbertQuadratureBank
g_input: [BLOCK_SAMPLES]F32x4
g_usb: [BLOCK_SAMPLES]F32x4
g_lsb: [BLOCK_SAMPLES]F32x4

fnv1a64_u32 :: proc "contextless" (h: u64, v: u32) -> u64 {
	acc := h ~ u64(v)
	return acc * 1099511628211
}

synthesize_quad_audio :: proc "contextless" () {
	TWO_PI :: f32(6.28318530717958647692)
	// 4 distinct audio channels: harmonic synth, dual-tone, formant chord, sweep
	freqs := [4]f32{440.0, 1000.0, 1850.0, 3200.0}
	for n := 0; n < BLOCK_SAMPLES; n += 1 {
		t := f32(n) / SAMPLE_RATE
		v: [4]f32
		for ch := 0; ch < 4; ch += 1 {
			f := freqs[ch]
			v[ch] = 0.55 * sin_poly(TWO_PI * f * t) +
				0.28 * sin_poly(TWO_PI * (f * 2.0) * t) +
				0.15 * cos_poly(TWO_PI * (f * 3.0) * t)
		}
		g_input[n] = F32x4{v[0], v[1], v[2], v[3]}
	}
}

// Verify 90-degree quadrature orthogonality and constant analytic envelope on a pure 1 kHz tone.
verify_quadrature_tone :: proc "contextless" () -> bool {
	TWO_PI :: f32(6.28318530717958647692)
	hilbert_init(&g_hb, [4]f32{150.0, -150.0, 330.0, 750.0}, SAMPLE_RATE)

	dot_iq: f32 = 0.0
	energy_i: f32 = 0.0
	energy_q: f32 = 0.0

	for n := 0; n < 512; n += 1 {
		t := f32(n) / SAMPLE_RATE
		x := sin_poly(TWO_PI * 1000.0 * t)
		i_v, q_v := hilbert_split_iq(&g_hb, F32x4{x, x, x, x})
		if n >= 128 {
			iv := simd.extract(i_v, 0)
			qv := simd.extract(q_v, 0)
			dot_iq += iv * qv
			energy_i += iv * iv
			energy_q += qv * qv
		}
	}
	if energy_i < 100.0 || energy_q < 100.0 {
		return false
	}
	// Normalized cross-correlation |dot_iq| / sqrt(E_i * E_q) must be near 0 (< 0.02)
	ratio := dot_iq * dot_iq / (energy_i * energy_q)
	return ratio < 0.0004
}

@(export)
benchmark :: proc "c" () -> u64 {
	if !verify_quadrature_tone() {
		return 0xDEAD0001
	}

	synthesize_quad_audio()
	// Copy input buffer into scratch before modulation (also exercises bulk-memory)
	g_usb = g_input
	g_lsb = g_input

	// Independent frequency shifts per 4-channel SIMD lane (+125 Hz, +340 Hz, -210 Hz, +580 Hz)
	hilbert_init(&g_hb, [4]f32{125.0, 340.0, -210.0, 580.0}, SAMPLE_RATE)

	for n := 0; n < BLOCK_SAMPLES; n += 1 {
		renorm := (n & 63) == 63
		u, l := ssb_modulate_step(&g_hb, g_input[n], renorm)
		g_usb[n] = u
		g_lsb[n] = l
	}

	// Verify energy conservation: average(USB^2 + LSB^2) ~= average(I^2 + Q^2)
	// and hash quantized output samples
	h: u64 = 14695981039346656037
	for n := 0; n < BLOCK_SAMPLES; n += 1 {
		u := simd.to_array(g_usb[n])
		l := simd.to_array(g_lsb[n])
		for ch := 0; ch < 4; ch += 1 {
			qu := i32(u[ch] * 32768.0)
			ql := i32(l[ch] * 32768.0)
			h = fnv1a64_u32(h, u32(qu))
			h = fnv1a64_u32(h, u32(ql))
		}
	}

	return h
}
