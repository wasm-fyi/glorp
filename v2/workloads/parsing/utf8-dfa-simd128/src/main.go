package main

/*
#include <wasm_simd128.h>
#include <stdint.h>

// Keiser-Lemire 3-LUT UTF-8 SIMD128 validator + codepoint counter.
// Error bit masks:
//   0x01 TOO_SHORT   (lead C0..FF not followed by cont 80..BF)
//   0x02 TOO_LONG    (ASCII 00..7F followed by cont 80..BF)
//   0x04 OVERLONG_3  (E0 followed by 80..9F)
//   0x08 SURROGATE   (ED followed by A0..BF)
//   0x10 OVERLONG_2  (C0..C1 followed by 80..BF)
//   0x20 OVERLONG_4_OR_F5 (F0 followed by 80..8F, or F5..FF followed by 80..8F)
//   0x40 TOO_LARGE   (F4..FF followed by 90..BF)
//   0x80 TWO_CONTS   (80..BF followed by 80..BF; XORed with must23)
__attribute__((target("simd128")))
static inline uint64_t validate_and_count_utf8_simd(const uint8_t *buf, uint32_t len, uint32_t *out_cp) {
    const v128_t t1 = wasm_u8x16_const(
        0x02, 0x02, 0x02, 0x02, 0x02, 0x02, 0x02, 0x02,
        0x80, 0x80, 0x80, 0x80, 0x11, 0x01, 0x0D, 0x61
    );
    const v128_t t2 = wasm_u8x16_const(
        0xB7, 0x93, 0x83, 0x83, 0xC3, 0xE3, 0xE3, 0xE3,
        0xE3, 0xE3, 0xE3, 0xE3, 0xE3, 0xEB, 0xE3, 0xE3
    );
    const v128_t t3 = wasm_u8x16_const(
        0x01, 0x01, 0x01, 0x01, 0x01, 0x01, 0x01, 0x01,
        0xB6, 0xD6, 0xDA, 0xDA, 0x01, 0x01, 0x01, 0x01
    );
    const v128_t nibble_mask = wasm_u8x16_splat(0x0F);
    const v128_t lead_thresh = wasm_i8x16_splat((int8_t)-65);
    const v128_t e0_vec = wasm_u8x16_splat(0xE0);
    const v128_t f0_vec = wasm_u8x16_splat(0xF0);
    const v128_t bit80 = wasm_u8x16_splat(0x80);

    v128_t prev_chunk = wasm_u8x16_splat(0);
    v128_t err_accum = wasm_u8x16_splat(0);
    uint32_t codepoints = 0;
    uint32_t i = 0;

    while (i + 16 <= len) {
        v128_t chunk = wasm_v128_load(buf + i);
        // Count non-continuation bytes: signed b > -65 <=> (b & 0xC0) != 0x80
        uint32_t lead_mask = (uint32_t)wasm_i8x16_bitmask(wasm_i8x16_gt(chunk, lead_thresh));
        codepoints += (uint32_t)__builtin_popcount(lead_mask);

        // ASCII fast-path when chunk has no high bits and prev_chunk ended with ASCII
        uint32_t hi_bits = (uint32_t)wasm_i8x16_bitmask(chunk);
        uint32_t prev_hi = (uint32_t)wasm_i8x16_bitmask(prev_chunk);
        if ((hi_bits == 0) && ((prev_hi >> 13) == 0)) {
            prev_chunk = chunk;
            i += 16;
            continue;
        }

        v128_t prev1 = wasm_i8x16_shuffle(prev_chunk, chunk, 15, 16, 17, 18, 19, 20, 21, 22, 23, 24, 25, 26, 27, 28, 29, 30);
        v128_t prev2 = wasm_i8x16_shuffle(prev_chunk, chunk, 14, 15, 16, 17, 18, 19, 20, 21, 22, 23, 24, 25, 26, 27, 28, 29);
        v128_t prev3 = wasm_i8x16_shuffle(prev_chunk, chunk, 13, 14, 15, 16, 17, 18, 19, 20, 21, 22, 23, 24, 25, 26, 27, 28);

        v128_t b1_hi = wasm_i8x16_swizzle(t1, wasm_v128_and(wasm_u8x16_shr(prev1, 4), nibble_mask));
        v128_t b1_lo = wasm_i8x16_swizzle(t2, wasm_v128_and(prev1, nibble_mask));
        v128_t b2_hi = wasm_i8x16_swizzle(t3, wasm_v128_and(wasm_u8x16_shr(chunk, 4), nibble_mask));

        v128_t err12 = wasm_v128_and(wasm_v128_and(b1_hi, b1_lo), b2_hi);
        v128_t must2 = wasm_u8x16_ge(prev2, e0_vec);
        v128_t must3 = wasm_u8x16_ge(prev3, f0_vec);
        v128_t must23 = wasm_v128_and(wasm_v128_or(must2, must3), bit80);

        err_accum = wasm_v128_or(err_accum, wasm_v128_xor(err12, must23));
        prev_chunk = chunk;
        i += 16;
    }

    // Check if any SIMD lane accumulated an error
    uint32_t err_any = wasm_v128_any_true(err_accum);

    // Check scalar tail + incomplete trailing sequence from last SIMD chunk
    uint8_t tail_prev1 = (i >= 16) ? buf[i - 1] : 0;
    uint8_t tail_prev2 = (i >= 16) ? buf[i - 2] : 0;
    uint8_t tail_prev3 = (i >= 16) ? buf[i - 3] : 0;

    // Scalar state recovery at tail boundary
    // Check if incomplete sequence started at end of SIMD region
    if (!err_any) {
        // Validate tail bytes with exact 1-byte transitions
        uint32_t pos = i;
        // Count how many trailing incomplete bytes remain from SIMD region
        uint32_t rem = 0;
        if (tail_prev1 >= 0xC0) rem = (tail_prev1 < 0xE0) ? 1 : ((tail_prev1 < 0xF0) ? 2 : 3);
        else if (tail_prev2 >= 0xE0) rem = (tail_prev2 < 0xF0) ? 1 : 2;
        else if (tail_prev3 >= 0xF0) rem = 1;

        // If tail starts inside a multibyte char, step back to its lead byte
        uint32_t back = 0;
        if (tail_prev1 >= 0xC0) back = 1;
        else if (tail_prev2 >= 0xE0) back = 2;
        else if (tail_prev3 >= 0xF0) back = 3;

        if (back > 0) {
            pos -= back;
            // Subtract lead byte from SIMD codepoints since scalar tail will recount it
            codepoints--;
        }

        while (pos < len) {
            uint8_t b0 = buf[pos];
            if (b0 < 0x80) {
                codepoints++;
                pos++;
            } else if (b0 >= 0xC2 && b0 <= 0xDF) {
                if (pos + 1 >= len || (buf[pos + 1] & 0xC0) != 0x80) { err_any = 1; break; }
                codepoints++;
                pos += 2;
            } else if (b0 >= 0xE0 && b0 <= 0xEF) {
                if (pos + 2 >= len) { err_any = 1; break; }
                uint8_t b1 = buf[pos + 1], b2 = buf[pos + 2];
                if ((b1 & 0xC0) != 0x80 || (b2 & 0xC0) != 0x80) { err_any = 1; break; }
                if (b0 == 0xE0 && b1 < 0xA0) { err_any = 1; break; }
                if (b0 == 0xED && b1 > 0x9F) { err_any = 1; break; }
                codepoints++;
                pos += 3;
            } else if (b0 >= 0xF0 && b0 <= 0xF4) {
                if (pos + 3 >= len) { err_any = 1; break; }
                uint8_t b1 = buf[pos + 1], b2 = buf[pos + 2], b3 = buf[pos + 3];
                if ((b1 & 0xC0) != 0x80 || (b2 & 0xC0) != 0x80 || (b3 & 0xC0) != 0x80) { err_any = 1; break; }
                if (b0 == 0xF0 && b1 < 0x90) { err_any = 1; break; }
                if (b0 == 0xF4 && b1 > 0x8F) { err_any = 1; break; }
                codepoints++;
                pos += 4;
            } else {
                err_any = 1;
                break;
            }
        }
        (void)rem;
    }

    *out_cp = codepoints;
    return err_any == 0 ? 1ULL : 0ULL;
}

__attribute__((target("simd128,nontrapping-fptoint")))
static inline int32_t sat_score_i32(float ratio) {
    v128_t v = wasm_f32x4_splat(ratio * 1000.0f);
    v128_t s = wasm_i32x4_trunc_sat_f32x4(v);
    return wasm_i32x4_extract_lane(s, 0);
}
*/
import "C"
import (
	"unicode/utf8"
	"unsafe"
)

const bufCap = 8192

var (
	gBuf [bufCap]byte
)

func mix64(h uint64, v uint64) uint64 {
	h ^= v
	h *= 0x100000001b3
	h ^= h >> 33
	h *= 0xff51afd7ed558ccd
	h ^= h >> 33
	return h
}

func validateSimd(data []byte) (bool, uint32) {
	if len(data) == 0 {
		return true, 0
	}
	var cp C.uint32_t
	ok := C.validate_and_count_utf8_simd((*C.uint8_t)(unsafe.Pointer(&data[0])), C.uint32_t(len(data)), &cp)
	return ok != 0, uint32(cp)
}

func checkParity(data []byte) (bool, uint32, bool) {
	okSimd, cpSimd := validateSimd(data)
	okStd := utf8.Valid(data)
	if okSimd != okStd {
		return false, 0, false
	}
	if okStd {
		cpStd := uint32(utf8.RuneCount(data))
		if cpSimd != cpStd {
			return false, 0, false
		}
	}
	return true, cpSimd, okSimd
}

func buildMixedUtf8Corpus(dst []byte, mode int) int {
	pos := 0
	n := len(dst)
	// Deterministic multilingual UTF-8 segments (1, 2, 3, and 4 byte runes)
	samples := [6]string{
		"GET /v2/utf8?lang=en&ok=true HTTP/1.1\n",
		"Café résumé naïve über façade £€¥\n",
		"Привет мир Древняя Русь 2026\n",
		"日本語テスト 漢字とひらがなカタカナ\n",
		"🚀🔥✨🦀⚡ WebAssembly SIMD128 🎉\n",
		"αβγδεζηθικλμνξοπρστυφχψω ∑∫∂\n",
	}
	rng := uint32(0x12345678) + uint32(mode)*uint32(0x9E3779B9)
	for pos+64 < n {
		rng ^= rng << 13
		rng ^= rng >> 17
		rng ^= rng << 5
		var s string
		if mode == 0 {
			s = samples[0] // Pure ASCII fast-path stream
		} else if mode == 1 {
			s = samples[rng%6]
		} else {
			s = samples[2+(rng%4)] // Dense multibyte stream
		}
		copy(dst[pos:], s)
		pos += len(s)
	}
	return pos
}

func runKat() uint64 {
	type katCase struct {
		tail  []byte
		raw   []byte
		valid bool
	}
	pad := []byte("0123456789abcdef")
	var scratch [32]byte

	cases := []katCase{
		{tail: nil, valid: true},
		{tail: []byte{0xC2, 0x80}, valid: true},                    // U+0080 min 2-byte
		{tail: []byte{0xDF, 0xBF}, valid: true},                    // U+07FF max 2-byte
		{tail: []byte{0xE0, 0xA0, 0x80}, valid: true},              // U+0800 min 3-byte
		{tail: []byte{0xED, 0x9F, 0xBF}, valid: true},              // U+D7FF before surrogate
		{tail: []byte{0xEE, 0x80, 0x80}, valid: true},              // U+E000 after surrogate
		{tail: []byte{0xF0, 0x90, 0x80, 0x80}, valid: true},        // U+10000 min 4-byte
		{tail: []byte{0xF4, 0x8F, 0xBF, 0xBF}, valid: true},        // U+10FFFF max valid Unicode
		{tail: []byte{0x80}, valid: false},                         // stray continuation
		{tail: []byte{0xC0, 0x80}, valid: false},                   // overlong 2-byte (C0)
		{tail: []byte{0xC1, 0xBF}, valid: false},                   // overlong 2-byte (C1)
		{tail: []byte{0xE0, 0x80, 0x80}, valid: false},             // overlong 3-byte
		{tail: []byte{0xE0, 0x9F, 0xBF}, valid: false},             // overlong 3-byte boundary
		{tail: []byte{0xED, 0xA0, 0x80}, valid: false},             // UTF-16 high surrogate U+D800
		{tail: []byte{0xED, 0xBF, 0xBF}, valid: false},             // UTF-16 low surrogate U+DFFF
		{tail: []byte{0xF0, 0x80, 0x80, 0x80}, valid: false},       // overlong 4-byte
		{tail: []byte{0xF0, 0x8F, 0xBF, 0xBF}, valid: false},       // overlong 4-byte boundary
		{tail: []byte{0xF4, 0x90, 0x80, 0x80}, valid: false},       // > U+10FFFF
		{tail: []byte{0xF5, 0x80, 0x80, 0x80}, valid: false},       // F5 lead byte
		{tail: []byte{0xFF, 0x80, 0x80, 0x80}, valid: false},       // FF byte
		{tail: []byte{0xF0, 0x90, 0x80}, valid: false},             // truncated 4-byte at EOF
		{tail: []byte{0xE2, 0x82}, valid: false},                   // truncated 3-byte at EOF
		{tail: []byte{0xF0, 0x90, 0x80, 0x80, 0x80}, valid: false}, // 4th extra continuation
		{raw: []byte("0123456789abcd\xF0\x9F\x9A\x80xy"), valid: true},
		{raw: []byte("0123456789abcde\xED\xA0\x80z"), valid: false},
		{raw: []byte("0123456789abcde\xF4\x90\x80\x80"), valid: false},
	}

	for i, tc := range cases {
		var sample []byte
		if tc.raw != nil {
			sample = tc.raw
		} else {
			copy(scratch[:], pad)
			copy(scratch[len(pad):], tc.tail)
			sample = scratch[:len(pad)+len(tc.tail)]
		}
		okParity, _, isValid := checkParity(sample)
		if !okParity || isValid != tc.valid {
			return uint64(0xDEAD0000) + uint64(i+1)
		}
	}
	return 0
}

//export benchmark
func benchmark() uint64 {
	if err := runKat(); err != 0 {
		return err
	}

	h := uint64(0xcbf29ce484222325)

	// 1. Validate 3 full-size corpora (ASCII fast-path, mixed multilingual, dense multibyte)
	for mode := 0; mode < 3; mode++ {
		n := buildMixedUtf8Corpus(gBuf[:], mode)
		okParity, cp, isValid := checkParity(gBuf[:n])
		if !okParity || !isValid {
			return uint64(0xDEAD0100) + uint64(mode)
		}
		h = mix64(h, uint64(n))
		h = mix64(h, uint64(cp))
		score := C.sat_score_i32(C.float(float32(cp) / float32(n)))
		h = mix64(h, uint64(uint32(score)))
	}

	// 2. Sweep invalid mutations across all SIMD lane alignments [0..31]
	n := buildMixedUtf8Corpus(gBuf[:512], 1)
	for pos := 0; pos < 64 && pos+4 < n; pos++ {
		saved0, saved1 := gBuf[pos], gBuf[pos+1]
		// Inject overlong / surrogate / stray continuation depending on pos % 3
		if pos%3 == 0 {
			gBuf[pos], gBuf[pos+1] = 0xC0, 0xAF
		} else if pos%3 == 1 {
			gBuf[pos], gBuf[pos+1] = 0xED, 0xA0
		} else {
			gBuf[pos], gBuf[pos+1] = 0xF5, 0x80
		}
		okParity, _, isValid := checkParity(gBuf[:n])
		if !okParity || isValid {
			return uint64(0xDEAD0200) + uint64(pos)
		}
		h = mix64(h, uint64(pos))
		gBuf[pos], gBuf[pos+1] = saved0, saved1
	}

	return h
}

func main() {}
