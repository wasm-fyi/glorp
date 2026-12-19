package main

BLOCK_FRAMES :: 2048

g_in_l: [BLOCK_FRAMES]f32
g_in_r: [BLOCK_FRAMES]f32
g_out_l: [BLOCK_FRAMES]f32
g_out_r: [BLOCK_FRAMES]f32

fnv1a64_u32 :: proc "contextless" (h: u64, v: u32) -> u64 {
	acc := h
	for s: u32 = 0; s < 32; s += 8 {
		acc ~= u64((v >> s) & 0xFF)
		acc *= 1099511628211
	}
	return acc
}

quantize_sample :: proc "contextless" (x: f32) -> u32 {
	c := dsp_clamp_f32(x, -4.0, 4.0)
	return u32(i32(c * 4194304.0))
}

verify_eq_theory :: proc "contextless" () -> bool {
	fs: f32 = 48000.0

	// 1. Peaking +6 dB at 1000 Hz => |H(1000)|^2 ~= 10^(6/10) ~= 3.981
	pk := design_biquad(Band_Spec{.Peaking, 1000.0, 2.0, 6.0}, fs)
	mag_center := biquad_mag_sq(pk, 1000.0, f64(fs))
	mag_low := biquad_mag_sq(pk, 60.0, f64(fs))
	if dsp_abs(mag_center - 3.98107) > 0.03 do return false
	if dsp_abs(mag_low - 1.0) > 0.01 do return false

	// 2. Notch at 2000 Hz => |H(2000)|^2 ~= 0, |H(200)|^2 ~= 1
	nt := design_biquad(Band_Spec{.Notch, 2000.0, 4.0, 0.0}, fs)
	if biquad_mag_sq(nt, 2000.0, f64(fs)) > 1e-4 do return false
	if dsp_abs(biquad_mag_sq(nt, 200.0, f64(fs)) - 1.0) > 0.01 do return false

	// 3. Time-domain steady-state DF2T energy matches analytic |H(1000)|^2 on peaking filter
	st := Biquad_State{0.0, 0.0}
	in_e: f64 = 0.0
	out_e: f64 = 0.0
	w := TWO_PI * 1000.0 / f64(fs)
	for n := 0; n < 1200; n += 1 {
		x := f32(dsp_sin(w * f64(n)))
		y := df2t_step(pk, &st, x)
		if n >= 600 {
			in_e += f64(x) * f64(x)
			out_e += f64(y) * f64(y)
		}
	}
	if dsp_abs((out_e / in_e) - mag_center) > 0.02 do return false
	return true
}

synth_multitone_bed :: proc "contextless" (seed: u32, sample_rate: f32) {
	freqs := [8]f32{55.0, 110.0, 246.94, 440.0, 987.77, 2200.0, 4800.0, 10500.0}
	for n: u32 = 0; n < BLOCK_FRAMES; n += 1 {
		t := f64(n) / f64(sample_rate)
		l: f32 = 0.0
		r: f32 = 0.0
		for k := 0; k < 8; k += 1 {
			f := f64(freqs[k]) * (1.0 + 0.03 * f64(seed))
			amp := f32(0.14 / (1.0 + 0.2 * f64(k)))
			sl := f32(dsp_sin(TWO_PI * f * t + 0.1 * f64(k)))
			sr := f32(dsp_cos(TWO_PI * f * t + 0.25 * f64(k)))
			l += amp * sl
			r += amp * sr
		}
		// Add periodic transient impulse every 512 samples to excite filter ring
		if (n & 511) == 0 {
			l += 0.35
			r -= 0.35
		}
		g_in_l[n] = l
		g_in_r[n] = r
	}
}

@(export)
benchmark :: proc "c" () -> u64 {
	if !verify_eq_theory() do return 0xDEAD0001

	presets := [3][NUM_BANDS]Band_Spec{
		{
			{.Highpass,   85.0,   0.707,  0.0},
			{.Low_Shelf,  180.0,  0.80,   3.5},
			{.Peaking,    420.0,  1.80,  -4.0},
			{.Peaking,    2800.0, 1.40,   4.5},
			{.Notch,      6400.0, 6.00,   0.0},
			{.High_Shelf, 9500.0, 0.75,   2.5},
		},
		{
			{.Low_Shelf,  110.0,  0.707,  5.0},
			{.Peaking,    310.0,  1.20,  -2.5},
			{.Peaking,    1250.0, 2.20,   3.0},
			{.Notch,      3150.0, 5.00,   0.0},
			{.Peaking,    5600.0, 1.60,  -3.5},
			{.Lowpass,    12000.0,0.707,  0.0},
		},
		{
			{.Highpass,   40.0,   0.707,  0.0},
			{.Peaking,    160.0,  1.50,   4.0},
			{.Bandpass,   1000.0, 0.85,   0.0},
			{.Peaking,    2400.0, 2.50,   6.0},
			{.Peaking,    7200.0, 1.10,  -2.0},
			{.High_Shelf, 11000.0,0.90,   4.0},
		},
	}

	sample_rates := [3]f32{48000.0, 44100.0, 48000.0}

	checksum: u64 = 14695981039346656037
	bank: Biquad_Bank

	for p: u32 = 0; p < 3; p += 1 {
		fs := sample_rates[p]
		synth_multitone_bed(p, fs)
		bank_init(&bank, presets[p], fs)

		// Hash analytic response across 8 octave probe frequencies
		for f := 60.0; f <= 16000.0; f *= 2.0 {
			total_mag: f64 = 1.0
			for b := 0; b < NUM_BANDS; b += 1 {
				total_mag *= biquad_mag_sq(bank.coeffs[b], f, f64(fs))
			}
			checksum = fnv1a64_u32(checksum, quantize_sample(f32(total_mag)))
		}

		for rep := 0; rep < 2; rep += 1 {
			bank_process_stereo(&bank, &g_in_l[0], &g_in_r[0], &g_out_l[0], &g_out_r[0], BLOCK_FRAMES)
			for i: u32 = 0; i < BLOCK_FRAMES; i += 1 {
				checksum = fnv1a64_u32(checksum, quantize_sample(g_out_l[i]))
				checksum = fnv1a64_u32(checksum, quantize_sample(g_out_r[i]))
			}
		}

		for b := 0; b < NUM_BANDS; b += 1 {
			checksum = fnv1a64_u32(checksum, quantize_sample(bank.states[0][b].z1))
			checksum = fnv1a64_u32(checksum, quantize_sample(bank.states[1][b].z2))
		}
	}

	return checksum
}
