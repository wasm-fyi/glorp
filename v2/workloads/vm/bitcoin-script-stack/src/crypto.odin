package main

import "base:intrinsics"
import "core:simd"

SHA256_K := [64]u32{
	0x428a2f98, 0x71374491, 0xb5c0fbcf, 0xe9b5dba5, 0x3956c25b, 0x59f111f1, 0x923f82a4, 0xab1c5ed5,
	0xd807aa98, 0x12835b01, 0x243185be, 0x550c7dc3, 0x72be5d74, 0x80deb1fe, 0x9bdc06a7, 0xc19bf174,
	0xe49b69c1, 0xefbe4786, 0x0fc19dc6, 0x240ca1cc, 0x2de92c6f, 0x4a7484aa, 0x5cb0a9dc, 0x76f988da,
	0x983e5152, 0xa831c66d, 0xb00327c8, 0xbf597fc7, 0xc6e00bf3, 0xd5a79147, 0x06ca6351, 0x14292967,
	0x27b70a85, 0x2e1b2138, 0x4d2c6dfc, 0x53380d13, 0x650a7354, 0x766a0abb, 0x81c2c92e, 0x92722c85,
	0xa2bfe8a1, 0xa81a664b, 0xc24b8b70, 0xc76c51a3, 0xd192e819, 0xd6990624, 0xf40e3585, 0x106aa070,
	0x19a4c116, 0x1e376c08, 0x2748774c, 0x34b0bcb5, 0x391c0cb3, 0x4ed8aa4a, 0x5b9cca4f, 0x682e6ff3,
	0x748f82ee, 0x78a5636f, 0x84c87814, 0x8cc70208, 0x90befffa, 0xa4506ceb, 0xbef9a3f7, 0xc67178f2,
}

rotr32 :: #force_inline proc "contextless" (x: u32, n: u32) -> u32 {
	return (x >> n) | (x << (32 - n))
}

sha256_compress :: proc "contextless" (state: ^[8]u32, block: []u8) {
	w: [64]u32
	for i in 0 ..< 16 {
		j := i * 4
		w[i] = (u32(block[j]) << 24) | (u32(block[j+1]) << 16) | (u32(block[j+2]) << 8) | u32(block[j+3])
	}
	for i in 16 ..< 64 {
		s0 := rotr32(w[i-15], 7) ~ rotr32(w[i-15], 18) ~ (w[i-15] >> 3)
		s1 := rotr32(w[i-2], 17) ~ rotr32(w[i-2], 19) ~ (w[i-2] >> 10)
		w[i] = w[i-16] + s0 + w[i-7] + s1
	}

	a, b, c, d, e, f, g, h := state[0], state[1], state[2], state[3], state[4], state[5], state[6], state[7]
	for i in 0 ..< 64 {
		S1 := rotr32(e, 6) ~ rotr32(e, 11) ~ rotr32(e, 25)
		ch := (e & f) ~ ((~e) & g)
		temp1 := h + S1 + ch + SHA256_K[i] + w[i]
		S0 := rotr32(a, 2) ~ rotr32(a, 13) ~ rotr32(a, 22)
		maj := (a & b) ~ (a & c) ~ (b & c)
		temp2 := S0 + maj
		h = g
		g = f
		f = e
		e = d + temp1
		d = c
		c = b
		b = a
		a = temp1 + temp2
	}

	state[0] += a
	state[1] += b
	state[2] += c
	state[3] += d
	state[4] += e
	state[5] += f
	state[6] += g
	state[7] += h
}

sha256_digest :: proc "contextless" (msg: []u8, out: ^[32]u8) {
	state := [8]u32{
		0x6a09e667, 0xbb67ae85, 0x3c6ef372, 0xa54ff53a,
		0x510e527f, 0x9b05688c, 0x1f83d9ab, 0x5be0cd19,
	}
	n := len(msg)
	offset := 0
	for offset + 64 <= n {
		sha256_compress(&state, msg[offset : offset + 64])
		offset += 64
	}
	buf: [64]u8
	rem := n - offset
	for i in 0 ..< rem {
		buf[i] = msg[offset + i]
	}
	buf[rem] = 0x80
	if rem >= 56 {
		sha256_compress(&state, buf[:])
		for i in 0 ..< 64 {
			buf[i] = 0
		}
	}
	bitlen := u64(n) * 8
	for i in 0 ..< 8 {
		buf[56 + i] = u8((bitlen >> u32(56 - i * 8)) & 0xff)
	}
	sha256_compress(&state, buf[:])

	for i in 0 ..< 8 {
		v := state[i]
		out[i*4 + 0] = u8((v >> 24) & 0xff)
		out[i*4 + 1] = u8((v >> 16) & 0xff)
		out[i*4 + 2] = u8((v >> 8) & 0xff)
		out[i*4 + 3] = u8(v & 0xff)
	}
}

// SIMD128 byte-vector equality check for OP_EQUAL / OP_EQUALVERIFY / signature digest compare
simd_bytes_equal :: proc "contextless" (a: []u8, b: []u8) -> bool {
	if len(a) != len(b) {
		return false
	}
	n := len(a)
	i := 0
	for i + 16 <= n {
		va := #simd[4]u32{
			u32(a[i+0]) | (u32(a[i+1]) << 8) | (u32(a[i+2]) << 16) | (u32(a[i+3]) << 24),
			u32(a[i+4]) | (u32(a[i+5]) << 8) | (u32(a[i+6]) << 16) | (u32(a[i+7]) << 24),
			u32(a[i+8]) | (u32(a[i+9]) << 8) | (u32(a[i+10]) << 16) | (u32(a[i+11]) << 24),
			u32(a[i+12]) | (u32(a[i+13]) << 8) | (u32(a[i+14]) << 16) | (u32(a[i+15]) << 24),
		}
		vb := #simd[4]u32{
			u32(b[i+0]) | (u32(b[i+1]) << 8) | (u32(b[i+2]) << 16) | (u32(b[i+3]) << 24),
			u32(b[i+4]) | (u32(b[i+5]) << 8) | (u32(b[i+6]) << 16) | (u32(b[i+7]) << 24),
			u32(b[i+8]) | (u32(b[i+9]) << 8) | (u32(b[i+10]) << 16) | (u32(b[i+11]) << 24),
			u32(b[i+12]) | (u32(b[i+13]) << 8) | (u32(b[i+14]) << 16) | (u32(b[i+15]) << 24),
		}
		eq := simd.lanes_eq(va, vb)
		mask := transmute(u8)simd.extract_msbs(eq)
		if mask != 0x0f {
			return false
		}
		i += 16
	}
	for i < n {
		if a[i] != b[i] {
			return false
		}
		i += 1
	}
	return true
}

// SIMD128 4-lane stack-element checksum mixer
simd_hash_elem :: proc "contextless" (elem: []u8) -> u64 {
	n := len(elem)
	acc := #simd[4]u32{0x9e3779b9, 0x85ebca6b, 0xc2b2ae35, 0x27d4eb2f}
	mul := #simd[4]u32{0x1000193, 0x45d9f3b, 0x27d4eb2f, 0x165667b1}
	i := 0
	for i + 16 <= n {
		va := intrinsics.unaligned_load((^#simd[4]u32)(&elem[i]))
		acc = (acc ~ va) * mul
		i += 16
	}
	for i < n {
		acc = (acc ~ #simd[4]u32{u32(elem[i]), u32(elem[i]) << 8, u32(elem[i]) << 16, u32(elem[i]) << 24}) * mul
		i += 1
	}
	arr := transmute([4]u32)acc
	lo := u64(arr[0]) | (u64(arr[1]) << 32)
	hi := u64(arr[2]) | (u64(arr[3]) << 32)
	return lo ~ (hi * 1099511628211)
}

// Tapscript tagged hash ("TapSig" domain + pubkey + sighash -> expected 64-byte Schnorr-tagged commitment)
tapscript_verify_sig :: proc "contextless" (sig: []u8, pk: []u8, tx_sighash: [32]u8) -> bool {
	// Empty sig fails cleanly in Tapscript (BIP342 CHECKSIGADD empty sig returns 0, not error)
	if len(sig) != 64 || len(pk) != 32 {
		return false
	}
	// Derive deterministic BIP340-style challenge digest:
	// H(pk[32] || tx_sighash[32] || sig[0..32]) compared against sig[32..64]
	msg: [96]u8
	for i in 0 ..< 32 {
		msg[i] = pk[i]
		msg[32 + i] = tx_sighash[i]
		msg[64 + i] = sig[i]
	}
	expected_s: [32]u8
	sha256_digest(msg[:], &expected_s)
	return simd_bytes_equal(sig[32:64], expected_s[:])
}

// Helper used by corpus generator to produce valid deterministic Tapscript signatures
tapscript_sign_deterministic :: proc "contextless" (r_seed: u8, pk: []u8, tx_sighash: [32]u8, out_sig: []u8) {
	for i in 0 ..< 32 {
		out_sig[i] = r_seed ~ u8((i * 17 + 5) & 0xff)
	}
	msg: [96]u8
	for i in 0 ..< 32 {
		msg[i] = pk[i]
		msg[32 + i] = tx_sighash[i]
		msg[64 + i] = out_sig[i]
	}
	s_digest: [32]u8
	sha256_digest(msg[:], &s_digest)
	for i in 0 ..< 32 {
		out_sig[32 + i] = s_digest[i]
	}
}
