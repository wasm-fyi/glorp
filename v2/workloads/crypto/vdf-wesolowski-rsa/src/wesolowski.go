package main

import (
	"crypto/sha256"
	"encoding/binary"
	"math/big"
)

const (
	MaxCheckpoints = 512
	ChunkBits      = 4 // B = 4 => 15 non-zero buckets for Wesolowski proof
	BucketCount    = 1 << ChunkBits
)

var (
	gCheckpoints [MaxCheckpoints]u2048
	gBuckets     [BucketCount]u2048
)

type VdfProof struct {
	y  u2048
	pi u2048
	l  *big.Int
}

// Fiat-Shamir HashToPrime: deterministically derives a 128-bit prime l from (x, y, T).
func hashToPrime(xBytes, yBytes []byte, t uint32) *big.Int {
	var tBuf [4]byte
	binary.BigEndian.PutUint32(tBuf[:], t)

	var ctrBuf [4]byte
	var candBytes [16]byte
	cand := new(big.Int)

	for ctr := uint32(0); ; ctr++ {
		binary.BigEndian.PutUint32(ctrBuf[:], ctr)
		h := sha256.New()
		h.Write([]byte("WESOLOWSKI-VDF-CHALLENGE"))
		h.Write(xBytes)
		h.Write(yBytes)
		h.Write(tBuf[:])
		h.Write(ctrBuf[:])
		sum := h.Sum(nil)

		copy(candBytes[:], sum[:16])
		candBytes[0] |= 0x80  // ensure 128-bit magnitude
		candBytes[15] |= 0x01 // ensure odd
		cand.SetBytes(candBytes[:])
		if cand.ProbablyPrime(20) {
			return cand
		}
	}
}

// Compute r = 2^T mod l in O(log T) steps using big.Int.Exp.
func pow2ModL(t uint32, l *big.Int) *big.Int {
	return new(big.Int).Exp(big.NewInt(2), big.NewInt(int64(t)), l)
}

// Eval + Prove Wesolowski VDF: computes y = x^(2^T) mod N and proof pi = x^(floor(2^T / l)) mod N.
func vdfEvalAndProve(ctx *MontCtx2048, xMont *u2048, t uint32) VdfProof {
	numChunks := int(t / ChunkBits)
	var cur, nxt u2048
	cur = *xMont

	// Sequential squaring loop recording checkpoints every ChunkBits steps.
	for step := 0; step < int(t); step++ {
		if step%ChunkBits == 0 {
			cpIdx := step / ChunkBits
			if cpIdx < MaxCheckpoints {
				gCheckpoints[cpIdx] = cur
			}
		}
		montSqr2048(ctx, &cur, &nxt)
		cur = nxt
	}

	var xNormal, yNormal u2048
	montFromDomain(ctx, xMont, &xNormal)
	montFromDomain(ctx, &cur, &yNormal)

	var xBytes, yBytes [Bytes2048]byte
	u2048ToBigBytes(&xNormal, xBytes[:])
	u2048ToBigBytes(&yNormal, yBytes[:])

	l := hashToPrime(xBytes[:], yBytes[:], t)

	// Bucket-accelerated proof generation:
	// floor(2^T / l) = sum_{j=0}^{k-1} q_j * 2^{(k-1-j)*B}, where C_j = x^{2^{(k-1-j)*B}}.
	for b := 1; b < BucketCount; b++ {
		gBuckets[b] = ctx.one
	}

	r := big.NewInt(1)
	q := new(big.Int)
	var prod u2048

	for j := 0; j < numChunks; j++ {
		r.Lsh(r, ChunkBits)
		q.QuoRem(r, l, r)
		qi := int(q.Int64())
		if qi > 0 && qi < BucketCount {
			cpIdx := numChunks - 1 - j
			montMul2048(ctx, &gBuckets[qi], &gCheckpoints[cpIdx], &prod)
			gBuckets[qi] = prod
		}
	}

	// Combine buckets via Knuth/Yao suffix product: prod_{b=1}^{15} bucket[b]^b
	acc := ctx.one
	piMont := ctx.one
	for b := BucketCount - 1; b >= 1; b-- {
		montMul2048(ctx, &acc, &gBuckets[b], &prod)
		acc = prod
		montMul2048(ctx, &piMont, &acc, &prod)
		piMont = prod
	}

	var piNormal u2048
	montFromDomain(ctx, &piMont, &piNormal)

	return VdfProof{
		y:  yNormal,
		pi: piNormal,
		l:  l,
	}
}

// Verify Wesolowski VDF in O(log T): checks pi^l * x^r == y (mod N) where r = 2^T mod l.
func vdfVerify(ctx *MontCtx2048, xNormal *u2048, t uint32, proof *VdfProof) bool {
	if u2048Gte(&proof.y, &ctx.n) || u2048Gte(&proof.pi, &ctx.n) {
		return false
	}
	var xBytes, yBytes [Bytes2048]byte
	u2048ToBigBytes(xNormal, xBytes[:])
	u2048ToBigBytes(&proof.y, yBytes[:])

	expectedL := hashToPrime(xBytes[:], yBytes[:], t)
	if expectedL.Cmp(proof.l) != 0 {
		return false
	}

	r := pow2ModL(t, proof.l)

	var xMont, piMont, term1, term2, lhsMont, lhsNormal u2048
	montToDomain(ctx, xNormal, &xMont)
	montToDomain(ctx, &proof.pi, &piMont)

	montPowBig(ctx, &piMont, proof.l, &term1)
	montPowBig(ctx, &xMont, r, &term2)
	montMul2048(ctx, &term1, &term2, &lhsMont)
	montFromDomain(ctx, &lhsMont, &lhsNormal)

	for i := 0; i < Limbs2048; i++ {
		if lhsNormal[i] != proof.y[i] {
			return false
		}
	}
	return true
}
