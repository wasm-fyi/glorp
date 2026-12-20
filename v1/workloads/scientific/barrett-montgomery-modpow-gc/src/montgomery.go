package main

import "math/bits"

const (
	Limbs2048 = 64
	Limbs4096 = 128
)

// Big2048 stores a 2048-bit unsigned integer in 64 little-endian 32-bit limbs.
type Big2048 [Limbs2048]uint32

func Cmp2048(a, b *Big2048) int {
	for i := Limbs2048 - 1; i >= 0; i-- {
		if a[i] < b[i] {
			return -1
		}
		if a[i] > b[i] {
			return 1
		}
	}
	return 0
}

func Equal2048(a, b *Big2048) bool {
	return Cmp2048(a, b) == 0
}

func IsZero2048(a *Big2048) bool {
	for i := 0; i < Limbs2048; i++ {
		if a[i] != 0 {
			return false
		}
	}
	return true
}

func Sub2048(res, a, b *Big2048) uint32 {
	var borrow uint64
	for i := 0; i < Limbs2048; i++ {
		diff := uint64(a[i]) - uint64(b[i]) - borrow
		res[i] = uint32(diff)
		borrow = (diff >> 63) & 1
	}
	return uint32(borrow)
}

func AddMod2048(res, a, b, n *Big2048) {
	var carry uint64
	for i := 0; i < Limbs2048; i++ {
		s := uint64(a[i]) + uint64(b[i]) + carry
		res[i] = uint32(s)
		carry = s >> 32
	}
	if carry != 0 || Cmp2048(res, n) >= 0 {
		Sub2048(res, res, n)
	}
}

func BitLen2048(a *Big2048) int {
	for i := Limbs2048 - 1; i >= 0; i-- {
		if a[i] != 0 {
			return i*32 + bits.Len32(a[i])
		}
	}
	return 0
}

func BitAt2048(a *Big2048, idx int) uint32 {
	return (a[idx>>5] >> uint(idx&31)) & 1
}

// ComputeN0Inv computes -N[0]^(-1) mod 2^32 using Hensel lifting.
func ComputeN0Inv(n0 uint32) uint32 {
	inv := uint32(1)
	for i := 0; i < 5; i++ {
		inv *= 2 - n0*inv
	}
	return ^inv + 1
}

// MontCtx holds Montgomery domain parameters and sliding-window precomputation table.
type MontCtx struct {
	n     Big2048
	r2    Big2048
	n0inv uint32
	// Sliding-window odd powers g^1, g^3, ..., g^15 in Montgomery form
	win [8]Big2048
	t   [Limbs2048 + 2]uint32
}

// ComputeR2 computes R^2 mod N where R = 2^2048 via modular doubling.
func (ctx *MontCtx) Init(n *Big2048) {
	ctx.n = *n
	ctx.n0inv = ComputeN0Inv(n[0])

	// Start with x = 2^2048 mod N = (2^2048 - N) since N has bit 2047 set or <= 2^2048
	// More generally: start with x = 1, double 4096 times mod N (100% general for any odd N).
	var x Big2048
	x[0] = 1
	if Cmp2048(&x, n) >= 0 {
		Sub2048(&x, &x, n)
	}
	for b := 0; b < 4096; b++ {
		AddMod2048(&x, &x, &x, n)
	}
	ctx.r2 = x
}

// MontMulCIOS computes res = (a * b * R^(-1)) mod N using Coarsely Integrated Operand Scanning.
func (ctx *MontCtx) MontMulCIOS(res, a, b *Big2048) {
	for i := 0; i < Limbs2048+2; i++ {
		ctx.t[i] = 0
	}

	for i := 0; i < Limbs2048; i++ {
		ai := uint64(a[i])
		var carry uint64
		for j := 0; j < Limbs2048; j++ {
			sum := uint64(ctx.t[j]) + ai*uint64(b[j]) + carry
			ctx.t[j] = uint32(sum)
			carry = sum >> 32
		}
		sum := uint64(ctx.t[Limbs2048]) + carry
		ctx.t[Limbs2048] = uint32(sum)
		ctx.t[Limbs2048+1] = uint32(sum >> 32)

		m := uint64(ctx.t[0] * ctx.n0inv)
		sum = uint64(ctx.t[0]) + m*uint64(ctx.n[0])
		carry = sum >> 32
		for j := 1; j < Limbs2048; j++ {
			sum = uint64(ctx.t[j]) + m*uint64(ctx.n[j]) + carry
			ctx.t[j-1] = uint32(sum)
			carry = sum >> 32
		}
		sum = uint64(ctx.t[Limbs2048]) + carry
		ctx.t[Limbs2048-1] = uint32(sum)
		ctx.t[Limbs2048] = ctx.t[Limbs2048+1] + uint32(sum>>32)
		ctx.t[Limbs2048+1] = 0
	}

	var out Big2048
	for i := 0; i < Limbs2048; i++ {
		out[i] = ctx.t[i]
	}
	if ctx.t[Limbs2048] != 0 || Cmp2048(&out, &ctx.n) >= 0 {
		Sub2048(&out, &out, &ctx.n)
	}
	*res = out
}

// ModPowSlidingWindow computes res = base^exp mod N using a 4-bit sliding window over CIOS Montgomery.
func (ctx *MontCtx) ModPowSlidingWindow(res, base, exp *Big2048) {
	if IsZero2048(exp) {
		var one Big2048
		one[0] = 1
		if Cmp2048(&one, &ctx.n) >= 0 {
			Sub2048(&one, &one, &ctx.n)
		}
		*res = one
		return
	}

	var baseMod Big2048
	baseMod = *base
	for Cmp2048(&baseMod, &ctx.n) >= 0 {
		Sub2048(&baseMod, &baseMod, &ctx.n)
	}

	// Convert base -> base_mont = base * R mod N
	var g1, g2 Big2048
	ctx.MontMulCIOS(&g1, &baseMod, &ctx.r2)
	ctx.MontMulCIOS(&g2, &g1, &g1)

	// Precompute odd powers g^1, g^3, ..., g^15 in Montgomery domain
	ctx.win[0] = g1
	for k := 1; k < 8; k++ {
		ctx.MontMulCIOS(&ctx.win[k], &ctx.win[k-1], &g2)
	}

	// acc = 1 in Montgomery domain = R mod N
	var acc, one Big2048
	one[0] = 1
	ctx.MontMulCIOS(&acc, &one, &ctx.r2)

	bit := BitLen2048(exp) - 1
	const winSize = 4

	for bit >= 0 {
		if BitAt2048(exp, bit) == 0 {
			ctx.MontMulCIOS(&acc, &acc, &acc)
			bit--
			continue
		}
		// Form maximal sliding window ending on an odd bit, length <= 4
		low := bit - winSize + 1
		if low < 0 {
			low = 0
		}
		for BitAt2048(exp, low) == 0 {
			low++
		}
		val := uint32(0)
		for b := bit; b >= low; b-- {
			ctx.MontMulCIOS(&acc, &acc, &acc)
			val = (val << 1) | BitAt2048(exp, b)
		}
		ctx.MontMulCIOS(&acc, &acc, &ctx.win[(val-1)>>1])
		bit = low - 1
	}

	// Convert back out of Montgomery domain: res = acc * 1 * R^(-1) mod N
	ctx.MontMulCIOS(res, &acc, &one)
}
