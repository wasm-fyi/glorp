package main

import "math/bits"

// 24 round constants for Keccak-f[1600] iota step (FIPS 202 Section 3.2.5).
var keccakRC = [24]uint64{
	0x0000000000000001, 0x0000000000008082, 0x800000000000808a, 0x8000000080008000,
	0x000000000000808b, 0x0000000080000001, 0x8000000080008081, 0x8000000000008009,
	0x000000000000008a, 0x0000000000000088, 0x0000000080008009, 0x000000008000000a,
	0x000000008000808b, 0x800000000000008b, 0x8000000000008089, 0x8000000000008003,
	0x8000000000008002, 0x8000000000000080, 0x000000000000800a, 0x800000008000000a,
	0x8000000080008081, 0x8000000000008080, 0x0000000080000001, 0x8000000080008008,
}

// Rotation offsets r[x + 5*y] for rho step (FIPS 202 Table 2).
var keccakRot = [25]int{
	0, 1, 62, 28, 27,
	36, 44, 6, 55, 20,
	3, 10, 43, 25, 39,
	41, 45, 15, 21, 8,
	18, 2, 61, 56, 14,
}

// Pi permutation index mapping: b[piIdx[i]] = rotl(a[i], keccakRot[i]).
var keccakPi = [25]int{
	0, 10, 20, 5, 15,
	16, 1, 11, 21, 6,
	7, 17, 2, 12, 22,
	23, 8, 18, 3, 13,
	14, 24, 9, 19, 4,
}

// keccakF1600 applies the 24-round Keccak-f[1600] permutation to the 5x5 64-bit lane matrix.
func keccakF1600(a *[25]uint64) {
	var c [5]uint64
	var d [5]uint64
	var b [25]uint64

	for round := 0; round < 24; round++ {
		// Theta: column parity and diffusion
		for x := 0; x < 5; x++ {
			c[x] = a[x] ^ a[x+5] ^ a[x+10] ^ a[x+15] ^ a[x+20]
		}
		for x := 0; x < 5; x++ {
			d[x] = c[(x+4)%5] ^ bits.RotateLeft64(c[(x+1)%5], 1)
		}
		for y := 0; y < 25; y += 5 {
			for x := 0; x < 5; x++ {
				a[y+x] ^= d[x]
			}
		}

		// Rho + Pi: lane rotations and 5x5 coordinate permutation
		for i := 0; i < 25; i++ {
			b[keccakPi[i]] = bits.RotateLeft64(a[i], keccakRot[i])
		}

		// Chi: non-linear row mixing
		for y := 0; y < 25; y += 5 {
			t0, t1, t2, t3, t4 := b[y], b[y+1], b[y+2], b[y+3], b[y+4]
			a[y+0] = t0 ^ ((^t1) & t2)
			a[y+1] = t1 ^ ((^t2) & t3)
			a[y+2] = t2 ^ ((^t3) & t4)
			a[y+3] = t3 ^ ((^t4) & t0)
			a[y+4] = t4 ^ ((^t0) & t1)
		}

		// Iota: round constant injection into lane (0, 0)
		a[0] ^= keccakRC[round]
	}
}
