package main

// CobsEncode stuffs src into dst without any 0x00 bytes using 254-byte lookahead blocks.
// Returns the number of bytes written to dst (excluding any trailing 0x00 delimiter).
func CobsEncode(dst, src []byte) int {
	codeIdx := 0
	writeIdx := 1
	code := byte(1)

	for i := 0; i < len(src); i++ {
		b := src[i]
		if b == 0 {
			dst[codeIdx] = code
			codeIdx = writeIdx
			writeIdx++
			code = 1
		} else {
			dst[writeIdx] = b
			writeIdx++
			code++
			if code == 0xFF && i+1 < len(src) {
				dst[codeIdx] = code
				codeIdx = writeIdx
				writeIdx++
				code = 1
			}
		}
	}
	dst[codeIdx] = code
	return writeIdx
}

// CobsDecode unstuffs a zero-free COBS frame into dst.
// Rejects malformed frames containing 0x00 bytes or truncated lookahead blocks.
func CobsDecode(dst, src []byte) (int, bool) {
	if len(src) == 0 {
		return 0, false
	}
	readIdx := 0
	writeIdx := 0

	for readIdx < len(src) {
		code := src[readIdx]
		if code == 0 {
			return 0, false
		}
		readIdx++
		blockBytes := int(code) - 1
		if readIdx+blockBytes > len(src) {
			return 0, false
		}
		for i := 0; i < blockBytes; i++ {
			b := src[readIdx]
			if b == 0 {
				return 0, false
			}
			dst[writeIdx] = b
			writeIdx++
			readIdx++
		}
		if code < 0xFF && readIdx < len(src) {
			dst[writeIdx] = 0
			writeIdx++
		}
	}
	return writeIdx, true
}

// HasZeroByte checks whether a COBS-encoded body contains any forbidden 0x00 byte.
func HasZeroByte(buf []byte) bool {
	for i := 0; i < len(buf); i++ {
		if buf[i] == 0 {
			return true
		}
	}
	return false
}
