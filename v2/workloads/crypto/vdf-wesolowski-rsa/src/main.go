package main

import (
	"crypto/sha256"
	"math/big"
)

// Public RSA-2048 Challenge modulus (unknown group order for Wesolowski VDF)
const rsa2048Dec = "25195908475657893494027183240048398571429282126204032027777137836043662020707595556264018525880784406918290641249515082189298559149176184502808489120072844992687392807287776735971418347270261896375014971824691165077613379859095700097330459748808428401797429100642458691817195118746121515172654632282216869987549182422433637259085141865462043576798423387184774447920739934236584823824281198163815010674810451660377306056201619676256133844143603833904414952634432190114657544454178424020924616515723350778707749817125772467962926386356373289912154831438167899885040445364023527381951378636564391212010397122822120720357"

func fnv1a64Bytes(h uint64, b []byte) uint64 {
	for _, v := range b {
		h ^= uint64(v)
		h *= 1099511628211
	}
	return h
}

func fnv1a64U64(h, v uint64) uint64 {
	for s := uint(0); s < 64; s += 8 {
		h ^= (v >> s) & 0xff
		h *= 1099511628211
	}
	return h
}

func deriveChallengeBase(ctx *MontCtx2048, seed []byte) u2048 {
	var raw [Bytes2048]byte
	for blk := 0; blk < 8; blk++ {
		h := sha256.New()
		h.Write(seed)
		h.Write([]byte{byte(blk)})
		copy(raw[blk*32:(blk+1)*32], h.Sum(nil))
	}
	raw[0] &= 0x3f // strictly < N
	x := u2048FromBytesBE(raw[:])
	var xMont, xSqMont, xSq u2048
	montToDomain(ctx, &x, &xMont)
	montSqr2048(ctx, &xMont, &xSqMont) // ensure x in quadratic residues QR_N
	montFromDomain(ctx, &xSqMont, &xSq)
	return xSq
}

//export benchmark
func benchmark() uint64 {
	h := uint64(14695981039346656037)

	modulus, ok := new(big.Int).SetString(rsa2048Dec, 10)
	if !ok || modulus.BitLen() != 2048 {
		return 0xDEAD0001
	}

	var ctx MontCtx2048
	montInit2048(&ctx, modulus)

	delays := [2]uint32{1024, 512}
	var seed [16]byte
	copy(seed[:], []byte("GLORP-VDF-RSA2K"))

	for idx, t := range delays {
		seed[15] = byte(idx + 1)
		xNormal := deriveChallengeBase(&ctx, seed[:])
		var xMont u2048
		montToDomain(&ctx, &xNormal, &xMont)

		proof := vdfEvalAndProve(&ctx, &xMont, t)
		if !vdfVerify(&ctx, &xNormal, t, &proof) {
			return 0xDEAD0010 + uint64(idx)
		}

		var yBytes, piBytes [Bytes2048]byte
		u2048ToBigBytes(&proof.y, yBytes[:])
		u2048ToBigBytes(&proof.pi, piBytes[:])
		h = fnv1a64Bytes(h, yBytes[:])
		h = fnv1a64Bytes(h, piBytes[:])
		h = fnv1a64Bytes(h, proof.l.Bytes())

		// Tamper checks: flipping a bit in proof.pi or proof.y must reject
		proof.pi[0] ^= 0x01
		if vdfVerify(&ctx, &xNormal, t, &proof) {
			return 0xDEAD0020
		}
		proof.pi[0] ^= 0x01

		proof.y[3] ^= 0x04
		if vdfVerify(&ctx, &xNormal, t, &proof) {
			return 0xDEAD0021
		}
		h = fnv1a64U64(h, 1)
	}

	return h
}

func main() {}
