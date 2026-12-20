package main

// BarrettCtx implements 2048-bit Barrett reduction over 4096-bit products.
// mu = floor(B^(2k) / N), where B = 2^32 and k = 64.
type BarrettCtx struct {
	n   Big2048
	mu  [Limbs2048 + 1]uint32
	rem [Limbs4096 + 2]uint32
	tmp [Limbs4096 + 2]uint32
	win [16]Big2048
}

func Mul2048Full(prod *[Limbs4096]uint32, a, b *Big2048) {
	for i := 0; i < Limbs4096; i++ {
		prod[i] = 0
	}
	for i := 0; i < Limbs2048; i++ {
		ai := uint64(a[i])
		var carry uint64
		for j := 0; j < Limbs2048; j++ {
			sum := uint64(prod[i+j]) + ai*uint64(b[j]) + carry
			prod[i+j] = uint32(sum)
			carry = sum >> 32
		}
		prod[i+Limbs2048] = uint32(carry)
	}
}

func geSlices(a []uint32, b []uint32) bool {
	maxLen := len(a)
	if len(b) > maxLen {
		maxLen = len(b)
	}
	for i := maxLen - 1; i >= 0; i-- {
		var av, bv uint32
		if i < len(a) {
			av = a[i]
		}
		if i < len(b) {
			bv = b[i]
		}
		if av != bv {
			return av > bv
		}
	}
	return true
}

func subInPlace(a []uint32, b []uint32) {
	var borrow uint64
	for i := 0; i < len(a); i++ {
		var bv uint64
		if i < len(b) {
			bv = uint64(b[i])
		}
		diff := uint64(a[i]) - bv - borrow
		a[i] = uint32(diff)
		borrow = (diff >> 63) & 1
	}
}

// Init computes mu = floor(2^4096 / N) via exact bit-by-bit restoring division.
func (bc *BarrettCtx) Init(n *Big2048) {
	bc.n = *n
	for i := 0; i < Limbs2048+1; i++ {
		bc.mu[i] = 0
	}
	for i := 0; i < Limbs4096+2; i++ {
		bc.rem[i] = 0
	}

	// Shift dividend bit 4096 down to 0 into remainder; 4097 iterations
	for bit := 4096; bit >= 0; bit-- {
		// rem <<= 1
		var carry uint32
		for i := 0; i <= Limbs2048; i++ {
			next := bc.rem[i] >> 31
			bc.rem[i] = (bc.rem[i] << 1) | carry
			carry = next
		}
		if bit == 4096 {
			bc.rem[0] |= 1
		}
		if geSlices(bc.rem[:Limbs2048+1], bc.n[:]) {
			subInPlace(bc.rem[:Limbs2048+1], bc.n[:])
			bc.mu[bit>>5] |= uint32(1) << uint(bit&31)
		}
	}
}

// Reduce computes res = x mod N for 4096-bit x < N^2 using Barrett reduction.
func (bc *BarrettCtx) Reduce(res *Big2048, x *[Limbs4096]uint32) {
	const k = Limbs2048 // 64 limbs

	// q1 = x >> 32*(k-1) -> limbs x[63..127] (65 limbs)
	// q2 = q1 * mu (65 limbs * 65 limbs = 130 limbs), we only need q3 = q2 >> 32*(k+1) = q2[65..]
	for i := 0; i < Limbs4096+2; i++ {
		bc.tmp[i] = 0
	}
	for i := 0; i < k+1; i++ {
		q1i := uint64(x[(k-1)+i])
		if q1i == 0 {
			continue
		}
		var carry uint64
		for j := 0; j < k+1; j++ {
			sum := uint64(bc.tmp[i+j]) + q1i*uint64(bc.mu[j]) + carry
			bc.tmp[i+j] = uint32(sum)
			carry = sum >> 32
		}
		bc.tmp[i+k+1] += uint32(carry)
	}

	// q3 lives in bc.tmp[k+1 .. 2*k+1] (up to k+1 = 65 limbs)
	// r2 = (q3 * N) mod B^(k+1) -> we only compute limbs 0..k!
	for i := 0; i < k+1; i++ {
		bc.rem[i] = 0
	}
	for i := 0; i < k+1; i++ {
		q3i := uint64(bc.tmp[(k+1)+i])
		if q3i == 0 {
			continue
		}
		var carry uint64
		for j := 0; j < k && i+j < k+1; j++ {
			sum := uint64(bc.rem[i+j]) + q3i*uint64(bc.n[j]) + carry
			bc.rem[i+j] = uint32(sum)
			carry = sum >> 32
		}
		if i == 0 {
			bc.rem[k] += uint32(carry)
		}
	}

	// r = (x mod B^(k+1)) - r2 mod B^(k+1)
	var borrow uint64
	for i := 0; i < k+1; i++ {
		diff := uint64(x[i]) - uint64(bc.rem[i]) - borrow
		bc.rem[i] = uint32(diff)
		borrow = (diff >> 63) & 1
	}

	for geSlices(bc.rem[:k+1], bc.n[:]) {
		subInPlace(bc.rem[:k+1], bc.n[:])
	}
	for i := 0; i < k; i++ {
		res[i] = bc.rem[i]
	}
}

func (bc *BarrettCtx) MulMod(res, a, b *Big2048) {
	var prod [Limbs4096]uint32
	Mul2048Full(&prod, a, b)
	bc.Reduce(res, &prod)
}

// ModPowWindow computes res = base^exp mod N via 4-bit fixed-window Barrett modexp.
func (bc *BarrettCtx) ModPowWindow(res, base, exp *Big2048) {
	var baseMod Big2048
	baseMod = *base
	for Cmp2048(&baseMod, &bc.n) >= 0 {
		Sub2048(&baseMod, &baseMod, &bc.n)
	}

	// Precompute g^0 .. g^15
	var one Big2048
	one[0] = 1
	bc.win[0] = one
	bc.win[1] = baseMod
	for k := 2; k < 16; k++ {
		bc.MulMod(&bc.win[k], &bc.win[k-1], &baseMod)
	}

	acc := one
	bitLen := BitLen2048(exp)
	if bitLen == 0 {
		*res = one
		return
	}

	topNibble := (bitLen - 1) >> 2
	for nib := topNibble; nib >= 0; nib-- {
		if nib != topNibble {
			for s := 0; s < 4; s++ {
				bc.MulMod(&acc, &acc, &acc)
			}
		}
		shift := uint((nib & 7) * 4)
		w := (exp[nib>>3] >> shift) & 0xF
		if w != 0 {
			bc.MulMod(&acc, &acc, &bc.win[w])
		}
	}
	*res = acc
}
