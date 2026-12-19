package main

FRAME_W :: 256
FRAME_H :: 256
CTU_SIZE :: 64
CTU_COLS :: FRAME_W / CTU_SIZE // 4
CTU_ROWS :: FRAME_H / CTU_SIZE // 4
NUM_CTUS :: CTU_COLS * CTU_ROWS // 16

SAO_MAX_OFFSET :: 7
SAO_BANDS :: 32

SaoType :: enum u8 {
	OFF = 0,
	BO  = 1,
	EO_0   = 2,
	EO_90  = 3,
	EO_135 = 4,
	EO_45  = 5,
}

SaoCtuParams :: struct {
	mode:     SaoType,
	band_pos: u8,
	offsets:  [4]i8,
	rd_gain:  i64,
}

SaoStats :: struct {
	bo_count: [SAO_BANDS]i32,
	bo_diff:  [SAO_BANDS]i32,
	eo_count: [4][5]i32, // [dir 0..3][edgeIdx 0..4]
	eo_diff:  [4][5]i32,
}

clip_i32 :: #force_inline proc "contextless" (v, lo, hi: i32) -> i32 {
	if v < lo { return lo }
	if v > hi { return hi }
	return v
}

sign_i32 :: #force_inline proc "contextless" (a, b: i32) -> i32 {
	if a > b { return 1 }
	if a < b { return -1 }
	return 0
}
