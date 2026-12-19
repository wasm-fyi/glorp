package main

import "core:simd"

u32x4 :: #simd[4]u32

BLAKE3_BLOCK_LEN :: 64
BLAKE3_CHUNK_LEN :: 1024

FLAG_CHUNK_START :: u32(1 << 0)
FLAG_CHUNK_END   :: u32(1 << 1)
FLAG_PARENT      :: u32(1 << 2)
FLAG_ROOT        :: u32(1 << 3)

@(rodata)
BLAKE3_IV := [8]u32{
	0x6A09E667, 0xBB67AE85, 0x3C6EF372, 0xA54FF53A,
	0x510E527F, 0x9B05688C, 0x1F83D9AB, 0x5BE0CD19,
}

@(rodata)
MSG_PERM := [16]u8{2, 6, 3, 10, 7, 0, 4, 13, 1, 11, 12, 5, 9, 14, 15, 8}

rotr4 :: #force_inline proc "contextless" (v: u32x4, $n: u32) -> u32x4 {
	return simd.shr(v, u32x4(n)) | simd.shl(v, u32x4(32 - n))
}

load_le32 :: #force_inline proc "contextless" (p: []u8, off: int) -> u32 {
	return u32(p[off]) | (u32(p[off + 1]) << 8) | (u32(p[off + 2]) << 16) | (u32(p[off + 3]) << 24)
}

store_le32 :: #force_inline proc "contextless" (p: []u8, off: int, v: u32) {
	p[off + 0] = u8(v)
	p[off + 1] = u8(v >> 8)
	p[off + 2] = u8(v >> 16)
	p[off + 3] = u8(v >> 24)
}

// 4-row SIMD128 BLAKE3 compression function
blake3_compress :: proc "contextless" (
	cv: [8]u32,
	block_words: [16]u32,
	counter: u64,
	block_len: u32,
	flags: u32,
) -> [8]u32 {
	m := block_words

	row0 := u32x4{cv[0], cv[1], cv[2], cv[3]}
	row1 := u32x4{cv[4], cv[5], cv[6], cv[7]}
	row2 := u32x4{BLAKE3_IV[0], BLAKE3_IV[1], BLAKE3_IV[2], BLAKE3_IV[3]}
	row3 := u32x4{u32(counter), u32(counter >> 32), block_len, flags}

	for r := 0; r < 7; r += 1 {
		// Column step
		mx0 := u32x4{m[0], m[2], m[4], m[6]}
		mx1 := u32x4{m[1], m[3], m[5], m[7]}

		row0 = row0 + row1 + mx0
		row3 = rotr4(row3 ~ row0, 16)
		row2 = row2 + row3
		row1 = rotr4(row1 ~ row2, 12)
		row0 = row0 + row1 + mx1
		row3 = rotr4(row3 ~ row0, 8)
		row2 = row2 + row3
		row1 = rotr4(row1 ~ row2, 7)

		// Diagonalize rows 1, 2, 3
		row1 = simd.swizzle(row1, 1, 2, 3, 0)
		row2 = simd.swizzle(row2, 2, 3, 0, 1)
		row3 = simd.swizzle(row3, 3, 0, 1, 2)

		// Diagonal step
		my0 := u32x4{m[8], m[10], m[12], m[14]}
		my1 := u32x4{m[9], m[11], m[13], m[15]}

		row0 = row0 + row1 + my0
		row3 = rotr4(row3 ~ row0, 16)
		row2 = row2 + row3
		row1 = rotr4(row1 ~ row2, 12)
		row0 = row0 + row1 + my1
		row3 = rotr4(row3 ~ row0, 8)
		row2 = row2 + row3
		row1 = rotr4(row1 ~ row2, 7)

		// Undiagonalize rows 1, 2, 3
		row1 = simd.swizzle(row1, 3, 0, 1, 2)
		row2 = simd.swizzle(row2, 2, 3, 0, 1)
		row3 = simd.swizzle(row3, 1, 2, 3, 0)

		if r < 6 {
			var_perm: [16]u32
			for i := 0; i < 16; i += 1 {
				var_perm[i] = m[MSG_PERM[i]]
			}
			m = var_perm
		}
	}

	out0 := row0 ~ row2
	out1 := row1 ~ row3
	a0 := transmute([4]u32)out0
	a1 := transmute([4]u32)out1
	return [8]u32{a0[0], a0[1], a0[2], a0[3], a1[0], a1[1], a1[2], a1[3]}
}

blake3_compress_bytes :: proc "contextless" (
	cv: [8]u32,
	block: []u8,
	counter: u64,
	flags: u32,
) -> [8]u32 {
	var_words: [16]u32
	var_padded: [64]u8
	n := len(block)
	if n > 64 {
		n = 64
	}
	for i := 0; i < n; i += 1 {
		var_padded[i] = block[i]
	}
	for i := 0; i < 16; i += 1 {
		var_words[i] = load_le32(var_padded[:], i * 4)
	}
	return blake3_compress(cv, var_words, counter, u32(n), flags)
}

blake3_cv_to_bytes :: proc "contextless" (cv: [8]u32) -> [32]u8 {
	out: [32]u8
	for i := 0; i < 8; i += 1 {
		store_le32(out[:], i * 4, cv[i])
	}
	return out
}

// Single-chunk / up to 1024-byte BLAKE3 hash (covers 0..1024B including all 64B SMT node pairs)
blake3_hash_chunk :: proc "contextless" (input: []u8, chunk_counter: u64, is_root: bool) -> [8]u32 {
	cv := BLAKE3_IV
	n := len(input)
	if n == 0 {
		flags := FLAG_CHUNK_START | FLAG_CHUNK_END | (is_root ? FLAG_ROOT : 0)
		return blake3_compress_bytes(cv, input, chunk_counter, flags)
	}

	pos := 0
	blocks := (n + 63) / 64
	for b := 0; b < blocks; b += 1 {
		end := pos + 64
		if end > n {
			end = n
		}
		flags := u32(0)
		if b == 0 {
			flags |= FLAG_CHUNK_START
		}
		if b == blocks - 1 {
			flags |= FLAG_CHUNK_END
			if is_root {
				flags |= FLAG_ROOT
			}
		}
		cv = blake3_compress_bytes(cv, input[pos:end], chunk_counter, flags)
		pos = end
	}
	return cv
}

blake3_hash :: proc "contextless" (input: []u8) -> [32]u8 {
	n := len(input)
	if n <= BLAKE3_CHUNK_LEN {
		return blake3_cv_to_bytes(blake3_hash_chunk(input, 0, true))
	}

	stack: [16][8]u32
	stack_len := 0
	total_chunks := u64(0)
	pos := 0
	for pos < n {
		end := pos + BLAKE3_CHUNK_LEN
		if end > n {
			end = n
		}
		cv := blake3_hash_chunk(input[pos:end], total_chunks, false)
		total_chunks += 1
		pos = end

		c := total_chunks
		for (c & 1) == 0 && pos < n {
			right := cv
			left := stack[stack_len - 1]
			stack_len -= 1
			words: [16]u32
			for i := 0; i < 8; i += 1 {
				words[i] = left[i]
				words[8 + i] = right[i]
			}
			cv = blake3_compress(BLAKE3_IV, words, 0, BLAKE3_BLOCK_LEN, FLAG_PARENT)
			c >>= 1
		}
		stack[stack_len] = cv
		stack_len += 1
	}

	cv := stack[stack_len - 1]
	stack_len -= 1
	for stack_len > 0 {
		left := stack[stack_len - 1]
		stack_len -= 1
		right := cv
		words: [16]u32
		for i := 0; i < 8; i += 1 {
			words[i] = left[i]
			words[8 + i] = right[i]
		}
		flags := FLAG_PARENT | (stack_len == 0 ? FLAG_ROOT : 0)
		cv = blake3_compress(BLAKE3_IV, words, 0, BLAKE3_BLOCK_LEN, flags)
	}
	return blake3_cv_to_bytes(cv)
}

// Fast domain-separated 64-byte BLAKE3 node compression for SMT internal & leaf nodes
blake3_hash_node :: #force_inline proc "contextless" (left, right: [32]u8) -> [32]u8 {
	l := left
	r := right
	words: [16]u32
	for i := 0; i < 8; i += 1 {
		words[i] = load_le32(l[:], i * 4)
		words[8 + i] = load_le32(r[:], i * 4)
	}
	cv := blake3_compress(BLAKE3_IV, words, 0, 64, FLAG_CHUNK_START | FLAG_CHUNK_END | FLAG_ROOT)
	return blake3_cv_to_bytes(cv)
}

blake3_hash_leaf :: #force_inline proc "contextless" (key, val: [32]u8) -> [32]u8 {
	buf: [65]u8
	buf[0] = 0x4C // 'L' leaf domain separator
	for i := 0; i < 32; i += 1 {
		buf[1 + i] = key[i]
		buf[33 + i] = val[i]
	}
	return blake3_hash(buf[:])
}
