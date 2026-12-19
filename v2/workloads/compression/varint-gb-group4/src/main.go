package main

/*
#include <wasm_simd128.h>

__attribute__((target("simd128")))
static inline void varint_gb_decode_group_simd(const uint8_t *payload, const uint8_t *mask16, uint32_t *dst4) {
    v128_t data = wasm_v128_load(payload);
    v128_t mask = wasm_v128_load(mask16);
    v128_t decoded = wasm_i8x16_swizzle(data, mask);
    wasm_v128_store(dst4, decoded);
}
*/
import "C"
import (
	"encoding/binary"
	"hash/fnv"
	"unsafe"
)

const numInts = 4096

var (
	swizzleTable [256][16]byte
	groupLen     [256]uint8
	tableReady   bool

	inputInts  [numInts]uint32
	encodedBuf [numInts*5 + 32]byte
	decodedSimd [numInts]uint32
	decodedRef  [numInts]uint32
)

func initTables() {
	if tableReady {
		return
	}
	for tag := 0; tag < 256; tag++ {
		off := 0
		for i := 0; i < 4; i++ {
			bLen := ((tag >> (uint(i) * 2)) & 3) + 1
			for b := 0; b < 4; b++ {
				if b < bLen {
					swizzleTable[tag][i*4+b] = byte(off + b)
				} else {
					// High bit set (0x80) instructs i8x16.swizzle to output zero in this byte lane.
					swizzleTable[tag][i*4+b] = 0x80
				}
			}
			off += bLen
		}
		groupLen[tag] = uint8(off)
	}
	tableReady = true
}

func byteWidth(v uint32) int {
	if v <= 0xFF {
		return 1
	}
	if v <= 0xFFFF {
		return 2
	}
	if v <= 0xFFFFFF {
		return 3
	}
	return 4
}

func encodeVarintGB(src []uint32, dst []byte) int {
	pos := 0
	for i := 0; i < len(src); i += 4 {
		v0, v1, v2, v3 := src[i], src[i+1], src[i+2], src[i+3]
		w0 := byteWidth(v0)
		w1 := byteWidth(v1)
		w2 := byteWidth(v2)
		w3 := byteWidth(v3)
		tag := byte((w0 - 1) | ((w1 - 1) << 2) | ((w2 - 1) << 4) | ((w3 - 1) << 6))
		dst[pos] = tag
		pos++

		var tmp [4]byte
		binary.LittleEndian.PutUint32(tmp[:], v0)
		copy(dst[pos:pos+w0], tmp[:w0])
		pos += w0

		binary.LittleEndian.PutUint32(tmp[:], v1)
		copy(dst[pos:pos+w1], tmp[:w1])
		pos += w1

		binary.LittleEndian.PutUint32(tmp[:], v2)
		copy(dst[pos:pos+w2], tmp[:w2])
		pos += w2

		binary.LittleEndian.PutUint32(tmp[:], v3)
		copy(dst[pos:pos+w3], tmp[:w3])
		pos += w3
	}
	// Zero-pad tail for safe 16-byte SIMD loads on the final group.
	for k := 0; k < 16; k++ {
		dst[pos+k] = 0
	}
	return pos
}

func decodeVarintGBSimd(src []byte, dst []uint32, count int) int {
	pos := 0
	for i := 0; i < count; i += 4 {
		tag := src[pos]
		pos++
		C.varint_gb_decode_group_simd(
			(*C.uint8_t)(unsafe.Pointer(&src[pos])),
			(*C.uint8_t)(unsafe.Pointer(&swizzleTable[tag][0])),
			(*C.uint32_t)(unsafe.Pointer(&dst[i])),
		)
		pos += int(groupLen[tag])
	}
	return pos
}

func decodeVarintGBScalar(src []byte, dst []uint32, count int) int {
	pos := 0
	for i := 0; i < count; i += 4 {
		tag := src[pos]
		pos++
		for lane := 0; lane < 4; lane++ {
			w := int((tag >> (uint(lane) * 2)) & 3) + 1
			var v uint32
			for b := 0; b < w; b++ {
				v |= uint32(src[pos+b]) << (uint(b) * 8)
			}
			dst[i+lane] = v
			pos += w
		}
	}
	return pos
}

func verifyKAT() bool {
	kat := [8]uint32{0, 255, 256, 65535, 65536, 16777215, 16777216, 0xDEADBEEF}
	var buf [64]byte
	var outSimd [8]uint32
	var outScalar [8]uint32
	nBytes := encodeVarintGB(kat[:], buf[:])
	rSimd := decodeVarintGBSimd(buf[:], outSimd[:], 8)
	rScalar := decodeVarintGBScalar(buf[:], outScalar[:], 8)
	if rSimd != nBytes || rScalar != nBytes {
		return false
	}
	for i := 0; i < 8; i++ {
		if outSimd[i] != kat[i] || outScalar[i] != kat[i] {
			return false
		}
	}
	return true
}

func fillDataset(regime int) {
	rng := uint32(0x13579BDF) ^ (uint32(regime) * 0x9E3779B9)
	for i := 0; i < numInts; i++ {
		rng ^= rng << 13
		rng ^= rng >> 17
		rng ^= rng << 5
		switch regime {
		case 0:
			// Inverted-index docID gaps: skewed 1-byte and 2-byte deltas with occasional large jumps
			sel := rng & 15
			if sel < 10 {
				inputInts[i] = (rng >> 8) & 0x7F
			} else if sel < 14 {
				inputInts[i] = 256 + ((rng >> 8) & 0x3FFF)
			} else {
				inputInts[i] = 65536 + ((rng >> 4) & 0x7FFFF)
			}
		case 1:
			// Telemetry counters across all 4 byte-widths
			w := i & 3
			switch w {
			case 0:
				inputInts[i] = rng & 0xFF
			case 1:
				inputInts[i] = 0x100 | (rng & 0xFFFF)
			case 2:
				inputInts[i] = 0x10000 | (rng & 0xFFFFFF)
			default:
				inputInts[i] = 0x1000000 | rng
			}
		default:
			// Mixed hashes + sparse zeros
			if (rng & 7) == 0 {
				inputInts[i] = 0
			} else {
				inputInts[i] = rng >> ((rng & 3) * 8)
			}
		}
	}
}

//go:export benchmark
func benchmark() uint64 {
	initTables()
	if !verifyKAT() {
		return 0xDEAD0001
	}

	h := fnv.New64a()
	var scratch [8]byte

	for regime := 0; regime < 3; regime++ {
		fillDataset(regime)
		encLen := encodeVarintGB(inputInts[:], encodedBuf[:])
		decSimdLen := decodeVarintGBSimd(encodedBuf[:], decodedSimd[:], numInts)
		decRefLen := decodeVarintGBScalar(encodedBuf[:], decodedRef[:], numInts)

		if decSimdLen != encLen || decRefLen != encLen {
			return 0xDEAD0010 + uint64(regime)
		}
		for i := 0; i < numInts; i++ {
			if decodedSimd[i] != inputInts[i] || decodedRef[i] != inputInts[i] {
				return 0xDEAD0020 + uint64(regime)
			}
		}

		binary.LittleEndian.PutUint64(scratch[:], uint64(encLen))
		_, _ = h.Write(scratch[:])
		_, _ = h.Write(encodedBuf[:encLen])
		for i := 0; i < numInts; i += 17 {
			binary.LittleEndian.PutUint32(scratch[:4], decodedSimd[i])
			_, _ = h.Write(scratch[:4])
		}
	}

	return h.Sum64()
}

func main() {}
