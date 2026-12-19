package main

func readULEB32(b []byte, pos int) (uint32, int, bool) {
	var res uint32
	var shift uint
	for i := 0; i < 5; i++ {
		if pos >= len(b) {
			return 0, pos, false
		}
		cur := b[pos]
		pos++
		res |= uint32(cur&0x7f) << shift
		if (cur & 0x80) == 0 {
			return res, pos, true
		}
		shift += 7
	}
	return 0, pos, false
}

func appendULEB32(dst []byte, v uint32) []byte {
	for {
		b := byte(v & 0x7f)
		v >>= 7
		if v != 0 {
			b |= 0x80
		}
		dst = append(dst, b)
		if v == 0 {
			break
		}
	}
	return dst
}

func readWasmNameBytes(b []byte, pos int) ([]byte, int, bool) {
	n, p, ok := readULEB32(b, pos)
	if !ok || p+int(n) > len(b) {
		return nil, pos, false
	}
	return b[p : p+int(n)], p + int(n), true
}

func appendWasmNameBytes(dst []byte, s []byte) []byte {
	dst = appendULEB32(dst, uint32(len(s)))
	dst = append(dst, s...)
	return dst
}
