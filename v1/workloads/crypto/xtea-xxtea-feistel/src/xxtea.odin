package main

xxtea_mx :: #force_inline proc "contextless" (z, y, sum, p, e: u32, key: ^[4]u32) -> u32 {
	return (((z >> 5) ~ (y << 2)) + ((y >> 3) ~ (z << 4))) ~ ((sum ~ y) + (key[(p & 3) ~ e] ~ z))
}

xxtea_encrypt :: proc "contextless" (v: []u32, key: ^[4]u32) {
	n := len(v)
	if n < 2 do return
	rounds := 6 + 52 / n
	sum: u32 = 0
	z := v[n - 1]
	for _ in 0..<rounds {
		sum += DELTA
		e := (sum >> 2) & 3
		for p in 0..<(n - 1) {
			y := v[p + 1]
			v[p] += xxtea_mx(z, y, sum, u32(p), e, key)
			z = v[p]
		}
		y := v[0]
		v[n - 1] += xxtea_mx(z, y, sum, u32(n - 1), e, key)
		z = v[n - 1]
	}
}

xxtea_decrypt :: proc "contextless" (v: []u32, key: ^[4]u32) {
	n := len(v)
	if n < 2 do return
	rounds := 6 + 52 / n
	sum: u32 = u32(rounds) * DELTA
	y := v[0]
	for _ in 0..<rounds {
		e := (sum >> 2) & 3
		for p := n - 1; p > 0; p -= 1 {
			z := v[p - 1]
			v[p] -= xxtea_mx(z, y, sum, u32(p), e, key)
			y = v[p]
		}
		z := v[n - 1]
		v[0] -= xxtea_mx(z, y, sum, 0, e, key)
		y = v[0]
		sum -= DELTA
	}
}
