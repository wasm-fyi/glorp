package main

import "encoding/binary"

const (
	rateSHA3_256 = 136 // (1600 - 512) / 8
	rateSHA3_512 = 72  // (1600 - 1024) / 8
	rateSHAKE128 = 168 // (1600 - 256) / 8
	rateSHAKE256 = 136 // (1600 - 512) / 8

	dsSHA3  byte = 0x06 // FIPS 202 SHA-3 domain separation + pad10*1 start
	dsSHAKE byte = 0x1f // FIPS 202 SHAKE domain separation + pad10*1 start
)

// Sponge implements a zero-allocation FIPS 202 Keccak-f[1600] sponge construction.
type Sponge struct {
	state     [25]uint64
	buf       [168]byte // max rate (SHAKE128)
	rate      int
	pos       int
	dsByte    byte
	squeezing bool
}

func (s *Sponge) Init(rate int, dsByte byte) {
	for i := range s.state {
		s.state[i] = 0
	}
	s.rate = rate
	s.pos = 0
	s.dsByte = dsByte
	s.squeezing = false
}

func (s *Sponge) xorBlock(blk []byte) {
	lanes := s.rate >> 3
	for i := 0; i < lanes; i++ {
		s.state[i] ^= binary.LittleEndian.Uint64(blk[i*8 : i*8+8])
	}
}

func (s *Sponge) squeezeBlock() {
	lanes := s.rate >> 3
	for i := 0; i < lanes; i++ {
		binary.LittleEndian.PutUint64(s.buf[i*8:i*8+8], s.state[i])
	}
}

func (s *Sponge) Absorb(data []byte) {
	if s.squeezing {
		return
	}
	n := len(data)
	off := 0

	if s.pos > 0 {
		space := s.rate - s.pos
		if n < space {
			copy(s.buf[s.pos:], data)
			s.pos += n
			return
		}
		copy(s.buf[s.pos:], data[:space])
		s.xorBlock(s.buf[:s.rate])
		keccakF1600(&s.state)
		s.pos = 0
		off = space
	}

	for off+s.rate <= n {
		s.xorBlock(data[off : off+s.rate])
		keccakF1600(&s.state)
		off += s.rate
	}

	if off < n {
		rem := n - off
		copy(s.buf[:rem], data[off:])
		s.pos = rem
	}
}

func (s *Sponge) finalizePad() {
	for i := s.pos; i < s.rate; i++ {
		s.buf[i] = 0
	}
	s.buf[s.pos] ^= s.dsByte
	s.buf[s.rate-1] ^= 0x80
	s.xorBlock(s.buf[:s.rate])
	keccakF1600(&s.state)
	s.squeezeBlock()
	s.pos = 0
	s.squeezing = true
}

func (s *Sponge) Squeeze(out []byte) {
	if !s.squeezing {
		s.finalizePad()
	}
	off := 0
	n := len(out)
	for off < n {
		if s.pos == s.rate {
			keccakF1600(&s.state)
			s.squeezeBlock()
			s.pos = 0
		}
		avail := s.rate - s.pos
		take := n - off
		if take > avail {
			take = avail
		}
		copy(out[off:off+take], s.buf[s.pos:s.pos+take])
		s.pos += take
		off += take
	}
}

func sha3_256(sp *Sponge, data []byte, out *[32]byte) {
	sp.Init(rateSHA3_256, dsSHA3)
	sp.Absorb(data)
	sp.Squeeze(out[:])
}

func sha3_512(sp *Sponge, data []byte, out *[64]byte) {
	sp.Init(rateSHA3_512, dsSHA3)
	sp.Absorb(data)
	sp.Squeeze(out[:])
}

func shake128(sp *Sponge, data []byte, out []byte) {
	sp.Init(rateSHAKE128, dsSHAKE)
	sp.Absorb(data)
	sp.Squeeze(out)
}

func shake256(sp *Sponge, data []byte, out []byte) {
	sp.Init(rateSHAKE256, dsSHAKE)
	sp.Absorb(data)
	sp.Squeeze(out)
}
