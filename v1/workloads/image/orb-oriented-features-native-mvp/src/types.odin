package main

IMG_W :: 128
IMG_H :: 128
NUM_OCTAVES :: 4
PYR_PIXELS :: 21760 // 128*128 + 64*64 + 32*32 + 16*16
MAX_KEYPOINTS :: 128

LEVEL_DIMS := [NUM_OCTAVES]int{128, 64, 32, 16}
LEVEL_OFFS := [NUM_OCTAVES]int{0, 16384, 20480, 21504}

Keypoint :: struct {
	x:         i32,
	y:         i32,
	octave:    i32,
	harris:    f32,
	angle_cos: f32,
	angle_sin: f32,
}

Descriptor :: [8]u32 // 256-bit rBRIEF

FeatureSet :: struct {
	kp:    [MAX_KEYPOINTS]Keypoint,
	desc:  [MAX_KEYPOINTS]Descriptor,
	count: int,
}

Match :: struct {
	idx_a: i32,
	idx_b: i32,
	dist:  u32,
}

fabs_f32 :: proc "contextless" (x: f32) -> f32 {
	return x < 0 ? -x : x
}

sqrt_f32 :: proc "contextless" (x: f32) -> f32 {
	if x <= 0 { return 0 }
	bits := transmute(u32)x
	bits = (bits >> 1) + 0x1FC00000
	y := transmute(f32)bits
	y = 0.5 * (y + x / y)
	y = 0.5 * (y + x / y)
	y = 0.5 * (y + x / y)
	y = 0.5 * (y + x / y)
	return y
}

// Range-reduced deterministic sin/cos for angle in radians
sin_cos_f32 :: proc "contextless" (theta: f32) -> (f32, f32) {
	PI :: 3.1415926535897932
	TWO_PI :: 6.2831853071795865
	HALF_PI :: 1.5707963267948966

	x := theta
	// Wrap to [-pi, pi]
	k := i32(x / TWO_PI)
	x -= f32(k) * TWO_PI
	if x > PI { x -= TWO_PI }
	if x < -PI { x += TWO_PI }

	// Map to [-pi/2, pi/2] keeping track of cos sign
	cos_sign: f32 = 1.0
	if x > HALF_PI {
		x = PI - x
		cos_sign = -1.0
	} else if x < -HALF_PI {
		x = -PI - x
		cos_sign = -1.0
	}

	x2 := x * x
	s := x * (1.0 - x2 * (0.16666667 - x2 * (0.00833333 - x2 * 0.0001984127)))
	c := cos_sign * (1.0 - x2 * (0.5 - x2 * (0.04166667 - x2 * 0.0013888889)))
	return s, c
}

fnv1a64_u64 :: proc "contextless" (h_in: u64, v: u64) -> u64 {
	h := h_in
	for s: u32 = 0; s < 64; s += 8 {
		h ~= (v >> s) & 0xFF
		h *= 1099511628211
	}
	return h
}
