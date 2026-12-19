package main

PI :: 3.14159265358979323846
TWO_PI :: 6.28318530717958647692
HALF_PI :: 1.57079632679489661923

// Pure-Odin deterministic range-reduced Taylor sine/cosine (zero host imports).
trig_sin :: proc "contextless" (x_in: f64) -> f64 {
	// Range-reduce to [-PI, PI] via floor(x / TWO_PI)
	k := f64(i64(x_in / TWO_PI))
	x := x_in - k * TWO_PI
	if x > PI do x -= TWO_PI
	else if x < -PI do x += TWO_PI

	if x > HALF_PI do x = PI - x
	else if x < -HALF_PI do x = -PI - x

	x2 := x * x
	term := x
	sum := x
	for i in 1..=9 {
		term *= -x2 / f64((2 * i) * (2 * i + 1))
		sum += term
	}
	return sum
}

trig_cos :: proc "contextless" (x_in: f64) -> f64 {
	return trig_sin(x_in + HALF_PI)
}

// Transposed Direct Form II (TDF-II) biquad filter for numerical stability at high Q.
Biquad :: struct {
	b0, b1, b2: f64,
	a1, a2:     f64,
	z1, z2:     f64,
}

biquad_reset :: proc "contextless" (b: ^Biquad) {
	b.z1 = 0
	b.z2 = 0
}

// RBJ Audio EQ Cookbook second-order notch filter:
// H(z) = (1 - 2*cos(w0)*z^-1 + z^-2) / ((1 + alpha) - 2*cos(w0)*z^-1 + (1 - alpha)*z^-2)
biquad_set_notch :: proc "contextless" (b: ^Biquad, sample_rate, freq_hz, q: f64) {
	w0 := TWO_PI * freq_hz / sample_rate
	cos_w0 := trig_cos(w0)
	sin_w0 := trig_sin(w0)
	alpha := sin_w0 / (2.0 * q)
	inv_a0 := 1.0 / (1.0 + alpha)

	b.b0 = inv_a0
	b.b1 = (-2.0 * cos_w0) * inv_a0
	b.b2 = inv_a0
	b.a1 = (-2.0 * cos_w0) * inv_a0
	b.a2 = (1.0 - alpha) * inv_a0
}

biquad_process :: proc "contextless" (b: ^Biquad, x: f64) -> f64 {
	y := b.b0 * x + b.z1
	b.z1 = b.b1 * x - b.a1 * y + b.z2
	b.z2 = b.b2 * x - b.a2 * y
	return y
}
