package main

// Fe represents a NIST P-256 prime field element in Montgomery form (a * R mod p)
// using 8 little-endian 32-bit limbs, where R = 2^256.
type Fe [8]uint32

// NIST P-256 prime p = 2^256 - 2^224 + 2^192 + 2^96 - 1
var pLimbs = Fe{
	0xffffffff, 0xffffffff, 0xffffffff, 0x00000000,
	0x00000000, 0x00000000, 0x00000001, 0xffffffff,
}

// 1 in Montgomery domain: R mod p
var pOne = Fe{
	0x00000001, 0x00000000, 0x00000000, 0xffffffff,
	0xffffffff, 0xffffffff, 0xfffffffe, 0x00000000,
}

// R^2 mod p for converting into Montgomery domain
var pR2 = Fe{
	0x00000003, 0x00000000, 0xffffffff, 0xfffffffb,
	0xfffffffe, 0xffffffff, 0xfffffffd, 0x00000004,
}

// Curve parameter b in Montgomery domain
var pBMont = Fe{
	0x29c4bddf, 0xd89cdf62, 0x78843090, 0xacf005cd,
	0xf7212ed6, 0xe5a220ab, 0x04874834, 0xdc30061d,
}

// Constant-time helper: returns 0xFFFFFFFF if x == 0, else 0.
func ctEqZero32(x uint32) uint32 {
	q := (x | (0 - x)) >> 31
	return q - 1
}

// Constant-time helper: returns 0xFFFFFFFF if a == b, else 0.
func ctEq32(a, b uint32) uint32 {
	return ctEqZero32(a ^ b)
}

// Constant-time conditional select: if mask == 0xFFFFFFFF return a, else b.
func feSelect(a, b Fe, mask uint32) Fe {
	var out Fe
	nmask := ^mask
	for i := 0; i < 8; i++ {
		out[i] = (a[i] & mask) | (b[i] & nmask)
	}
	return out
}

// Constant-time zero check: returns 0xFFFFFFFF if a == 0, else 0.
func feIsZero(a Fe) uint32 {
	acc := a[0] | a[1] | a[2] | a[3] | a[4] | a[5] | a[6] | a[7]
	return ctEqZero32(acc)
}

// Constant-time equality: returns 0xFFFFFFFF if a == b, else 0.
func feEqual(a, b Fe) uint32 {
	acc := (a[0] ^ b[0]) | (a[1] ^ b[1]) | (a[2] ^ b[2]) | (a[3] ^ b[3]) |
		(a[4] ^ b[4]) | (a[5] ^ b[5]) | (a[6] ^ b[6]) | (a[7] ^ b[7])
	return ctEqZero32(acc)
}

// Constant-time field addition mod p: out = (a + b) mod p
func feAdd(a, b Fe) Fe {
	var s, d Fe
	var carry uint64
	for i := 0; i < 8; i++ {
		v := uint64(a[i]) + uint64(b[i]) + carry
		s[i] = uint32(v)
		carry = v >> 32
	}
	var borrow uint64
	for i := 0; i < 8; i++ {
		v := uint64(s[i]) - uint64(pLimbs[i]) - borrow
		d[i] = uint32(v)
		borrow = (v >> 63) & 1
	}
	// Use reduced difference d if carry == 1 or borrow == 0
	useReduced := uint32(0) - uint32((carry | (1 - borrow))&1)
	return feSelect(d, s, useReduced)
}

// Constant-time field subtraction mod p: out = (a - b) mod p
func feSub(a, b Fe) Fe {
	var d, s Fe
	var borrow uint64
	for i := 0; i < 8; i++ {
		v := uint64(a[i]) - uint64(b[i]) - borrow
		d[i] = uint32(v)
		borrow = (v >> 63) & 1
	}
	var carry uint64
	for i := 0; i < 8; i++ {
		v := uint64(d[i]) + uint64(pLimbs[i]) + carry
		s[i] = uint32(v)
		carry = v >> 32
	}
	mask := uint32(0) - uint32(borrow)
	return feSelect(s, d, mask)
}

// Constant-time field doubling mod p
func feDouble(a Fe) Fe {
	return feAdd(a, a)
}

// Constant-time CIOS Montgomery multiplication mod p.
// Because -p^(-1) mod 2^32 == 1, the Montgomery factor m = t[0] directly.
func feMul(a, b Fe) Fe {
	var t [10]uint32
	for i := 0; i < 8; i++ {
		bi := uint64(b[i])
		var carry uint64
		for j := 0; j < 8; j++ {
			prod := uint64(t[j]) + uint64(a[j])*bi + carry
			t[j] = uint32(prod)
			carry = prod >> 32
		}
		sum := uint64(t[8]) + carry
		t[8] = uint32(sum)
		t[9] = uint32(sum >> 32)

		// Reduction step: m = t[0] * 1 mod 2^32
		m := uint64(t[0])
		prod0 := uint64(t[0]) + m*uint64(pLimbs[0])
		carry = prod0 >> 32
		for j := 1; j < 8; j++ {
			prod := uint64(t[j]) + m*uint64(pLimbs[j]) + carry
			t[j-1] = uint32(prod)
			carry = prod >> 32
		}
		sum = uint64(t[8]) + carry
		t[7] = uint32(sum)
		t[8] = t[9] + uint32(sum>>32)
		t[9] = 0
	}

	var r, d Fe
	for i := 0; i < 8; i++ {
		r[i] = t[i]
	}
	var borrow uint64
	for i := 0; i < 8; i++ {
		v := uint64(r[i]) - uint64(pLimbs[i]) - borrow
		d[i] = uint32(v)
		borrow = (v >> 63) & 1
	}
	useReduced := uint32(0) - uint32((uint64(t[8])|(1-borrow))&1)
	return feSelect(d, r, useReduced)
}

func feSqr(a Fe) Fe {
	return feMul(a, a)
}

func feSqrN(a Fe, n int) Fe {
	r := a
	for i := 0; i < n; i++ {
		r = feSqr(r)
	}
	return r
}

// Convert normal canonical limbs into Montgomery form: a * R mod p
func feToMont(a Fe) Fe {
	return feMul(a, pR2)
}

// Convert Montgomery form back to canonical normal limbs: a * R^-1 mod p
func feFromMont(a Fe) Fe {
	return feMul(a, Fe{1, 0, 0, 0, 0, 0, 0, 0})
}

// Constant-time Fermat field inversion a^(p-2) mod p using an optimal addition chain
// for p - 2 = 0xFFFFFFFF_00000001_00000000_00000000_00000000_FFFFFFFF_FFFFFFFF_FFFFFFFD.
func feInv(a Fe) Fe {
	f2 := feMul(feSqr(a), a)
	f4 := feMul(feSqrN(f2, 2), f2)
	f8 := feMul(feSqrN(f4, 4), f4)
	f16 := feMul(feSqrN(f8, 8), f8)
	f32 := feMul(feSqrN(f16, 16), f16)

	f24 := feMul(feSqrN(f16, 8), f8)
	f28 := feMul(feSqrN(f24, 4), f4)
	f30 := feMul(feSqrN(f28, 2), f2)

	// Bits 255..224: 0xFFFFFFFF
	r := f32
	// Bits 223..192: 0x00000001
	r = feMul(feSqrN(r, 32), a)
	// Bits 191..96: 96 zeros
	r = feSqrN(r, 96)
	// Bits 95..64: 0xFFFFFFFF
	r = feMul(feSqrN(r, 32), f32)
	// Bits 63..32: 0xFFFFFFFF
	r = feMul(feSqrN(r, 32), f32)
	// Bits 31..2: 30 ones
	r = feMul(feSqrN(r, 30), f30)
	// Bits 1..0: 0b01
	r = feMul(feSqrN(r, 2), a)
	return r
}

// Decode 32-byte big-endian canonical integer into normal limbs, then convert to Montgomery form.
func feFromBytes(b [32]byte) (Fe, bool) {
	var raw Fe
	for i := 0; i < 8; i++ {
		off := (7 - i) * 4
		raw[i] = uint32(b[off])<<24 | uint32(b[off+1])<<16 | uint32(b[off+2])<<8 | uint32(b[off+3])
	}
	// Check raw < p
	var borrow uint64
	for i := 0; i < 8; i++ {
		v := uint64(raw[i]) - uint64(pLimbs[i]) - borrow
		borrow = (v >> 63) & 1
	}
	if borrow == 0 {
		return Fe{}, false
	}
	return feToMont(raw), true
}

// Encode Montgomery field element into 32-byte big-endian canonical representation.
func feToBytes(a Fe) [32]byte {
	raw := feFromMont(a)
	var out [32]byte
	for i := 0; i < 8; i++ {
		off := (7 - i) * 4
		w := raw[i]
		out[off] = byte(w >> 24)
		out[off+1] = byte(w >> 16)
		out[off+2] = byte(w >> 8)
		out[off+3] = byte(w)
	}
	return out
}
