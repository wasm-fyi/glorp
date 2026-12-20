package main

var (
	gMont    MontCtx
	gBarrett BarrettCtx
)

func splitmix64(state *uint64) uint64 {
	*state += 0x9e3779b97f4a7c15
	z := *state
	z = (z ^ (z >> 30)) * 0xbf58476d1ce4e5b9
	z = (z ^ (z >> 27)) * 0x94d049bb133111eb
	return z ^ (z >> 31)
}

func fillDeterministic2048(rng *uint64, out *Big2048, setMsb bool, forceOdd bool) {
	for i := 0; i < Limbs2048; i += 2 {
		r := splitmix64(rng)
		out[i] = uint32(r)
		out[i+1] = uint32(r >> 32)
	}
	if setMsb {
		out[Limbs2048-1] |= 0x80000000
	}
	if forceOdd {
		out[0] |= 1
	}
}

func mix64(h, v uint64) uint64 {
	h ^= v
	h *= 1099511628211
	return h
}

func hash2048(h uint64, x *Big2048) uint64 {
	for i := 0; i < Limbs2048; i += 2 {
		v := uint64(x[i]) | (uint64(x[i+1]) << 32)
		h = mix64(h, v)
	}
	return h
}

//go:wasmexport benchmark
func benchmark() uint64 {
	rng := uint64(0x6A09E667F3BCC909)
	checksum := uint64(14695981039346656037)

	var modN, base, exp1, exp2, expSum Big2048
	var rMont1, rMont2, rMontSum, rBarrett, rCheck Big2048

	for round := 0; round < 3; round++ {
		fillDeterministic2048(&rng, &modN, true, true)
		gMont.Init(&modN)
		gBarrett.Init(&modN)

		// 1. Verify CIOS Montgomery == Barrett reduction on full 2048-bit exponentiation
		fillDeterministic2048(&rng, &base, false, false)
		fillDeterministic2048(&rng, &exp1, true, false)

		gMont.ModPowSlidingWindow(&rMont1, &base, &exp1)
		gBarrett.ModPowWindow(&rBarrett, &base, &exp1)
		if !Equal2048(&rMont1, &rBarrett) {
			return 0xDEAD000100000000 | uint64(round)
		}
		checksum = hash2048(checksum, &rMont1)

		// 2. Verify multiplicative homomorphism: base^(e1+e2) == base^e1 * base^e2 mod N
		for i := 0; i < Limbs2048; i++ {
			exp1[i] &= 0x0FFFFFFF
			exp2[i] = 0
		}
		exp1[0] |= 1
		exp2[0] = 65537
		exp2[1] = 0x13579BDF

		var carry uint64
		for i := 0; i < Limbs2048; i++ {
			s := uint64(exp1[i]) + uint64(exp2[i]) + carry
			expSum[i] = uint32(s)
			carry = s >> 32
		}

		gMont.ModPowSlidingWindow(&rMont1, &base, &exp1)
		gMont.ModPowSlidingWindow(&rMont2, &base, &exp2)
		gMont.ModPowSlidingWindow(&rMontSum, &base, &expSum)
		gBarrett.MulMod(&rCheck, &rMont1, &rMont2)
		if !Equal2048(&rMontSum, &rCheck) {
			return 0xDEAD000200000000 | uint64(round)
		}
		checksum = hash2048(checksum, &rMontSum)

		// 3. Additional chained Montgomery CIOS exponentiations (simulating RSA/DH chain)
		cur := rMontSum
		for step := 0; step < 3; step++ {
			fillDeterministic2048(&rng, &exp1, true, true)
			gMont.ModPowSlidingWindow(&cur, &cur, &exp1)
			checksum = hash2048(checksum, &cur)
		}
	}

	return checksum
}

func main() {}
