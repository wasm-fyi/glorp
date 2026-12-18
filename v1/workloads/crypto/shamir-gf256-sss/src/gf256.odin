package main

GF256_Tables :: struct {
	exp: [512]u8,
	log: [256]u8,
}

gf256_init :: proc "contextless" (tbl: ^GF256_Tables) {
	tbl.log[0] = 0
	x: u16 = 1
	for i in 0 ..< 255 {
		b := u8(x)
		tbl.exp[i] = b
		tbl.exp[i + 255] = b
		tbl.log[b] = u8(i)
		// Multiply by primitive generator 0x03 = (x << 1) ^ x mod 0x11B
		x2 := (x << 1)
		if (x & 0x80) != 0 {
			x2 ~= 0x11b
		}
		x = x2 ~ x
	}
	tbl.exp[510] = tbl.exp[0]
	tbl.exp[511] = tbl.exp[1]
}

gf_add :: #force_inline proc "contextless" (a, b: u8) -> u8 {
	return a ~ b
}

gf_mul :: #force_inline proc "contextless" (tbl: ^GF256_Tables, a, b: u8) -> u8 {
	if a == 0 || b == 0 {
		return 0
	}
	idx := u16(tbl.log[a]) + u16(tbl.log[b])
	return tbl.exp[idx]
}

gf_inv :: #force_inline proc "contextless" (tbl: ^GF256_Tables, a: u8) -> u8 {
	if a == 0 {
		return 0
	}
	return tbl.exp[255 - u16(tbl.log[a])]
}

gf_div :: #force_inline proc "contextless" (tbl: ^GF256_Tables, a, b: u8) -> u8 {
	if a == 0 || b == 0 {
		return 0
	}
	idx := u16(tbl.log[a]) + 255 - u16(tbl.log[b])
	return tbl.exp[idx]
}

// Reference Russian-peasant multiplication mod 0x11B for LUT self-check.
gf_mul_ref :: proc "contextless" (a_in, b_in: u8) -> u8 {
	a := a_in
	b := b_in
	p: u8 = 0
	for _ in 0 ..< 8 {
		if (b & 1) != 0 {
			p ~= a
		}
		hi := a & 0x80
		a <<= 1
		if hi != 0 {
			a ~= 0x1b
		}
		b >>= 1
	}
	return p
}

gf256_verify_tables :: proc "contextless" (tbl: ^GF256_Tables) -> bool {
	for a in 1 ..< 256 {
		ua := u8(a)
		inv := gf_inv(tbl, ua)
		if gf_mul(tbl, ua, inv) != 1 {
			return false
		}
		// Spot-check LUT against Russian peasant across strided b values
		b := u8((a * 73 + 19) & 0xff)
		if gf_mul(tbl, ua, b) != gf_mul_ref(ua, b) {
			return false
		}
	}
	return true
}
