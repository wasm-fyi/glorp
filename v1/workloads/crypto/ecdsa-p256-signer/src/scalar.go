package main

// Scalar represents an 8-limb little-endian integer modulo the NIST P-256 group order n.
type Scalar [8]uint32

// NIST P-256 group order n
var nLimbs = Scalar{
	0xfc632551, 0xf3b9cac2, 0xa7179e84, 0xbce6faad,
	0xffffffff, 0xffffffff, 0x00000000, 0xffffffff,
}

// n - 2 for Fermat inversion mod n
var nMinus2 = Scalar{
	0xfc63254f, 0xf3b9cac2, 0xa7179e84, 0xbce6faad,
	0xffffffff, 0xffffffff, 0x00000000, 0xffffffff,
}

// -n^(-1) mod 2^32
const nN0Inv uint32 = 0xee00bc4f

// R mod n (1 in Montgomery domain mod n)
var nOneMont = Scalar{
	0x039cdaaf, 0x0c46353d, 0x58e8617b, 0x43190552,
	0x00000000, 0x00000000, 0xffffffff, 0x00000000,
}

// R^2 mod n
var nR2 = Scalar{
	0xbe79eea2, 0x83244c95, 0x49bd6fa6, 0x4699799c,
	0x2b6bec59, 0x2845b239, 0xf3d95620, 0x66e12d94,
}

func scSelect(a, b Scalar, mask uint32) Scalar {
	var out Scalar
	nmask := ^mask
	for i := 0; i < 8; i++ {
		out[i] = (a[i] & mask) | (b[i] & nmask)
	}
	return out
}

func scIsZero(a Scalar) uint32 {
	acc := a[0] | a[1] | a[2] | a[3] | a[4] | a[5] | a[6] | a[7]
	return ctEqZero32(acc)
}

// Returns true iff a < n (strictly less than group order).
func scLessThanN(a Scalar) bool {
	var borrow uint64
	for i := 0; i < 8; i++ {
		v := uint64(a[i]) - uint64(nLimbs[i]) - borrow
		borrow = (v >> 63) & 1
	}
	return borrow == 1
}

// Returns true iff 1 <= a < n.
func scIsValid(a Scalar) bool {
	return scIsZero(a) == 0 && scLessThanN(a)
}

// Reduce a 256-bit integer modulo n (at most one subtraction since 2^256 < 2*n).
func scReduceOnce(a Scalar) Scalar {
	var d Scalar
	var borrow uint64
	for i := 0; i < 8; i++ {
		v := uint64(a[i]) - uint64(nLimbs[i]) - borrow
		d[i] = uint32(v)
		borrow = (v >> 63) & 1
	}
	mask := uint32(0) - uint32(1-borrow)
	return scSelect(d, a, mask)
}

func scAdd(a, b Scalar) Scalar {
	var s, d Scalar
	var carry uint64
	for i := 0; i < 8; i++ {
		v := uint64(a[i]) + uint64(b[i]) + carry
		s[i] = uint32(v)
		carry = v >> 32
	}
	var borrow uint64
	for i := 0; i < 8; i++ {
		v := uint64(s[i]) - uint64(nLimbs[i]) - borrow
		d[i] = uint32(v)
		borrow = (v >> 63) & 1
	}
	useReduced := uint32(0) - uint32((carry|(1-borrow))&1)
	return scSelect(d, s, useReduced)
}

// Constant-time CIOS Montgomery multiplication mod n
func scMontMul(a, b Scalar) Scalar {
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

		m := uint64(t[0] * nN0Inv)
		prod0 := uint64(t[0]) + m*uint64(nLimbs[0])
		carry = prod0 >> 32
		for j := 1; j < 8; j++ {
			prod := uint64(t[j]) + m*uint64(nLimbs[j]) + carry
			t[j-1] = uint32(prod)
			carry = prod >> 32
		}
		sum = uint64(t[8]) + carry
		t[7] = uint32(sum)
		t[8] = t[9] + uint32(sum>>32)
		t[9] = 0
	}

	var r, d Scalar
	for i := 0; i < 8; i++ {
		r[i] = t[i]
	}
	var borrow uint64
	for i := 0; i < 8; i++ {
		v := uint64(r[i]) - uint64(nLimbs[i]) - borrow
		d[i] = uint32(v)
		borrow = (v >> 63) & 1
	}
	useReduced := uint32(0) - uint32((uint64(t[8])|(1-borrow))&1)
	return scSelect(d, r, useReduced)
}

func scToMont(a Scalar) Scalar {
	return scMontMul(a, nR2)
}

func scFromMont(a Scalar) Scalar {
	return scMontMul(a, Scalar{1, 0, 0, 0, 0, 0, 0, 0})
}

// Standard scalar multiplication mod n on canonical (non-Montgomery) scalars
func scMul(a, b Scalar) Scalar {
	am := scToMont(a)
	bm := scToMont(b)
	return scFromMont(scMontMul(am, bm))
}

// Constant-time modular inversion a^(-1) mod n via Fermat's Little Theorem a^(n-2) mod n
func scInv(a Scalar) Scalar {
	base := scToMont(a)
	acc := nOneMont
	for i := 7; i >= 0; i-- {
		w := nMinus2[i]
		for bit := 31; bit >= 0; bit-- {
			acc = scMontMul(acc, acc)
			cand := scMontMul(acc, base)
			mask := uint32(0) - ((w >> uint(bit)) & 1)
			acc = scSelect(cand, acc, mask)
		}
	}
	return scFromMont(acc)
}

// Decode 32-byte big-endian integer into raw Scalar limbs (without reduction).
func scFromBytesRaw(b [32]byte) Scalar {
	var s Scalar
	for i := 0; i < 8; i++ {
		off := (7 - i) * 4
		s[i] = uint32(b[off])<<24 | uint32(b[off+1])<<16 | uint32(b[off+2])<<8 | uint32(b[off+3])
	}
	return s
}

// Decode 32-byte big-endian integer and reduce modulo n.
func scFromBytesModN(b [32]byte) Scalar {
	return scReduceOnce(scFromBytesRaw(b))
}

// Encode canonical Scalar to 32-byte big-endian representation.
func scToBytes(s Scalar) [32]byte {
	var out [32]byte
	for i := 0; i < 8; i++ {
		off := (7 - i) * 4
		w := s[i]
		out[off] = byte(w >> 24)
		out[off+1] = byte(w >> 16)
		out[off+2] = byte(w >> 8)
		out[off+3] = byte(w)
	}
	return out
}

// Extract bit `idx` (0..255) of canonical scalar s.
func scBit(s Scalar, idx int) uint32 {
	return (s[idx>>5] >> uint(idx&31)) & 1
}
