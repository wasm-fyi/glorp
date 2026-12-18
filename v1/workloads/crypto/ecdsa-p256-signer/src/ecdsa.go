package main

type Signature struct {
	R Scalar
	S Scalar
}

// Derive public key Q = priv * G in affine Montgomery coordinates.
func ecdsaPublicKey(priv Scalar) (AffinePoint, bool) {
	if !scIsValid(priv) {
		return AffinePoint{}, false
	}
	jac := scalarBaseMultCT(priv)
	pub, ok := jacToAffine(jac)
	if !ok || !affineOnCurve(pub) {
		return AffinePoint{}, false
	}
	return pub, true
}

// Deterministic RFC 6979 ECDSA signing over NIST P-256 with SHA-256 digest h1.
func ecdsaSignHash(priv Scalar, h1 [32]byte) (Signature, bool) {
	if !scIsValid(priv) {
		return Signature{}, false
	}
	z := scFromBytesModN(h1)
	k := rfc6979GenerateK(priv, h1)

	rJac := scalarBaseMultCT(k)
	rAff, ok := jacToAffine(rJac)
	if !ok {
		return Signature{}, false
	}
	rBytes := feToBytes(rAff.X)
	r := scFromBytesModN(rBytes)
	if scIsZero(r) != 0 {
		return Signature{}, false
	}

	kInv := scInv(k)
	s := scMul(kInv, scAdd(z, scMul(r, priv)))
	if scIsZero(s) != 0 {
		return Signature{}, false
	}
	return Signature{R: r, S: s}, true
}

func ecdsaSignMessage(priv Scalar, msg []byte) (Signature, bool) {
	h1 := sha256Sum(msg)
	return ecdsaSignHash(priv, h1)
}

// Verify ECDSA signature (r, s) for 32-byte digest h1 against public key Q.
func ecdsaVerifyHash(pub AffinePoint, h1 [32]byte, sig Signature) bool {
	if !affineOnCurve(pub) {
		return false
	}
	if !scIsValid(sig.R) || !scIsValid(sig.S) {
		return false
	}
	z := scFromBytesModN(h1)
	w := scInv(sig.S)
	u1 := scMul(z, w)
	u2 := scMul(sig.R, w)

	ptJac := multiScalarVerify(u1, u2, pub)
	ptAff, ok := jacToAffine(ptJac)
	if !ok {
		return false
	}
	xBytes := feToBytes(ptAff.X)
	v := scFromBytesModN(xBytes)
	return v == sig.R
}

func ecdsaVerifyMessage(pub AffinePoint, msg []byte, sig Signature) bool {
	h1 := sha256Sum(msg)
	return ecdsaVerifyHash(pub, h1, sig)
}

// Official RFC 6979 Appendix A.2.5 NIST P-256 + SHA-256 test vectors ("sample" and "test").
// Validates exact public key derivation, deterministic k, (r, s) signing, and verification.
func verifyRFC6979Vectors() (uint64, bool) {
	// Private key x = 0xC9AFA9D845BA75166B5C215767B1D6934E50C3DB36E89B127B8A622B120F6721
	privBytes := [32]byte{
		0xC9, 0xAF, 0xA9, 0xD8, 0x45, 0xBA, 0x75, 0x16,
		0x6B, 0x5C, 0x21, 0x57, 0x67, 0xB1, 0xD6, 0x93,
		0x4E, 0x50, 0xC3, 0xDB, 0x36, 0xE8, 0x9B, 0x12,
		0x7B, 0x8A, 0x62, 0x2B, 0x12, 0x0F, 0x67, 0x21,
	}
	expUx := [32]byte{
		0x60, 0xFE, 0xD4, 0xBA, 0x25, 0x5A, 0x9D, 0x31,
		0xC9, 0x61, 0xEB, 0x74, 0xC6, 0x35, 0x6D, 0x68,
		0xC0, 0x49, 0xB8, 0x92, 0x3B, 0x61, 0xFA, 0x6C,
		0xE6, 0x69, 0x62, 0x2E, 0x60, 0xF2, 0x9F, 0xB6,
	}
	expUy := [32]byte{
		0x79, 0x03, 0xFE, 0x10, 0x08, 0xB8, 0xBC, 0x99,
		0xA4, 0x1A, 0xE9, 0xE9, 0x56, 0x28, 0xBC, 0x64,
		0xF2, 0xF1, 0xB2, 0x0C, 0x2D, 0x7E, 0x9F, 0x51,
		0x77, 0xA3, 0xC2, 0x94, 0xD4, 0x46, 0x22, 0x99,
	}

	priv := scFromBytesRaw(privBytes)
	pub, ok := ecdsaPublicKey(priv)
	if !ok {
		return 1, false
	}
	if feToBytes(pub.X) != expUx || feToBytes(pub.Y) != expUy {
		return 2, false
	}

	// Vector 1: message = "sample"
	expSampleR := [32]byte{
		0xEF, 0xD4, 0x8B, 0x2A, 0xAC, 0xB6, 0xA8, 0xFD,
		0x11, 0x40, 0xDD, 0x9C, 0xD4, 0x5E, 0x81, 0xD6,
		0x9D, 0x2C, 0x87, 0x7B, 0x56, 0xAA, 0xF9, 0x91,
		0xC3, 0x4D, 0x0E, 0xA8, 0x4E, 0xAF, 0x37, 0x16,
	}
	expSampleS := [32]byte{
		0xF7, 0xCB, 0x1C, 0x94, 0x2D, 0x65, 0x7C, 0x41,
		0xD4, 0x36, 0xC7, 0xA1, 0xB6, 0xE2, 0x9F, 0x65,
		0xF3, 0xE9, 0x00, 0xDB, 0xB9, 0xAF, 0xF4, 0x06,
		0x4D, 0xC4, 0xAB, 0x2F, 0x84, 0x3A, 0xCD, 0xA8,
	}
	sampleMsg := [6]byte{'s', 'a', 'm', 'p', 'l', 'e'}
	sig1, ok := ecdsaSignMessage(priv, sampleMsg[:])
	if !ok || scToBytes(sig1.R) != expSampleR || scToBytes(sig1.S) != expSampleS {
		return 3, false
	}
	if !ecdsaVerifyMessage(pub, sampleMsg[:], sig1) {
		return 4, false
	}

	// Vector 2: message = "test"
	expTestR := [32]byte{
		0xF1, 0xAB, 0xB0, 0x23, 0x51, 0x83, 0x51, 0xCD,
		0x71, 0xD8, 0x81, 0x56, 0x7B, 0x1E, 0xA6, 0x63,
		0xED, 0x3E, 0xFC, 0xF6, 0xC5, 0x13, 0x2B, 0x35,
		0x4F, 0x28, 0xD3, 0xB0, 0xB7, 0xD3, 0x83, 0x67,
	}
	expTestS := [32]byte{
		0x01, 0x9F, 0x41, 0x13, 0x74, 0x2A, 0x2B, 0x14,
		0xBD, 0x25, 0x92, 0x6B, 0x49, 0xC6, 0x49, 0x15,
		0x5F, 0x26, 0x7E, 0x60, 0xD3, 0x81, 0x4B, 0x4C,
		0x0C, 0xC8, 0x42, 0x50, 0xE4, 0x6F, 0x00, 0x83,
	}
	testMsg := [4]byte{'t', 'e', 's', 't'}
	sig2, ok := ecdsaSignMessage(priv, testMsg[:])
	if !ok || scToBytes(sig2.R) != expTestR || scToBytes(sig2.S) != expTestS {
		return 5, false
	}
	if !ecdsaVerifyMessage(pub, testMsg[:], sig2) {
		return 6, false
	}

	// Cross-message tamper check must reject
	if ecdsaVerifyMessage(pub, sampleMsg[:], sig2) {
		return 7, false
	}

	h := uint64(0x9E3779B97F4A7C15)
	h = mix64(h, uint64(sig1.R[0])|(uint64(sig1.S[7])<<32))
	h = mix64(h, uint64(sig2.R[0])|(uint64(sig2.S[7])<<32))
	return h, true
}
