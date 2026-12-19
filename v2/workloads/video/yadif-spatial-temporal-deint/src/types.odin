package main

import "core:simd"

WIDTH  :: 160
HEIGHT :: 120
Y_LEN  :: WIDTH * HEIGHT

UV_W   :: WIDTH / 2
UV_H   :: HEIGHT / 2
UV_LEN :: UV_W * UV_H

NUM_FRAMES :: 10

U8x16 :: #simd[16]u8
U16x8 :: #simd[8]u16
I16x8 :: #simd[8]i16
I32x4 :: #simd[4]i32
F32x4 :: #simd[4]f32

FieldParity :: enum u8 {
	Top    = 0, // even scanlines (0, 2, 4, ...)
	Bottom = 1, // odd scanlines  (1, 3, 5, ...)
}

YadifMode :: enum u8 {
	Frame1x         = 0, // send 1 progressive frame per frame pair
	Field2x         = 1, // send 1 progressive frame per field (double rate)
	FrameNoSpatial  = 2, // skip spatial edge check (temporal clamp only)
}

YuvFrame :: struct {
	y: [Y_LEN]u8,
	u: [UV_LEN]u8,
	v: [UV_LEN]u8,
}

DeintStats :: struct {
	angle_counts:    [5]u64, // -2, -1, 0, +1, +2
	temporal_clamps: u64,
	comb_before:     u64,
	comb_after:      u64,
	sad_vs_ref:      u64,
}

abs_i32 :: #force_inline proc "contextless" (x: i32) -> i32 {
	return x < 0 ? -x : x
}

min_i32 :: #force_inline proc "contextless" (a, b: i32) -> i32 {
	return a < b ? a : b
}

max_i32 :: #force_inline proc "contextless" (a, b: i32) -> i32 {
	return a > b ? a : b
}

clamp_u8 :: #force_inline proc "contextless" (x: i32) -> u8 {
	if x < 0 { return 0 }
	if x > 255 { return 255 }
	return u8(x)
}

fnv1a64 :: #force_inline proc "contextless" (h, v: u64) -> u64 {
	return (h ~ v) * 1099511628211
}
