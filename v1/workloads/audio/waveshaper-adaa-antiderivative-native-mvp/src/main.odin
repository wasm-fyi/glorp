package main

import "core:simd"

NUM_FRAMES :: 4096
SAMPLE_RATE :: 48000.0

g_channels: [4]Adaa2TanhChannel
g_out_adaa: [NUM_FRAMES * 4]f32
g_out_naive: [NUM_FRAMES]f32

fnv1a_u64 :: #force_inline proc "contextless" (h_in: u64, v: u64) -> u64 {
	h := h_in
	for s: u32 = 0; s < 64; s += 8 {
		h ~= (v >> s) & 0xFF
		h *= 1099511628211
	}
	return h
}

@(export)
benchmark :: proc "contextless" () -> u64 {
	for ch := 0; ch < 4; ch += 1 {
		adaa2_reset(&g_channels[ch])
	}

	// Verify ADAA2 polynomial limit at small constant input (ill-conditioned branch)
	st_guard: Adaa2TanhChannel
	adaa2_reset(&st_guard)
	y_g0 := adaa2_tanh_step(&st_guard, 0.5)
	y_g1 := adaa2_tanh_step(&st_guard, 0.5 + 1e-7)
	y_g2 := adaa2_tanh_step(&st_guard, 0.5 - 1e-7)
	err_guard := fabs_d(y_g2 - tanh_d(0.5))
	if err_guard > 1e-4 {
		return 0xDEAD0001
	}
	_ = y_g0
	_ = y_g1

	drive4 := F32x4{6.5, 4.0, 9.0, 2.5}
	wet4 := F32x4{1.0, 0.85, 1.0, 0.75}

	// Process 4096 4-channel frames:
	// Ch 0: High-frequency two-tone (9.5 kHz + 11.3 kHz) heavy saturation (aliasing stress test)
	// Ch 1: Saw-like harmonic stack (5th-order bandlimited)
	// Ch 2: Hard-driven FM synth tone
	// Ch 3: Sub-bass + sweep
	h: u64 = 14695981039346656037
	sum_sq_diff := 0.0

	for n := 0; n < NUM_FRAMES; n += 1 {
		t := f64(n) / SAMPLE_RATE
		s0 := f32(0.55 * sin_d(TWO_PI_D * 9500.0 * t) + 0.55 * sin_d(TWO_PI_D * 11300.0 * t))
		s1 := f32(0.60 * sin_d(TWO_PI_D * 440.0 * t) + 0.30 * sin_d(TWO_PI_D * 880.0 * t) + 0.15 * sin_d(TWO_PI_D * 1320.0 * t))
		s2 := f32(0.85 * sin_d(TWO_PI_D * 1400.0 * t + 2.4 * sin_d(TWO_PI_D * 310.0 * t)))
		s3 := f32(0.75 * sin_d(TWO_PI_D * 82.4 * t) + 0.25 * sin_d(TWO_PI_D * 3200.0 * t))

		in4 := F32x4{s0, s1, s2, s3}
		out4 := adaa2_simd_pre_post_4ch(in4, drive4, wet4, &g_channels)
		arr := simd.to_array(out4)

		base := n * 4
		g_out_adaa[base + 0] = arr[0]
		g_out_adaa[base + 1] = arr[1]
		g_out_adaa[base + 2] = arr[2]
		g_out_adaa[base + 3] = arr[3]

		// Also compute naive un-antialiased tanh on Ch 0 to verify bounded divergence
		naive0 := f32(tanh_d(f64(s0) * 6.5))
		g_out_naive[n] = naive0
		d := f64(arr[0] - naive0)
		sum_sq_diff += d * d
	}

	// Verify ADAA2 genuinely differs from naive aliased tanh on the 9.5+11.3kHz signal
	// (because ADAA2 attenuates high-frequency intermodulation aliasing!)
	rms_diff := sum_sq_diff / f64(NUM_FRAMES)
	if rms_diff < 1e-3 {
		return 0xDEAD0002
	}

	// Hash all 4 output channels
	for i := 0; i < NUM_FRAMES * 4; i += 1 {
		q := i64(g_out_adaa[i] * 65536.0)
		h = fnv1a_u64(h, transmute(u64)q)
	}
	h = fnv1a_u64(h, transmute(u64)i64(rms_diff * 65536.0))
	return h
}
