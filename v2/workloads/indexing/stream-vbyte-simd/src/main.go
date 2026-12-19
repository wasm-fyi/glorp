package main

/*
#include <wasm_simd128.h>

__attribute__((target("simd128")))
static inline void streamvbyte_decode4_simd(const uint8_t *data, const uint8_t *mask16, uint32_t *dst4) {
    v128_t vdata = wasm_v128_load(data);
    v128_t vmask = wasm_v128_load(mask16);
    v128_t vdec  = wasm_i8x16_swizzle(vdata, vmask);
    wasm_v128_store(dst4, vdec);
}

__attribute__((target("simd128")))
static inline uint32_t streamvbyte_d1_prefix_simd(uint32_t *dst4, uint32_t prev) {
    v128_t x = wasm_v128_load(dst4);
    v128_t z = wasm_i32x4_const(0, 0, 0, 0);
    // Partial prefix sum across 4 i32 lanes: [a, a+b, c, c+d]
    v128_t s1 = wasm_i32x4_add(x, wasm_i8x16_shuffle(z, x, 0,1,2,3, 16,17,18,19, 0,1,2,3, 24,25,26,27));
    // Add lane1 (a+b) to lanes 2 and 3 -> [a, a+b, a+b+c, a+b+c+d]
    v128_t s2 = wasm_i32x4_add(s1, wasm_i8x16_shuffle(z, s1, 0,1,2,3, 0,1,2,3, 20,21,22,23, 20,21,22,23));
    v128_t carry = wasm_i32x4_splat(prev);
    v128_t out = wasm_i32x4_add(s2, carry);
    wasm_v128_store(dst4, out);
    return (uint32_t)wasm_i32x4_extract_lane(out, 3);
}
*/
import "C"
import (
	"encoding/binary"
	"unsafe"
)

func fnvMix64Byte(h uint64, b byte) uint64 {
	h ^= uint64(b)
	return h * 1099511628211
}

func fnvMix64Bytes(h uint64, data []byte) uint64 {
	for _, b := range data {
		h ^= uint64(b)
		h *= 1099511628211
	}
	return h
}

const numInts = 4096

var (
	// 16-entry 2-integer pshufb/swizzle LUT (8 bytes per 4-bit nibble) + length table.
	pairLUT    [16][8]byte
	pairLen    [16]uint8
	// Full 256-entry 4-integer swizzle table composed from pairLUT.
	swizzleLUT [256][16]byte
	groupLen   [256]uint8
	lutReady   bool

	inputInts   [numInts]uint32
	ctrlBuf     [numInts/4 + 4]byte
	dataBuf     [numInts*4 + 32]byte
	decodedSimd [numInts]uint32
	decodedRef  [numInts]uint32
)

func initLUT() {
	if lutReady {
		return
	}
	for nib := 0; nib < 16; nib++ {
		w0 := (nib & 3) + 1
		w1 := ((nib >> 2) & 3) + 1
		for b := 0; b < 4; b++ {
			if b < w0 {
				pairLUT[nib][b] = byte(b)
			} else {
				pairLUT[nib][b] = 0x80
			}
			if b < w1 {
				pairLUT[nib][4+b] = byte(w0 + b)
			} else {
				pairLUT[nib][4+b] = 0x80
			}
		}
		pairLen[nib] = uint8(w0 + w1)
	}
	for tag := 0; tag < 256; tag++ {
		lo := tag & 0x0F
		hi := (tag >> 4) & 0x0F
		loLen := pairLen[lo]
		for b := 0; b < 8; b++ {
			swizzleLUT[tag][b] = pairLUT[lo][b]
			v := pairLUT[hi][b]
			if v == 0x80 {
				swizzleLUT[tag][8+b] = 0x80
			} else {
				swizzleLUT[tag][8+b] = v + loLen
			}
		}
		groupLen[tag] = loLen + pairLen[hi]
	}
	lutReady = true
}

func tagLen(v uint32) uint8 {
	if v <= 0xFF {
		return 0
	}
	if v <= 0xFFFF {
		return 1
	}
	if v <= 0xFFFFFF {
		return 2
	}
	return 3
}

func encodeStreamVByte(src []uint32, ctrl []byte, data []byte, delta bool) (ctrlLen int, dataLen int) {
	n := len(src)
	cPos := 0
	dPos := 0
	var prev uint32
	var tmp [4]byte

	for i := 0; i < n; i += 4 {
		var vals [4]uint32
		if delta {
			for k := 0; k < 4; k++ {
				cur := src[i+k]
				vals[k] = cur - prev
				prev = cur
			}
		} else {
			vals[0] = src[i]
			vals[1] = src[i+1]
			vals[2] = src[i+2]
			vals[3] = src[i+3]
		}

		t0 := tagLen(vals[0])
		t1 := tagLen(vals[1])
		t2 := tagLen(vals[2])
		t3 := tagLen(vals[3])
		ctrl[cPos] = t0 | (t1 << 2) | (t2 << 4) | (t3 << 6)
		cPos++

		for k := 0; k < 4; k++ {
			w := int((ctrl[cPos-1]>>uint(k*2))&3) + 1
			binary.LittleEndian.PutUint32(tmp[:], vals[k])
			copy(data[dPos:dPos+w], tmp[:w])
			dPos += w
		}
	}
	// Pad data stream tail with zeros for safe 16-byte SIMD loads.
	for k := 0; k < 16; k++ {
		data[dPos+k] = 0
	}
	return cPos, dPos
}

func decodeStreamVByteSIMD(ctrl []byte, data []byte, dst []uint32, count int, delta bool) int {
	cPos := 0
	dPos := 0
	var prev uint32
	for i := 0; i < count; i += 4 {
		tag := ctrl[cPos]
		cPos++
		C.streamvbyte_decode4_simd(
			(*C.uint8_t)(unsafe.Pointer(&data[dPos])),
			(*C.uint8_t)(unsafe.Pointer(&swizzleLUT[tag][0])),
			(*C.uint32_t)(unsafe.Pointer(&dst[i])),
		)
		if delta {
			prev = uint32(C.streamvbyte_d1_prefix_simd(
				(*C.uint32_t)(unsafe.Pointer(&dst[i])),
				C.uint32_t(prev),
			))
		}
		dPos += int(groupLen[tag])
	}
	return dPos
}

func decodeStreamVByteScalar(ctrl []byte, data []byte, dst []uint32, count int, delta bool) int {
	cPos := 0
	dPos := 0
	var prev uint32
	for i := 0; i < count; i += 4 {
		tag := ctrl[cPos]
		cPos++
		for k := 0; k < 4; k++ {
			w := int((tag>>uint(k*2))&3) + 1
			var v uint32
			for b := 0; b < w; b++ {
				v |= uint32(data[dPos+b]) << uint(b*8)
			}
			dPos += w
			if delta {
				prev += v
				dst[i+k] = prev
			} else {
				dst[i+k] = v
			}
		}
	}
	return dPos
}

func verifyKAT() bool {
	kat := [8]uint32{0, 42, 255, 256, 65535, 65536, 16777215, 0xCAFEBABE}
	var c [4]byte
	var d [48]byte
	var outSimd [8]uint32
	var outRef [8]uint32

	cLen, dLen := encodeStreamVByte(kat[:], c[:], d[:], false)
	if cLen != 2 {
		return false
	}
	if decodeStreamVByteSIMD(c[:], d[:], outSimd[:], 8, false) != dLen {
		return false
	}
	if decodeStreamVByteScalar(c[:], d[:], outRef[:], 8, false) != dLen {
		return false
	}
	for i := 0; i < 8; i++ {
		if outSimd[i] != kat[i] || outRef[i] != kat[i] {
			return false
		}
	}

	// Delta KAT
	katSorted := [8]uint32{10, 15, 270, 500, 70000, 70001, 2000000, 5000000}
	_, dLen2 := encodeStreamVByte(katSorted[:], c[:], d[:], true)
	if decodeStreamVByteSIMD(c[:], d[:], outSimd[:], 8, true) != dLen2 {
		return false
	}
	if decodeStreamVByteScalar(c[:], d[:], outRef[:], 8, true) != dLen2 {
		return false
	}
	for i := 0; i < 8; i++ {
		if outSimd[i] != katSorted[i] || outRef[i] != katSorted[i] {
			return false
		}
	}
	return true
}

func fillDataset(regime int) bool {
	rng := uint32(0x2468ACE1) ^ (uint32(regime) * 0x9E3779B9)
	if regime == 0 {
		// Monotone sorted posting list docIDs for Stream-VByte-D1
		doc := uint32(1)
		for i := 0; i < numInts; i++ {
			rng ^= rng << 13
			rng ^= rng >> 17
			rng ^= rng << 5
			sel := rng & 15
			if sel < 11 {
				doc += 1 + (rng >> 8) & 0x3F
			} else if sel < 15 {
				doc += 256 + ((rng >> 8) & 0x1FFF)
			} else {
				doc += 65536 + ((rng >> 8) & 0x3FFFF)
			}
			inputInts[i] = doc
		}
		return true
	}
	for i := 0; i < numInts; i++ {
		rng ^= rng << 13
		rng ^= rng >> 17
		rng ^= rng << 5
		if regime == 1 {
			switch i & 3 {
			case 0:
				inputInts[i] = rng & 0xFF
			case 1:
				inputInts[i] = 0x100 | (rng & 0xFFFF)
			case 2:
				inputInts[i] = 0x10000 | (rng & 0xFFFFFF)
			default:
				inputInts[i] = 0x1000000 | rng
			}
		} else {
			if (rng & 7) == 0 {
				inputInts[i] = 0
			} else {
				inputInts[i] = rng >> ((rng & 3) * 8)
			}
		}
	}
	return false
}

//go:export benchmark
func benchmark() uint64 {
	initLUT()
	if !verifyKAT() {
		return 0xDEAD0001
	}

	h := uint64(14695981039346656037)
	var scratch [8]byte

	for regime := 0; regime < 3; regime++ {
		delta := fillDataset(regime)
		cLen, dLen := encodeStreamVByte(inputInts[:], ctrlBuf[:], dataBuf[:], delta)
		decSimdLen := decodeStreamVByteSIMD(ctrlBuf[:], dataBuf[:], decodedSimd[:], numInts, delta)
		decRefLen := decodeStreamVByteScalar(ctrlBuf[:], dataBuf[:], decodedRef[:], numInts, delta)
		if decSimdLen != dLen || decRefLen != dLen {
			return 0xDEAD0010 + uint64(regime)
		}
		for i := 0; i < numInts; i++ {
			if decodedSimd[i] != inputInts[i] || decodedRef[i] != inputInts[i] {
				return 0xDEAD0020 + uint64(regime)
			}
		}
		binary.LittleEndian.PutUint32(scratch[:4], uint32(cLen))
		binary.LittleEndian.PutUint32(scratch[4:], uint32(dLen))
		h = fnvMix64Bytes(h, scratch[:])
		h = fnvMix64Bytes(h, ctrlBuf[:cLen])
		h = fnvMix64Bytes(h, dataBuf[:dLen])
		for i := 0; i < numInts; i += 31 {
			binary.LittleEndian.PutUint32(scratch[:4], decodedSimd[i])
			h = fnvMix64Bytes(h, scratch[:4])
		}
	}
	return h
}

func main() {}
