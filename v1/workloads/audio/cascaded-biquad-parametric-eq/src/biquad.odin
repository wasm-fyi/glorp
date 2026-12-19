package main

NUM_BANDS :: 6

Filter_Type :: enum u8 {
	Bypass,
	Lowpass,
	Highpass,
	Bandpass,
	Notch,
	Peaking,
	Low_Shelf,
	High_Shelf,
}

Band_Spec :: struct {
	kind:     Filter_Type,
	freq_hz:  f32,
	q_or_s:   f32,
	gain_db:  f32,
}

Biquad_Coeffs :: struct {
	b0, b1, b2: f32,
	a1, a2:     f32,
}

Biquad_State :: struct {
	z1, z2: f32,
}

Biquad_Bank :: struct {
	coeffs: [NUM_BANDS]Biquad_Coeffs,
	states: [2][NUM_BANDS]Biquad_State,
}

design_biquad :: proc "contextless" (spec: Band_Spec, sample_rate: f32) -> Biquad_Coeffs {
	if spec.kind == .Bypass {
		return Biquad_Coeffs{b0 = 1.0, b1 = 0.0, b2 = 0.0, a1 = 0.0, a2 = 0.0}
	}

	fc := dsp_clamp_f32(spec.freq_hz, 10.0, sample_rate * 0.47)
	q := spec.q_or_s < 0.1 ? 0.1 : spec.q_or_s

	w0 := TWO_PI * f64(fc) / f64(sample_rate)
	cos_w0 := dsp_cos(w0)
	sin_w0 := dsp_sin(w0)
	A := dsp_pow10(f64(spec.gain_db) / 40.0)
	alpha := sin_w0 / (2.0 * f64(q))

	b0, b1, b2: f64 = 1.0, 0.0, 0.0
	a0, a1, a2: f64 = 1.0, 0.0, 0.0

	switch spec.kind {
	case .Bypass:
		b0 = 1.0
	case .Lowpass:
		b0 = (1.0 - cos_w0) * 0.5
		b1 = 1.0 - cos_w0
		b2 = (1.0 - cos_w0) * 0.5
		a0 = 1.0 + alpha
		a1 = -2.0 * cos_w0
		a2 = 1.0 - alpha
	case .Highpass:
		b0 = (1.0 + cos_w0) * 0.5
		b1 = -(1.0 + cos_w0)
		b2 = (1.0 + cos_w0) * 0.5
		a0 = 1.0 + alpha
		a1 = -2.0 * cos_w0
		a2 = 1.0 - alpha
	case .Bandpass:
		b0 = alpha
		b1 = 0.0
		b2 = -alpha
		a0 = 1.0 + alpha
		a1 = -2.0 * cos_w0
		a2 = 1.0 - alpha
	case .Notch:
		b0 = 1.0
		b1 = -2.0 * cos_w0
		b2 = 1.0
		a0 = 1.0 + alpha
		a1 = -2.0 * cos_w0
		a2 = 1.0 - alpha
	case .Peaking:
		b0 = 1.0 + alpha * A
		b1 = -2.0 * cos_w0
		b2 = 1.0 - alpha * A
		a0 = 1.0 + alpha / A
		a1 = -2.0 * cos_w0
		a2 = 1.0 - alpha / A
	case .Low_Shelf:
		slope := dsp_clamp_f32(q, 0.2, 2.0)
		sa := (sin_w0 * 0.5) * dsp_sqrt((A + 1.0 / A) * (1.0 / f64(slope) - 1.0) + 2.0)
		two_sqrtA_sa := 2.0 * dsp_sqrt(A) * sa
		b0 = A * ((A + 1.0) - (A - 1.0) * cos_w0 + two_sqrtA_sa)
		b1 = 2.0 * A * ((A - 1.0) - (A + 1.0) * cos_w0)
		b2 = A * ((A + 1.0) - (A - 1.0) * cos_w0 - two_sqrtA_sa)
		a0 = (A + 1.0) + (A - 1.0) * cos_w0 + two_sqrtA_sa
		a1 = -2.0 * ((A - 1.0) + (A + 1.0) * cos_w0)
		a2 = (A + 1.0) + (A - 1.0) * cos_w0 - two_sqrtA_sa
	case .High_Shelf:
		slope := dsp_clamp_f32(q, 0.2, 2.0)
		sa := (sin_w0 * 0.5) * dsp_sqrt((A + 1.0 / A) * (1.0 / f64(slope) - 1.0) + 2.0)
		two_sqrtA_sa := 2.0 * dsp_sqrt(A) * sa
		b0 = A * ((A + 1.0) + (A - 1.0) * cos_w0 + two_sqrtA_sa)
		b1 = -2.0 * A * ((A - 1.0) + (A + 1.0) * cos_w0)
		b2 = A * ((A + 1.0) + (A - 1.0) * cos_w0 - two_sqrtA_sa)
		a0 = (A + 1.0) - (A - 1.0) * cos_w0 + two_sqrtA_sa
		a1 = 2.0 * ((A - 1.0) - (A + 1.0) * cos_w0)
		a2 = (A + 1.0) - (A - 1.0) * cos_w0 - two_sqrtA_sa
	}

	inv_a0 := 1.0 / a0
	return Biquad_Coeffs{
		b0 = f32(b0 * inv_a0),
		b1 = f32(b1 * inv_a0),
		b2 = f32(b2 * inv_a0),
		a1 = f32(a1 * inv_a0),
		a2 = f32(a2 * inv_a0),
	}
}

biquad_mag_sq :: proc "contextless" (c: Biquad_Coeffs, freq_hz, sample_rate: f64) -> f64 {
	w := TWO_PI * freq_hz / sample_rate
	cw := dsp_cos(w)
	c2w := dsp_cos(2.0 * w)
	sw := dsp_sin(w)
	s2w := dsp_sin(2.0 * w)

	nr := f64(c.b0) + f64(c.b1) * cw + f64(c.b2) * c2w
	ni := -(f64(c.b1) * sw + f64(c.b2) * s2w)
	dr := 1.0 + f64(c.a1) * cw + f64(c.a2) * c2w
	di := -(f64(c.a1) * sw + f64(c.a2) * s2w)

	num := nr * nr + ni * ni
	den := dr * dr + di * di
	if den < 1e-24 do den = 1e-24
	return num / den
}

bank_init :: proc "contextless" (bank: ^Biquad_Bank, specs: [NUM_BANDS]Band_Spec, sample_rate: f32) {
	for b := 0; b < NUM_BANDS; b += 1 {
		bank.coeffs[b] = design_biquad(specs[b], sample_rate)
		bank.states[0][b] = Biquad_State{z1 = 0.0, z2 = 0.0}
		bank.states[1][b] = Biquad_State{z1 = 0.0, z2 = 0.0}
	}
}

df2t_step :: #force_inline proc "contextless" (c: Biquad_Coeffs, s: ^Biquad_State, x: f32) -> f32 {
	y := c.b0 * x + s.z1
	s.z1 = c.b1 * x - c.a1 * y + s.z2
	s.z2 = c.b2 * x - c.a2 * y
	return y
}

bank_process_stereo :: proc "contextless" (
	bank: ^Biquad_Bank,
	in_l, in_r: [^]f32,
	out_l, out_r: [^]f32,
	num_frames: u32,
) {
	for n: u32 = 0; n < num_frames; n += 1 {
		xl := in_l[n]
		xr := in_r[n]
		for b := 0; b < NUM_BANDS; b += 1 {
			c := bank.coeffs[b]
			xl = df2t_step(c, &bank.states[0][b], xl)
			xr = df2t_step(c, &bank.states[1][b], xr)
		}
		out_l[n] = xl
		out_r[n] = xr
	}
}
