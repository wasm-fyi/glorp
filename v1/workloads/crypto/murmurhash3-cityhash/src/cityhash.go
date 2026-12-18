package main

import "math/bits"

const (
	cityK0 uint64 = 0xc3a5c85c97cb3127
	cityK1 uint64 = 0xb492b66fbe98f273
	cityK2 uint64 = 0x9ae16a3b2f90404f
	cityKM uint64 = 0x9ddfea08eb382d69
)

func shiftMix(val uint64) uint64 {
	return val ^ (val >> 47)
}

func hash128to64(lo, hi uint64) uint64 {
	a := (lo ^ hi) * cityKM
	a ^= a >> 47
	b := (hi ^ a) * cityKM
	b ^= b >> 47
	b *= cityKM
	return b
}

func hashLen16Mul(u, v, mul uint64) uint64 {
	a := (u ^ v) * mul
	a ^= a >> 47
	b := (v ^ a) * mul
	b ^= b >> 47
	b *= mul
	return b
}

func hashLen0to16(s []byte) uint64 {
	n := len(s)
	if n >= 8 {
		mul := cityK2 + uint64(n)*2
		a := getLE64(s, 0) + cityK2
		b := getLE64(s, n-8)
		c := bits.RotateLeft64(b, 64-37)*mul + a
		d := (bits.RotateLeft64(a, 64-25) + b) * mul
		return hashLen16Mul(c, d, mul)
	}
	if n >= 4 {
		mul := cityK2 + uint64(n)*2
		a := uint64(getLE32(s, 0))
		return hashLen16Mul(uint64(n)+(a<<3), uint64(getLE32(s, n-4)), mul)
	}
	if n > 0 {
		a := uint32(s[0])
		b := uint32(s[n>>1])
		c := uint32(s[n-1])
		y := a + (b << 8)
		z := uint32(n) + (c << 2)
		return shiftMix(uint64(y)*cityK2^uint64(z)*cityK0) * cityK2
	}
	return cityK2
}

func hashLen17to32(s []byte) uint64 {
	n := len(s)
	mul := cityK2 + uint64(n)*2
	a := getLE64(s, 0) * cityK1
	b := getLE64(s, 8)
	c := getLE64(s, n-8) * mul
	d := getLE64(s, n-16) * cityK2
	return hashLen16Mul(
		bits.RotateLeft64(a+b, 64-43)+bits.RotateLeft64(c, 64-30)+d,
		a+bits.RotateLeft64(b+cityK2, 64-18)+c,
		mul,
	)
}

func weakHashLen32WithSeedsWords(w, x, y, z, a, b uint64) (uint64, uint64) {
	a += w
	b = bits.RotateLeft64(b+a+z, 64-21)
	c := a
	a += x
	a += y
	b += bits.RotateLeft64(a, 64-44)
	return a + z, b + c
}

func weakHashLen32WithSeeds(s []byte, off int, a, b uint64) (uint64, uint64) {
	return weakHashLen32WithSeedsWords(
		getLE64(s, off),
		getLE64(s, off+8),
		getLE64(s, off+16),
		getLE64(s, off+24),
		a,
		b,
	)
}

func hashLen33to64(s []byte) uint64 {
	n := len(s)
	mul := cityK2 + uint64(n)*2
	a := getLE64(s, 0) * cityK2
	b := getLE64(s, 8)
	c := getLE64(s, n-24)
	d := getLE64(s, n-32)
	e := getLE64(s, 16) * cityK2
	f := getLE64(s, 24) * 9
	g := getLE64(s, n-8)
	h := getLE64(s, n-16) * mul
	u := bits.RotateLeft64(a+g, 64-43) + (bits.RotateLeft64(b, 64-30)+c)*9
	v := ((a + g) ^ d) + f + 1
	w := bits.ReverseBytes64((u+v)*mul) + h
	x := bits.RotateLeft64(e+f, 64-42) + c
	y := (bits.ReverseBytes64((v+w)*mul) + g) * mul
	z := e + f + c
	a = bits.ReverseBytes64((x+z)*mul+y) + b
	b = shiftMix((z+a)*mul+d+h) * mul
	return b + x
}

// CityHash64 computes the 64-bit CityHash digest of s.
func CityHash64(s []byte) uint64 {
	n := len(s)
	if n <= 32 {
		if n <= 16 {
			return hashLen0to16(s)
		}
		return hashLen17to32(s)
	}
	if n <= 64 {
		return hashLen33to64(s)
	}

	x := getLE64(s, n-40)
	y := getLE64(s, n-16) + getLE64(s, n-56)
	z := hash128to64(getLE64(s, n-48)+uint64(n), getLE64(s, n-24))
	v0, v1 := weakHashLen32WithSeeds(s, n-64, uint64(n), z)
	w0, w1 := weakHashLen32WithSeeds(s, n-32, y+cityK1, x)
	x = x*cityK1 + getLE64(s, 0)

	rem := (n - 1) & ^63
	off := 0
	for rem > 0 {
		x = bits.RotateLeft64(x+y+v0+getLE64(s, off+8), 64-37) * cityK1
		y = bits.RotateLeft64(y+v1+getLE64(s, off+48), 64-42) * cityK1
		x ^= w1
		y += v0 + getLE64(s, off+40)
		z = bits.RotateLeft64(z+w0, 64-33) * cityK1
		v0, v1 = weakHashLen32WithSeeds(s, off, v1*cityK1, x+w0)
		w0, w1 = weakHashLen32WithSeeds(s, off+32, z+w1, y+getLE64(s, off+16))
		z, x = x, z
		off += 64
		rem -= 64
	}

	return hash128to64(
		hash128to64(v0, w0)+shiftMix(y)*cityK1+z,
		hash128to64(v1, w1)+x,
	)
}

// CityHash64WithSeeds computes CityHash64 parameterized by two 64-bit seeds.
func CityHash64WithSeeds(s []byte, seed0, seed1 uint64) uint64 {
	return hash128to64(CityHash64(s)-seed0, seed1)
}

// CityHash64WithSeed computes CityHash64 parameterized by one 64-bit seed.
func CityHash64WithSeed(s []byte, seed uint64) uint64 {
	return CityHash64WithSeeds(s, cityK2, seed)
}
