package main

// Zero-allocation HMAC-SHA256 operating on fixed stack buffers.
// Supports arbitrary 32-byte key and up to 128-byte messages (sufficient for all RFC 6979 DRBG steps).
func hmacSHA256Key32(key [32]byte, msg []byte) [32]byte {
	var ipadBuf [64 + 128]byte
	var opadBuf [64 + 32]byte

	for i := 0; i < 32; i++ {
		ipadBuf[i] = key[i] ^ 0x36
		opadBuf[i] = key[i] ^ 0x5c
	}
	for i := 32; i < 64; i++ {
		ipadBuf[i] = 0x36
		opadBuf[i] = 0x5c
	}
	n := len(msg)
	if n > 128 {
		n = 128
	}
	for i := 0; i < n; i++ {
		ipadBuf[64+i] = msg[i]
	}
	inner := sha256Sum(ipadBuf[:64+n])
	for i := 0; i < 32; i++ {
		opadBuf[64+i] = inner[i]
	}
	return sha256Sum(opadBuf[:])
}

// RFC 6979 Section 3.2 deterministic nonce generator (HMAC-DRBG with SHA-256) for NIST P-256.
// Given private key scalar x and 32-byte message digest h1 = SHA256(message),
// produces deterministic k in [1, n-1].
func rfc6979GenerateK(priv Scalar, h1 [32]byte) Scalar {
	// Step a: h1 is already 32-byte SHA-256 hash; bits2octets(h1) = (int(h1) mod n) as 32 bytes
	z := scFromBytesModN(h1)
	xOct := scToBytes(priv)
	zOct := scToBytes(z)

	// Step b & c: V = 0x01^32, K = 0x00^32
	var v, k [32]byte
	for i := 0; i < 32; i++ {
		v[i] = 0x01
		k[i] = 0x00
	}

	// Step d: K = HMAC_K(V || 0x00 || int2octets(x) || bits2octets(h1))
	var seedBuf [32 + 1 + 32 + 32]byte
	copy(seedBuf[0:32], v[:])
	seedBuf[32] = 0x00
	copy(seedBuf[33:65], xOct[:])
	copy(seedBuf[65:97], zOct[:])
	k = hmacSHA256Key32(k, seedBuf[:])

	// Step e: V = HMAC_K(V)
	v = hmacSHA256Key32(k, v[:])

	// Step f: K = HMAC_K(V || 0x01 || int2octets(x) || bits2octets(h1))
	copy(seedBuf[0:32], v[:])
	seedBuf[32] = 0x01
	k = hmacSHA256Key32(k, seedBuf[:])

	// Step g: V = HMAC_K(V)
	v = hmacSHA256Key32(k, v[:])

	// Step h: Generate candidates until 1 <= k < n
	var retryBuf [33]byte
	for iter := 0; iter < 64; iter++ {
		v = hmacSHA256Key32(k, v[:])
		cand := scFromBytesRaw(v)
		if scIsValid(cand) {
			return cand
		}
		copy(retryBuf[0:32], v[:])
		retryBuf[32] = 0x00
		k = hmacSHA256Key32(k, retryBuf[:])
		v = hmacSHA256Key32(k, v[:])
	}
	return Scalar{1}
}
