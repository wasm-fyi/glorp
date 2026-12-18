package main

DELTA :: u32(0x9E3779B9)

xtea_encrypt_block :: proc "contextless" (v: ^[2]u32, key: ^[4]u32, rounds: u32 = 32) {
	v0 := v[0]
	v1 := v[1]
	sum: u32 = 0
	for _ in 0..<rounds {
		v0 += (((v1 << 4) ~ (v1 >> 5)) + v1) ~ (sum + key[sum & 3])
		sum += DELTA
		v1 += (((v0 << 4) ~ (v0 >> 5)) + v0) ~ (sum + key[(sum >> 11) & 3])
	}
	v[0] = v0
	v[1] = v1
}

xtea_decrypt_block :: proc "contextless" (v: ^[2]u32, key: ^[4]u32, rounds: u32 = 32) {
	v0 := v[0]
	v1 := v[1]
	sum: u32 = DELTA * rounds
	for _ in 0..<rounds {
		v1 -= (((v0 << 4) ~ (v0 >> 5)) + v0) ~ (sum + key[(sum >> 11) & 3])
		sum -= DELTA
		v0 -= (((v1 << 4) ~ (v1 >> 5)) + v1) ~ (sum + key[sum & 3])
	}
	v[0] = v0
	v[1] = v1
}

xtea_cbc_encrypt :: proc "contextless" (key: ^[4]u32, iv: [2]u32, src: []u32, dst: []u32) {
	c0 := iv[0]
	c1 := iv[1]
	for i := 0; i+1 < len(src); i += 2 {
		blk := [2]u32{src[i] ~ c0, src[i+1] ~ c1}
		xtea_encrypt_block(&blk, key)
		dst[i] = blk[0]
		dst[i+1] = blk[1]
		c0 = blk[0]
		c1 = blk[1]
	}
}

xtea_cbc_decrypt :: proc "contextless" (key: ^[4]u32, iv: [2]u32, src: []u32, dst: []u32) {
	c0 := iv[0]
	c1 := iv[1]
	for i := 0; i+1 < len(src); i += 2 {
		blk := [2]u32{src[i], src[i+1]}
		xtea_decrypt_block(&blk, key)
		dst[i] = blk[0] ~ c0
		dst[i+1] = blk[1] ~ c1
		c0 = src[i]
		c1 = src[i+1]
	}
}

xtea_ctr_xor :: proc "contextless" (key: ^[4]u32, nonce: [2]u32, src: []u32, dst: []u32) {
	ctr := nonce
	for i := 0; i+1 < len(src); i += 2 {
		ks := ctr
		xtea_encrypt_block(&ks, key)
		dst[i] = src[i] ~ ks[0]
		dst[i+1] = src[i+1] ~ ks[1]
		ctr[1] += 1
		if ctr[1] == 0 {
			ctr[0] += 1
		}
	}
}
