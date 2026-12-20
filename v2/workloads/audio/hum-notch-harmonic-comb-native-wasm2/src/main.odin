package main

SAMPLE_RATE :: 48000.0
FRAME_LEN :: 2048

in_buf:  [FRAME_LEN]f64
out_buf: [FRAME_LEN]f64

mix64 :: proc "contextless" (h, x: u64) -> u64 {
	acc := h ~ x
	acc *= 0x100000001b3
	acc ~= acc >> 33
	acc *= 0xff51afd7ed558ccd
	acc ~= acc >> 33
	return acc
}

quantize :: proc "contextless" (v_in: f64) -> u64 {
	v := v_in
	if v > 2.0 do v = 2.0
	else if v < -2.0 do v = -2.0
	scaled := v * 4194303.0
	rounded := scaled >= 0.0 ? scaled + 0.5 : scaled - 0.5
	return u64(i64(rounded))
}

synthesize_field_recording :: proc "contextless" (hum_hz, hum_amp: f64, block_offset: int) {
	for i in 0..<FRAME_LEN {
		t := f64(block_offset + i) / SAMPLE_RATE
		// Musical/speech foreground signal (440 Hz + 987 Hz + 2.3 kHz)
		fg := 0.30 * trig_sin(TWO_PI * 440.0 * t) +
		      0.18 * trig_sin(TWO_PI * 987.0 * t + 0.4) +
		      0.10 * trig_cos(TWO_PI * 2310.0 * t)

		// 5-harmonic mains hum interference (fundamental + odd/even buzz)
		hum := hum_amp * (
			1.00 * trig_sin(TWO_PI * (hum_hz * 1.0) * t + 0.1) +
			0.45 * trig_sin(TWO_PI * (hum_hz * 2.0) * t + 0.7) +
			0.65 * trig_sin(TWO_PI * (hum_hz * 3.0) * t + 1.1) +
			0.22 * trig_sin(TWO_PI * (hum_hz * 4.0) * t + 0.3) +
			0.30 * trig_sin(TWO_PI * (hum_hz * 5.0) * t + 1.9)
		)
		in_buf[i] = fg + hum
	}
}

@(export)
benchmark :: proc "c" () -> u64 {
	checksum: u64 = 0xcbf29ce484222325
	scenarios := [2]f64{50.0, 60.0}

	for s_idx in 0..<len(scenarios) {
		true_hum := scenarios[s_idx]
		bank: HumNotchBank
		// Start slightly mistuned, then adaptively detect and retune
		hum_bank_init(&bank, SAMPLE_RATE, 55.0, 18.0)

		for blk in 0..<16 {
			synthesize_field_recording(true_hum, 0.25, blk * FRAME_LEN)
			if blk == 0 {
				detected := detect_mains_fundamental(in_buf[:], SAMPLE_RATE)
				diff := detected - true_hum
				if diff < 0 do diff = -diff
				if diff > 0.6 {
					return 0xDEAD000800000000 | u64(s_idx)
				}
				hum_bank_retune(&bank, detected)
			}

			for i in 0..<FRAME_LEN {
				out_buf[i] = hum_bank_process_sample(&bank, in_buf[i])
				if (i & 15) == 0 {
					checksum = mix64(checksum, quantize(out_buf[i]))
				}
			}
		}

		// On settled block 3, verify hum harmonics are strongly attenuated while 440 Hz stays intact
		hum1_in  := probe_harmonic_energy(in_buf[:], SAMPLE_RATE, true_hum)
		hum1_out := probe_harmonic_energy(out_buf[:], SAMPLE_RATE, true_hum)
		hum3_in  := probe_harmonic_energy(in_buf[:], SAMPLE_RATE, true_hum * 3.0)
		hum3_out := probe_harmonic_energy(out_buf[:], SAMPLE_RATE, true_hum * 3.0)
		fg_in    := probe_harmonic_energy(in_buf[:], SAMPLE_RATE, 440.0)
		fg_out   := probe_harmonic_energy(out_buf[:], SAMPLE_RATE, 440.0)

		if hum1_out > hum1_in * 0.02 || hum3_out > hum3_in * 0.02 {
			return 0xDEAD000800000100 | u64(s_idx)
		}
		if fg_out < fg_in * 0.90 || fg_out > fg_in * 1.10 {
			return 0xDEAD000800000200 | u64(s_idx)
		}

		checksum = mix64(checksum, quantize(hum1_out * 1000.0))
		checksum = mix64(checksum, quantize(fg_out))
	}

	return checksum
}
