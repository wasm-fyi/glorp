package main

verify_tea_vectors :: proc "contextless" () -> bool {
	// 1. XTEA reference vector 1
	k1 := [4]u32{0x00010203, 0x04050607, 0x08090a0b, 0x0c0d0e0f}
	v1 := [2]u32{0x41424344, 0x45464748}
	xtea_encrypt_block(&v1, &k1)
	if v1[0] != 0x497df3d0 || v1[1] != 0x72612cb5 do return false
	xtea_decrypt_block(&v1, &k1)
	if v1[0] != 0x41424344 || v1[1] != 0x45464748 do return false

	// 2. XTEA zero vector
	k0 := [4]u32{0, 0, 0, 0}
	v0 := [2]u32{0, 0}
	xtea_encrypt_block(&v0, &k0)
	if v0[0] != 0xdee9d4d8 || v0[1] != 0xf7131ed9 do return false
	xtea_decrypt_block(&v0, &k0)
	if v0[0] != 0 || v0[1] != 0 do return false

	// 3. XXTEA 2-word vector
	xx2 := [2]u32{0x01020304, 0x05060708}
	xxtea_encrypt(xx2[:], &k1)
	if xx2[0] != 0x6b5ce93c || xx2[1] != 0xebd47fab do return false
	xxtea_decrypt(xx2[:], &k1)
	if xx2[0] != 0x01020304 || xx2[1] != 0x05060708 do return false

	// 4. XXTEA 4-word zero vector
	xx4 := [4]u32{0, 0, 0, 0}
	xxtea_encrypt(xx4[:], &k0)
	if xx4[0] != 0xe6c8d5ff || xx4[1] != 0x070fb6e4 || xx4[2] != 0x98a534f7 || xx4[3] != 0xac03e399 {
		return false
	}
	xxtea_decrypt(xx4[:], &k0)
	if xx4[0] != 0 || xx4[1] != 0 || xx4[2] != 0 || xx4[3] != 0 do return false

	return true
}
