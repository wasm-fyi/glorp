package main

func mix64(h uint64, x uint64) uint64 {
	h ^= x
	h *= 0x100000001b3
	h ^= h >> 33
	h *= 0xff51afd7ed558ccd
	h ^= h >> 33
	return h
}

func foldBytes(h uint64, b [32]byte) uint64 {
	for i := 0; i < 32; i += 8 {
		v := uint64(b[i]) |
			(uint64(b[i+1]) << 8) |
			(uint64(b[i+2]) << 16) |
			(uint64(b[i+3]) << 24) |
			(uint64(b[i+4]) << 32) |
			(uint64(b[i+5]) << 40) |
			(uint64(b[i+6]) << 48) |
			(uint64(b[i+7]) << 56)
		h = mix64(h, v)
	}
	return h
}

// Deterministically derive a valid P-256 private key from seed via SHA-256.
func derivePrivateKey(seed uint64) Scalar {
	var buf [16]byte
	buf[0] = 'g'
	buf[1] = 'l'
	buf[2] = 'o'
	buf[3] = 'r'
	buf[4] = 'p'
	buf[5] = '-'
	buf[6] = 'p'
	buf[7] = '2'
	for i := 0; i < 8; i++ {
		buf[8+i] = byte(seed >> uint(i*8))
	}
	h := sha256Sum(buf[:])
	sc := scFromBytesModN(h)
	if !scIsValid(sc) {
		sc[0] |= 1
	}
	return sc
}

//go:export benchmark
func benchmark() uint64 {
	digest := uint64(0xcbf29ce484222325)

	// Phase 1: Official RFC 6979 Appendix A.2.5 NIST P-256 vector self-check
	vecHash, ok := verifyRFC6979Vectors()
	if !ok {
		return 0xDEAD000100000000 | vecHash
	}
	digest = mix64(digest, vecHash)

	// Phase 2: Multi-keypair signing, verification, ECDH consistency, and tamper rejection
	const numKeys = 4
	const msgsPerKey = 3

	var privKeys [numKeys]Scalar
	var pubKeys [numKeys]AffinePoint

	for i := 0; i < numKeys; i++ {
		privKeys[i] = derivePrivateKey(0xA5A50001 + uint64(i)*0x1337BEEF)
		pub, ok := ecdsaPublicKey(privKeys[i])
		if !ok {
			return 0xDEAD000200000000 | uint64(i)
		}
		pubKeys[i] = pub
		digest = foldBytes(digest, feToBytes(pub.X))
		digest = foldBytes(digest, feToBytes(pub.Y))
	}

	// Deterministic payload buffer (reused without heap allocations)
	var payload [192]byte

	for k := 0; k < numKeys; k++ {
		for m := 0; m < msgsPerKey; m++ {
			state := uint64(0x517cc1b727220a95) ^ (uint64(k) << 32) ^ (uint64(m) * 0x9e3779b9)
			msgLen := 64 + (m * 48)
			for i := 0; i < msgLen; i++ {
				state ^= state << 13
				state ^= state >> 7
				state ^= state << 17
				payload[i] = byte(state >> 24)
			}

			msgHash := sha256Sum(payload[:msgLen])
			sig, ok := ecdsaSignHash(privKeys[k], msgHash)
			if !ok {
				return 0xDEAD000300000000 | uint64(k*16+m)
			}

			// Valid signature must verify
			if !ecdsaVerifyHash(pubKeys[k], msgHash, sig) {
				return 0xDEAD000400000000 | uint64(k*16+m)
			}

			// Tampered S bit must fail verification
			badSig := sig
			badSig.S[0] ^= 1
			if ecdsaVerifyHash(pubKeys[k], msgHash, badSig) {
				return 0xDEAD000500000000 | uint64(k*16+m)
			}

			// Wrong public key must fail verification
			otherKey := (k + 1) % numKeys
			if ecdsaVerifyHash(pubKeys[otherKey], msgHash, sig) {
				return 0xDEAD000600000000 | uint64(k*16+m)
			}

			digest = foldBytes(digest, scToBytes(sig.R))
			digest = foldBytes(digest, scToBytes(sig.S))
		}
	}

	// Phase 3: Constant-time ECDH shared-secret symmetry check: d_0 * Q_1 == d_1 * Q_0
	s01Jac := scalarMultCT(pubKeys[1], privKeys[0])
	s10Jac := scalarMultCT(pubKeys[0], privKeys[1])
	s01, ok1 := jacToAffine(s01Jac)
	s10, ok2 := jacToAffine(s10Jac)
	if !ok1 || !ok2 || feEqual(s01.X, s10.X) == 0 || feEqual(s01.Y, s10.Y) == 0 {
		return 0xDEAD000700000000
	}
	digest = foldBytes(digest, feToBytes(s01.X))

	return digest
}
