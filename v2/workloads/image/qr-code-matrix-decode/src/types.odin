package main

IMG_W :: 160
IMG_H :: 160
N_PIX :: IMG_W * IMG_H
MAX_QR_DIM :: 29 // Version 3 = 29x29

Point2f :: struct {
	x: f32,
	y: f32,
}

Mat3 :: struct {
	m: [9]f64,
}

QrVersionSpec :: struct {
	version:    int,
	dim:        int,
	total_cw:   int,
	data_cw:    int,
	ec_cw:      int,
	align_pos:  int, // 0 for v1, 18 for v2, 22 for v3
}

// Single-block EC Level M specifications from ISO/IEC 18004
QR_SPECS := [3]QrVersionSpec{
	{version = 1, dim = 21, total_cw = 26, data_cw = 16, ec_cw = 10, align_pos = 0},
	{version = 2, dim = 25, total_cw = 44, data_cw = 28, ec_cw = 16, align_pos = 18},
	{version = 3, dim = 29, total_cw = 70, data_cw = 44, ec_cw = 26, align_pos = 22},
}

fabs_f32 :: proc "contextless" (x: f32) -> f32 {
	return x < 0 ? -x : x
}

fabs_f64 :: proc "contextless" (x: f64) -> f64 {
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

fnv1a64_u64 :: proc "contextless" (h_in: u64, v: u64) -> u64 {
	h := h_in
	for s: u32 = 0; s < 64; s += 8 {
		h ~= (v >> s) & 0xFF
		h *= 1099511628211
	}
	return h
}

fnv1a64_bytes :: proc "contextless" (h_in: u64, data: []u8) -> u64 {
	h := h_in
	for b in data {
		h ~= u64(b)
		h *= 1099511628211
	}
	return h
}
