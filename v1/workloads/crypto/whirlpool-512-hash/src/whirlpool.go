package main

type Whirlpool struct {
	hash     [8]uint64
	buf      [64]byte
	bufLen   int
	totalLen uint64
}

func (w *Whirlpool) Reset() {
	for i := 0; i < 8; i++ {
		w.hash[i] = 0
	}
	w.bufLen = 0
	w.totalLen = 0
}

func readBe64(b []byte) uint64 {
	return (uint64(b[0]) << 56) |
		(uint64(b[1]) << 48) |
		(uint64(b[2]) << 40) |
		(uint64(b[3]) << 32) |
		(uint64(b[4]) << 24) |
		(uint64(b[5]) << 16) |
		(uint64(b[6]) << 8) |
		uint64(b[7])
}

func writeBe64(dst []byte, v uint64) {
	dst[0] = byte(v >> 56)
	dst[1] = byte(v >> 48)
	dst[2] = byte(v >> 40)
	dst[3] = byte(v >> 32)
	dst[4] = byte(v >> 24)
	dst[5] = byte(v >> 16)
	dst[6] = byte(v >> 8)
	dst[7] = byte(v)
}

func (w *Whirlpool) compress(blk []byte) {
	var block [8]uint64
	var k [8]uint64
	var state [8]uint64
	var l [8]uint64

	for i := 0; i < 8; i++ {
		block[i] = readBe64(blk[8*i : 8*i+8])
		k[i] = w.hash[i]
		state[i] = block[i] ^ k[i]
	}

	for r := 1; r <= 10; r++ {
		for i := 0; i < 8; i++ {
			l[i] = cTab[0][byte(k[i]>>56)] ^
				cTab[1][byte(k[(i-1)&7]>>48)] ^
				cTab[2][byte(k[(i-2)&7]>>40)] ^
				cTab[3][byte(k[(i-3)&7]>>32)] ^
				cTab[4][byte(k[(i-4)&7]>>24)] ^
				cTab[5][byte(k[(i-5)&7]>>16)] ^
				cTab[6][byte(k[(i-6)&7]>>8)] ^
				cTab[7][byte(k[(i-7)&7])]
		}
		l[0] ^= rc[r]
		k = l

		var next [8]uint64
		for i := 0; i < 8; i++ {
			next[i] = cTab[0][byte(state[i]>>56)] ^
				cTab[1][byte(state[(i-1)&7]>>48)] ^
				cTab[2][byte(state[(i-2)&7]>>40)] ^
				cTab[3][byte(state[(i-3)&7]>>32)] ^
				cTab[4][byte(state[(i-4)&7]>>24)] ^
				cTab[5][byte(state[(i-5)&7]>>16)] ^
				cTab[6][byte(state[(i-6)&7]>>8)] ^
				cTab[7][byte(state[(i-7)&7])] ^
				k[i]
		}
		state = next
	}

	for i := 0; i < 8; i++ {
		w.hash[i] ^= state[i] ^ block[i]
	}
}

func (w *Whirlpool) Write(data []byte) {
	w.totalLen += uint64(len(data))
	pos := 0

	if w.bufLen > 0 {
		need := 64 - w.bufLen
		if len(data) < need {
			copy(w.buf[w.bufLen:], data)
			w.bufLen += len(data)
			return
		}
		copy(w.buf[w.bufLen:], data[:need])
		w.compress(w.buf[:])
		w.bufLen = 0
		pos = need
	}

	for pos+64 <= len(data) {
		w.compress(data[pos : pos+64])
		pos += 64
	}

	if pos < len(data) {
		rem := len(data) - pos
		copy(w.buf[:rem], data[pos:])
		w.bufLen = rem
	}
}

func (w *Whirlpool) Sum(out *[64]byte) {
	bitLen := w.totalLen * 8
	w.buf[w.bufLen] = 0x80
	w.bufLen++

	if w.bufLen > 32 {
		for i := w.bufLen; i < 64; i++ {
			w.buf[i] = 0
		}
		w.compress(w.buf[:])
		w.bufLen = 0
	}
	for i := w.bufLen; i < 56; i++ {
		w.buf[i] = 0
	}
	writeBe64(w.buf[56:64], bitLen)
	w.compress(w.buf[:])

	for i := 0; i < 8; i++ {
		writeBe64(out[8*i:8*i+8], w.hash[i])
	}
}

func whirlpoolHash(data []byte, out *[64]byte) {
	var w Whirlpool
	w.Reset()
	w.Write(data)
	w.Sum(out)
}

func hmacWhirlpool(key []byte, data []byte, out *[64]byte) {
	var kBlk [64]byte
	if len(key) > 64 {
		whirlpoolHash(key, &kBlk)
	} else {
		copy(kBlk[:], key)
	}

	var ipad [64]byte
	var opad [64]byte
	for i := 0; i < 64; i++ {
		ipad[i] = kBlk[i] ^ 0x36
		opad[i] = kBlk[i] ^ 0x5c
	}

	var inner [64]byte
	var w Whirlpool
	w.Reset()
	w.Write(ipad[:])
	w.Write(data)
	w.Sum(&inner)

	w.Reset()
	w.Write(opad[:])
	w.Write(inner[:])
	w.Sum(out)
}
