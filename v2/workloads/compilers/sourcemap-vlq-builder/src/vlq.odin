package sourcemap

BASE64_ALPHABET :: "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789+/"

VLQ_BASE_SHIFT :: 5
VLQ_BASE       :: 1 << VLQ_BASE_SHIFT
VLQ_BASE_MASK  :: VLQ_BASE - 1
VLQ_CONTINUATION_BIT :: VLQ_BASE

// Lookup table mapping ASCII byte -> 6-bit Base64 value (-1 if invalid).
@(rodata)
BASE64_DECODE := [128]i8{
	-1, -1, -1, -1, -1, -1, -1, -1, -1, -1, -1, -1, -1, -1, -1, -1,
	-1, -1, -1, -1, -1, -1, -1, -1, -1, -1, -1, -1, -1, -1, -1, -1,
	-1, -1, -1, -1, -1, -1, -1, -1, -1, -1, -1, 62, -1, -1, -1, 63,
	52, 53, 54, 55, 56, 57, 58, 59, 60, 61, -1, -1, -1, -1, -1, -1,
	-1,  0,  1,  2,  3,  4,  5,  6,  7,  8,  9, 10, 11, 12, 13, 14,
	15, 16, 17, 18, 19, 20, 21, 22, 23, 24, 25, -1, -1, -1, -1, -1,
	-1, 26, 27, 28, 29, 30, 31, 32, 33, 34, 35, 36, 37, 38, 39, 40,
	41, 42, 43, 44, 45, 46, 47, 48, 49, 50, 51, -1, -1, -1, -1, -1,
}

encode_vlq :: proc "contextless" (value: i32, out: []u8, cursor: int) -> int {
	vlq: u32
	if value < 0 {
		vlq = (u32(-value) << 1) | 1
	} else {
		vlq = u32(value) << 1
	}

	pos := cursor
	alphabet := BASE64_ALPHABET
	for {
		digit := vlq & u32(VLQ_BASE_MASK)
		vlq >>= VLQ_BASE_SHIFT
		if vlq > 0 {
			digit |= u32(VLQ_CONTINUATION_BIT)
		}
		if pos < len(out) {
			out[pos] = alphabet[digit]
		}
		pos += 1
		if vlq == 0 {
			break
		}
	}
	return pos
}

decode_vlq :: proc "contextless" (data: []u8, cursor: int) -> (value: i32, next_pos: int, ok: bool) {
	pos := cursor
	result: u32 = 0
	shift: u32 = 0

	for pos < len(data) {
		ch := data[pos]
		pos += 1
		if ch >= 128 {
			return 0, pos, false
		}
		// Sign-extend i8 table entry to i32 (exercises Wasm sign-extension).
		digit := i32(BASE64_DECODE[ch])
		if digit < 0 {
			return 0, pos, false
		}
		udigit := u32(digit)
		continuation := (udigit & u32(VLQ_CONTINUATION_BIT)) != 0
		udigit &= u32(VLQ_BASE_MASK)
		result |= udigit << shift
		shift += VLQ_BASE_SHIFT
		if !continuation {
			is_neg := (result & 1) != 0
			shifted := i32(result >> 1)
			if is_neg {
				return -shifted, pos, true
			}
			return shifted, pos, true
		}
		if shift > 30 {
			return 0, pos, false
		}
	}
	return 0, pos, false
}

// SIMD-accelerated XOR-mix over encoded Base64-VLQ mapping buffer.
simd_hash_bytes :: proc "contextless" (data: []u8, n: int) -> u64 {
	acc := #simd[4]u32{0x9e3779b9, 0x85ebca6b, 0xc2b2ae35, 0x27d4eb2f}
	mul := #simd[4]u32{0x85ebca77, 0xc2b2ae3d, 0x27d4eb2f, 0x165667b1}
	i := 0
	for i + 16 <= n {
		w0 := u32(data[i]) | (u32(data[i+1]) << 8) | (u32(data[i+2]) << 16) | (u32(data[i+3]) << 24)
		w1 := u32(data[i+4]) | (u32(data[i+5]) << 8) | (u32(data[i+6]) << 16) | (u32(data[i+7]) << 24)
		w2 := u32(data[i+8]) | (u32(data[i+9]) << 8) | (u32(data[i+10]) << 16) | (u32(data[i+11]) << 24)
		w3 := u32(data[i+12]) | (u32(data[i+13]) << 8) | (u32(data[i+14]) << 16) | (u32(data[i+15]) << 24)
		vec := #simd[4]u32{w0, w1, w2, w3}
		acc = (acc ~ vec) * mul
		i += 16
	}
	arr := transmute([4]u32)acc
	h := (u64(arr[0]) << 32) | u64(arr[1])
	h ~= (u64(arr[2]) << 17) | u64(arr[3])
	for i < n {
		h ~= u64(data[i])
		h *= 1099511628211
		i += 1
	}
	return h
}
