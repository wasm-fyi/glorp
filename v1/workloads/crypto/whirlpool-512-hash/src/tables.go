package main

var (
	sbox [256]byte
	cTab [8][256]uint64
	rc   [11]uint64
)

func gfMul(a, b byte) byte {
	var r byte
	for i := 0; i < 8; i++ {
		if (b & 1) != 0 {
			r ^= a
		}
		hi := a & 0x80
		a <<= 1
		if hi != 0 {
			a ^= 0x1D
		}
		b >>= 1
	}
	return r
}

func init() {
	eBox := [16]byte{0x1, 0xB, 0x9, 0xC, 0xD, 0x6, 0xF, 0x3, 0xE, 0x8, 0x7, 0x4, 0xA, 0x2, 0x5, 0x0}
	eInv := [16]byte{0xF, 0x0, 0xD, 0x7, 0xB, 0xE, 0x5, 0xA, 0x9, 0x2, 0xC, 0x1, 0x3, 0x4, 0x8, 0x6}
	rBox := [16]byte{0x7, 0xC, 0xB, 0xD, 0xE, 0x4, 0x9, 0xF, 0x6, 0x3, 0x8, 0xA, 0x2, 0x5, 0x1, 0x0}
	row0 := [8]byte{1, 1, 4, 1, 8, 5, 2, 9}

	for x := 0; x < 256; x++ {
		u := byte(x >> 4)
		v := byte(x & 0x0f)
		a := eBox[u]
		b := eInv[v]
		c := rBox[a^b]
		s := (eBox[a^c] << 4) | eInv[b^c]
		sbox[x] = s

		var w uint64
		for j := 0; j < 8; j++ {
			w = (w << 8) | uint64(gfMul(s, row0[j]))
		}
		cTab[0][x] = w
		for t := 1; t < 8; t++ {
			shift := uint(8 * t)
			cTab[t][x] = (w >> shift) | (w << (64 - shift))
		}
	}

	for r := 1; r <= 10; r++ {
		var w uint64
		for j := 0; j < 8; j++ {
			w = (w << 8) | uint64(sbox[8*(r-1)+j])
		}
		rc[r] = w
	}
}
