package main

g_state: FlacEncoderState
g_bw: BitWriter
g_left: [MAX_BLOCK]i32
g_right: [MAX_BLOCK]i32

sin_approx :: proc "contextless" (x_in: f32) -> f32 {
	PI :: f32(3.14159265358979323846)
	return cos_approx(x_in - PI * 0.5)
}

fnv1a64 :: proc "contextless" (h: u64, data: []u8) -> u64 {
	acc := h
	for i := 0; i < len(data); i += 1 {
		acc ~= u64(data[i])
		acc *= 1099511628211
	}
	return acc
}

generate_audio_frame :: proc "contextless" (frame_idx: u32, bps: u32, left: []i32, right: []i32) {
	TWO_PI :: f32(6.28318530717958647692)
	scale: f32 = 24000.0 if bps == 16 else 4000000.0
	f0 := f32(110.0 + f32(frame_idx & 3) * 55.0)
	f1 := f32(440.0 + f32(frame_idx) * 37.5)
	sr :: f32(44100.0)

	for i := 0; i < MAX_BLOCK; i += 1 {
		t := f32(i + int(frame_idx) * MAX_BLOCK) / sr
		// Harmonic rich + FM vibrato + transient burst
		mod := sin_approx(TWO_PI * 6.5 * t) * 0.25
		s_l := 0.55 * sin_approx(TWO_PI * f0 * t + mod) +
			0.30 * sin_approx(TWO_PI * f1 * t) +
			0.15 * cos_approx(TWO_PI * (f1 * 2.5) * t)
		s_r := 0.50 * sin_approx(TWO_PI * f0 * t - mod) +
			0.32 * cos_approx(TWO_PI * (f1 * 1.01) * t) +
			0.12 * sin_approx(TWO_PI * (f0 * 3.0) * t)

		// Deterministic pseudo-random dither/texture
		h := (u32(i) * 2654435761 + frame_idx * 2246822519) & 0x7FFF
		dither := (f32(i32(h) - 16384) / 16384.0) * 0.015

		// Use float-to-int saturating truncation
		vl := (s_l + dither) * scale
		vr := (s_r - dither) * scale
		left[i] = i32(vl)
		right[i] = i32(vr)
	}
}

@(export)
benchmark :: proc "c" () -> u64 {
	init_hann_window(&g_state.hann, MAX_BLOCK)
	checksum: u64 = 14695981039346656037

	// Encode two FLAC streams: 6 frames of 16-bit PCM + 4 frames of 24-bit PCM
	configs := [2]u32{16, 24}
	frame_counts := [2]u32{6, 4}

	for c := 0; c < 2; c += 1 {
		bps := configs[c]
		num_frames := frame_counts[c]

		bw_reset(&g_bw)
		flac_write_streaminfo(&g_bw, 44100, 2, bps, u64(num_frames) * MAX_BLOCK)

		for f: u32 = 0; f < num_frames; f += 1 {
			generate_audio_frame(f + u32(c) * 16, bps, g_left[:], g_right[:])
			f_start, f_end := flac_encode_stereo_frame(&g_state, &g_bw, g_left[:], g_right[:], f, bps)
			if !flac_verify_frame(&g_state, g_bw.buf[f_start:f_end], g_left[:], g_right[:], f) {
				return 0xDEAD0000 | u64(c << 8) | u64(f)
			}
		}
		checksum = fnv1a64(checksum, g_bw.buf[:g_bw.byte_pos])
		checksum ~= u64(g_bw.byte_pos)
		checksum *= 1099511628211
	}

	return checksum
}
