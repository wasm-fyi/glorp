package main

// #cgo CFLAGS: -O3
// #include <stddef.h>
// #include <stdint.h>
// #include "hex_simd.h"
import "C"
import "unsafe"

func HexEncodeSIMD(src []byte, dst []byte, uppercase bool) {
	if len(src) == 0 {
		return
	}
	var up C.int32_t
	if uppercase {
		up = 1
	}
	C.hex_encode_simd(
		(*C.uint8_t)(unsafe.Pointer(&src[0])),
		C.size_t(len(src)),
		(*C.uint8_t)(unsafe.Pointer(&dst[0])),
		up,
	)
}

func HexDecodeSIMD(src []byte, dst []byte) bool {
	if len(src) == 0 {
		return true
	}
	if len(src)%2 != 0 || len(dst) < len(src)/2 {
		return false
	}
	rc := C.hex_decode_simd(
		(*C.uint8_t)(unsafe.Pointer(&src[0])),
		C.size_t(len(src)),
		(*C.uint8_t)(unsafe.Pointer(&dst[0])),
	)
	return rc == 0
}
