package main

NUM_HARMONICS :: 5

HumNotchBank :: struct {
	notches:     [NUM_HARMONICS]Biquad,
	sample_rate: f64,
	base_freq:   f64,
	base_q:      f64,
}

hum_bank_init :: proc "contextless" (bank: ^HumNotchBank, sample_rate, base_freq, base_q: f64) {
	bank.sample_rate = sample_rate
	bank.base_freq = base_freq
	bank.base_q = base_q
	for k in 0..<NUM_HARMONICS {
		harm_freq := base_freq * f64(k + 1)
		// Slightly widen Q on higher harmonics while keeping passband transparent
		q := base_q * (1.0 + 0.12 * f64(k))
		biquad_set_notch(&bank.notches[k], sample_rate, harm_freq, q)
		biquad_reset(&bank.notches[k])
	}
}

hum_bank_retune :: proc "contextless" (bank: ^HumNotchBank, new_base_freq: f64) {
	bank.base_freq = new_base_freq
	for k in 0..<NUM_HARMONICS {
		harm_freq := new_base_freq * f64(k + 1)
		q := bank.base_q * (1.0 + 0.12 * f64(k))
		biquad_set_notch(&bank.notches[k], bank.sample_rate, harm_freq, q)
	}
}

hum_bank_process_sample :: proc "contextless" (bank: ^HumNotchBank, x: f64) -> f64 {
	y := x
	for k in 0..<NUM_HARMONICS {
		y = biquad_process(&bank.notches[k], y)
	}
	return y
}

// Quadrature DFT probe at arbitrary frequency (with Hann windowing to suppress leakage)
probe_harmonic_energy :: proc "contextless" (samples: []f64, sample_rate, freq_hz: f64) -> f64 {
	n := len(samples)
	if n == 0 do return 0
	w := TWO_PI * freq_hz / sample_rate
	inv_nm1 := 1.0 / f64(n - 1)
	re, im: f64
	for i in 0..<n {
		win := 0.5 * (1.0 - trig_cos(TWO_PI * f64(i) * inv_nm1))
		s := samples[i] * win
		ang := w * f64(i)
		re += s * trig_cos(ang)
		im += s * trig_sin(ang)
	}
	nf := f64(n)
	return (re * re + im * im) / (nf * nf)
}

// Adaptive mains frequency estimator scanning 49.5..50.5 Hz and 59.5..60.5 Hz
// across the 1st, 2nd, and 3rd harmonics to pick the strongest hum comb.
detect_mains_fundamental :: proc "contextless" (samples: []f64, sample_rate: f64) -> f64 {
	candidates := [6]f64{49.6, 50.0, 50.4, 59.6, 60.0, 60.4}
	best_freq := 60.0
	best_score := -1.0

	for c in candidates {
		score := probe_harmonic_energy(samples, sample_rate, c) +
		         0.75 * probe_harmonic_energy(samples, sample_rate, c * 2.0) +
		         0.50 * probe_harmonic_energy(samples, sample_rate, c * 3.0)
		if score > best_score {
			best_score = score
			best_freq = c
		}
	}
	return best_freq
}
