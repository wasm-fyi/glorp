package main

import (
	"math/big"
)

const (
	Limbs2048 = 64
	Bytes2048 = 256
)

// u2048 represents a 2048-bit little-endian unsigned integer in 64 x 32-bit limbs.
type u2048 [Limbs2048]uint32

type MontCtx2048 struct {
	n     u2048
	one   u2048  // R mod N (2^2048 mod N)
	r2    u2048  // R^2 mod N (2^4096 mod N)
	n0inv uint32 // -N^{-1} mod 2^32
}

func u2048FromBig(v *big.Int) u2048 {
	var out u2048
	b := v.Bytes() // big-endian
	for i := 0; i < len(b) && i < Bytes2048; i++ {
		byteVal := b[len(b)-1-i]
		out[i>>2] |= uint32(byteVal) << uint32((i&3)*8)
	}
	return out
}

func u2048ToBigBytes(a *u2048, out []byte) {
	for i := 0; i < Limbs2048; i++ {
		w := a[Limbs2048-1-i]
		out[i*4+0] = byte(w >> 24)
		out[i*4+1] = byte(w >> 16)
		out[i*4+2] = byte(w >> 8)
		out[i*4+3] = byte(w)
	}
}

func u2048FromBytesBE(in []byte) u2048 {
	var out u2048
	n := len(in)
	if n > Bytes2048 {
		n = Bytes2048
	}
	for i := 0; i < n; i++ {
		b := in[len(in)-1-i]
		out[i>>2] |= uint32(b) << uint32((i&3)*8)
	}
	return out
}

func u2048Gte(a, b *u2048) bool {
	for i := Limbs2048 - 1; i >= 0; i-- {
		if a[i] != b[i] {
			return a[i] > b[i]
		}
	}
	return true
}

func u2048Sub(a, b, out *u2048) uint32 {
	var borrow uint64
	for i := 0; i < Limbs2048; i++ {
		diff := uint64(a[i]) - uint64(b[i]) - borrow
		out[i] = uint32(diff)
		borrow = (diff >> 63) & 1
	}
	return uint32(borrow)
}

func montInit2048(ctx *MontCtx2048, modulus *big.Int) {
	ctx.n = u2048FromBig(modulus)

	// Compute -N^{-1} mod 2^32 via Hensel lifting (5 iterations)
	n0 := ctx.n[0]
	inv := uint32(1)
	for i := 0; i < 5; i++ {
		inv = inv * (2 - n0*inv)
	}
	ctx.n0inv = -inv

	// R = 2^2048 mod N, R^2 = 2^4096 mod N
	rBig := new(big.Int).Lsh(big.NewInt(1), 2048)
	rMod := new(big.Int).Mod(rBig, modulus)
	ctx.one = u2048FromBig(rMod)

	r2Big := new(big.Int).Mul(rMod, rMod)
	r2Big.Mod(r2Big, modulus)
	ctx.r2 = u2048FromBig(r2Big)
}

// CIOS Montgomery multiplication: out = a * b * R^{-1} mod N
func montMul2048(ctx *MontCtx2048, a, b, out *u2048) {
	var t [Limbs2048 + 2]uint32
	n0inv := ctx.n0inv

	for i := 0; i < Limbs2048; i++ {
		ai := uint64(a[i])
		var c uint64
		for j := 0; j < Limbs2048; j++ {
			prod := uint64(t[j]) + ai*uint64(b[j]) + c
			t[j] = uint32(prod)
			c = prod >> 32
		}
		sum := uint64(t[Limbs2048]) + c
		t[Limbs2048] = uint32(sum)
		t[Limbs2048+1] = uint32(sum >> 32)

		m := uint64(t[0] * n0inv)
		_, c = 0, (uint64(t[0])+m*uint64(ctx.n[0]))>>32
		for j := 1; j < Limbs2048; j++ {
			prod := uint64(t[j]) + m*uint64(ctx.n[j]) + c
			t[j-1] = uint32(prod)
			c = prod >> 32
		}
		sum2 := uint64(t[Limbs2048]) + c
		t[Limbs2048-1] = uint32(sum2)
		t[Limbs2048] = t[Limbs2048+1] + uint32(sum2>>32)
		t[Limbs2048+1] = 0
	}

	for i := 0; i < Limbs2048; i++ {
		out[i] = t[i]
	}
	if t[Limbs2048] != 0 || u2048Gte(out, &ctx.n) {
		u2048Sub(out, &ctx.n, out)
	}
}

// Dedicated 2048-bit Montgomery squaring exploiting symmetry of cross products
func montSqr2048(ctx *MontCtx2048, a, out *u2048) {
	var t [Limbs2048*2 + 2]uint32

	// Cross terms 2 * a[i] * a[j] for j > i
	for i := 0; i < Limbs2048; i++ {
		ai := uint64(a[i])
		var c uint64
		for j := i + 1; j < Limbs2048; j++ {
			prod := uint64(t[i+j]) + ai*uint64(a[j]) + c
			t[i+j] = uint32(prod)
			c = prod >> 32
		}
		t[i+Limbs2048] = uint32(c)
	}

	// Shift cross-sum left by 1 bit and add diagonal squares a[i]^2
	var carry uint64
	for i := 0; i < Limbs2048*2; i++ {
		v := (uint64(t[i]) << 1) | carry
		carry = uint64(t[i] >> 31)
		t[i] = uint32(v)
	}
	t[Limbs2048*2] = uint32(carry)

	var c uint64
	for i := 0; i < Limbs2048; i++ {
		ai := uint64(a[i])
		sq := ai * ai
		sum0 := uint64(t[2*i]) + uint64(uint32(sq)) + c
		t[2*i] = uint32(sum0)
		sum1 := uint64(t[2*i+1]) + (sq >> 32) + (sum0 >> 32)
		t[2*i+1] = uint32(sum1)
		c = sum1 >> 32
	}
	t[Limbs2048*2] += uint32(c)

	// Montgomery reduction
	n0inv := ctx.n0inv
	for i := 0; i < Limbs2048; i++ {
		m := uint64(t[i] * n0inv)
		c = (uint64(t[i]) + m*uint64(ctx.n[0])) >> 32
		for j := 1; j < Limbs2048; j++ {
			prod := uint64(t[i+j]) + m*uint64(ctx.n[j]) + c
			t[i+j] = uint32(prod)
			c = prod >> 32
		}
		for k := i + Limbs2048; c != 0 && k < len(t); k++ {
			sum := uint64(t[k]) + c
			t[k] = uint32(sum)
			c = sum >> 32
		}
	}

	for i := 0; i < Limbs2048; i++ {
		out[i] = t[Limbs2048+i]
	}
	if t[Limbs2048*2] != 0 || u2048Gte(out, &ctx.n) {
		u2048Sub(out, &ctx.n, out)
	}
}

func montToDomain(ctx *MontCtx2048, a, out *u2048) {
	montMul2048(ctx, a, &ctx.r2, out)
}

func montFromDomain(ctx *MontCtx2048, a, out *u2048) {
	var one u2048
	one[0] = 1
	montMul2048(ctx, a, &one, out)
}

func montPowBig(ctx *MontCtx2048, baseMont *u2048, exp *big.Int, out *u2048) {
	*out = ctx.one
	bits := exp.BitLen()
	var tmp u2048
	for i := bits - 1; i >= 0; i-- {
		montSqr2048(ctx, out, &tmp)
		*out = tmp
		if exp.Bit(i) != 0 {
			montMul2048(ctx, out, baseMont, &tmp)
			*out = tmp
		}
	}
}
