package main

// EBML & Matroska Element IDs
ID_EBML              :: u64(0x1A45DFA3)
ID_EBML_VERSION      :: u64(0x4286)
ID_EBML_READ_VERSION :: u64(0x42F7)
ID_EBML_MAX_ID_LEN   :: u64(0x42F2)
ID_EBML_MAX_SIZE_LEN :: u64(0x42F3)
ID_DOC_TYPE          :: u64(0x4282)
ID_DOC_TYPE_VERSION  :: u64(0x4287)

ID_SEGMENT           :: u64(0x18538067)
ID_SEEK_HEAD         :: u64(0x114D9B74)
ID_SEEK              :: u64(0x4DBB)
ID_SEEK_ID           :: u64(0x53AB)
ID_SEEK_POSITION     :: u64(0x53AC)

ID_INFO              :: u64(0x1549A966)
ID_TIMECODE_SCALE    :: u64(0x2AD7B1)
ID_DURATION          :: u64(0x4489)
ID_MUXING_APP        :: u64(0x4D80)

ID_TRACKS            :: u64(0x1654AE6B)
ID_TRACK_ENTRY       :: u64(0xAE)
ID_TRACK_NUMBER      :: u64(0xD7)
ID_TRACK_UID         :: u64(0x73C5)
ID_TRACK_TYPE        :: u64(0x83)
ID_CODEC_ID          :: u64(0x86)
ID_CODEC_PRIVATE     :: u64(0x63A2)
ID_VIDEO             :: u64(0xE0)
ID_PIXEL_WIDTH       :: u64(0xB0)
ID_PIXEL_HEIGHT      :: u64(0xBA)
ID_AUDIO             :: u64(0xE1)
ID_SAMPLING_FREQ     :: u64(0xB5)
ID_CHANNELS          :: u64(0x9F)

ID_CLUSTER           :: u64(0x1F43B675)
ID_CLUSTER_TIMECODE  :: u64(0xE7)
ID_SIMPLE_BLOCK      :: u64(0xA3)
ID_BLOCK_GROUP       :: u64(0xA0)
ID_BLOCK             :: u64(0xA1)
ID_BLOCK_DURATION    :: u64(0x9B)

ID_CUES              :: u64(0x1C53BB6B)
ID_CUE_POINT         :: u64(0xBB)
ID_CUE_TIME          :: u64(0xB3)
ID_CUE_TRACK_POS     :: u64(0xB7)
ID_CUE_TRACK         :: u64(0xF7)
ID_CUE_CLUSTER_POS   :: u64(0xF1)

// 256-entry VINT length LUT: maps first byte -> total byte length (1..8), 0 if invalid (0x00)
@(rodata)
VINT_LEN_LUT := [256]u8{
	0, 8, 7, 7, 6, 6, 6, 6, 5, 5, 5, 5, 5, 5, 5, 5,
	4, 4, 4, 4, 4, 4, 4, 4, 4, 4, 4, 4, 4, 4, 4, 4,
	3, 3, 3, 3, 3, 3, 3, 3, 3, 3, 3, 3, 3, 3, 3, 3,
	3, 3, 3, 3, 3, 3, 3, 3, 3, 3, 3, 3, 3, 3, 3, 3,
	2, 2, 2, 2, 2, 2, 2, 2, 2, 2, 2, 2, 2, 2, 2, 2,
	2, 2, 2, 2, 2, 2, 2, 2, 2, 2, 2, 2, 2, 2, 2, 2,
	2, 2, 2, 2, 2, 2, 2, 2, 2, 2, 2, 2, 2, 2, 2, 2,
	2, 2, 2, 2, 2, 2, 2, 2, 2, 2, 2, 2, 2, 2, 2, 2,
	1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1,
	1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1,
	1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1,
	1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1,
	1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1,
	1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1,
	1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1,
	1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1,
}

@(rodata)
VINT_MASK_LUT := [9]u8{
	0x00, 0x7F, 0x3F, 0x1F, 0x0F, 0x07, 0x03, 0x01, 0x00,
}

@(rodata)
VINT_UNKNOWN_SENTINEL := [9]u64{
	0,
	0x7F,
	0x3FFF,
	0x1FFFFF,
	0x0FFFFFFF,
	0x07FFFFFFFF,
	0x03FFFFFFFFFF,
	0x01FFFFFFFFFFFF,
	0x00FFFFFFFFFFFFFF,
}

@(rodata)
VINT_SINT_BIAS := [9]i64{
	0,
	63,
	8191,
	1048575,
	134217727,
	17179869183,
	2199023255551,
	281474976710655,
	36028797018963967,
}

// Decodes EBML Element ID (keeps leading VINT marker bit).
// Returns (id, byte_len, status): status=1 ok, 0 need more bytes, -1 invalid
decode_vint_id :: proc "contextless" (buf: []u8) -> (u64, int, int) {
	if len(buf) == 0 do return 0, 0, 0
	b0 := buf[0]
	n := int(VINT_LEN_LUT[b0])
	if n == 0 || n > 4 do return 0, 0, -1
	if len(buf) < n do return 0, 0, 0
	val := u64(b0)
	for i := 1; i < n; i += 1 {
		val = (val << 8) | u64(buf[i])
	}
	return val, n, 1
}

// Decodes EBML VINT Data Size (strips leading marker bit and detects unknown-size all-ones).
decode_vint_size :: proc "contextless" (buf: []u8) -> (u64, int, bool, int) {
	if len(buf) == 0 do return 0, 0, false, 0
	b0 := buf[0]
	n := int(VINT_LEN_LUT[b0])
	if n == 0 || n > 8 do return 0, 0, false, -1
	if len(buf) < n do return 0, 0, false, 0
	val := u64(b0 & VINT_MASK_LUT[n])
	for i := 1; i < n; i += 1 {
		val = (val << 8) | u64(buf[i])
	}
	unknown := val == VINT_UNKNOWN_SENTINEL[n]
	return val, n, unknown, 1
}

decode_vint_signed :: proc "contextless" (buf: []u8) -> (i64, int, int) {
	uval, n, _, st := decode_vint_size(buf)
	if st != 1 do return 0, n, st
	return i64(uval) - VINT_SINT_BIAS[n], n, 1
}

read_be_uint :: proc "contextless" (buf: []u8) -> u64 {
	val: u64 = 0
	for i := 0; i < len(buf); i += 1 {
		val = (val << 8) | u64(buf[i])
	}
	return val
}

read_be_i16 :: proc "contextless" (buf: []u8) -> i16 {
	u := (u16(buf[0]) << 8) | u16(buf[1])
	return i16(u)
}

read_be_f64 :: proc "contextless" (buf: []u8) -> f64 {
	if len(buf) == 4 {
		bits := u32(read_be_uint(buf))
		f := transmute(f32)bits
		return f64(f)
	}
	if len(buf) == 8 {
		bits := read_be_uint(buf)
		return transmute(f64)bits
	}
	return 0.0
}
