package main

CORPUS_SIZE :: 6144

splitmix64 :: #force_inline proc "contextless" (state: ^u64) -> u64 {
	state^ += 0x9e3779b97f4a7c15
	z := state^
	z = (z ~ (z >> 30)) * 0xbf58476d1ce4e5b9
	z = (z ~ (z >> 27)) * 0x94d049bb133111eb
	return z ~ (z >> 31)
}

fill_structured_code :: proc "contextless" (dst: []u8, n: u32) {
	snippet := "fn step(x: u32, y: u32) -> u32 { if x > y { return x - y; } return x + y; }\n"
	slen := u32(len(snippet))
	pos: u32 = 0
	idx: u32 = 0
	for pos < n {
		for i in 0 ..< slen {
			if pos >= n {
				break
			}
			c := snippet[i]
			if c == 'x' && (idx & 1) == 1 {
				c = 'a'
			} else if c == 'y' && (idx & 2) == 2 {
				c = 'b'
			}
			dst[pos] = c
			pos += 1
		}
		idx += 1
	}
}

fill_markov_quantized :: proc "contextless" (dst: []u8, n: u32) {
	// Strong Order-1 transitions modeling quantized residual deltas
	rng: u64 = 0xD1B54A32D192ED03
	cur: u8 = 0x40
	for i in 0 ..< n {
		r := splitmix64(&rng)
		step := i8(i32(r & 7) - 3)
		if (r & 31) == 0 {
			cur = u8((r >> 8) & 0x7F)
		} else {
			cur = u8((i32(cur) + i32(step)) & 0x7F)
		}
		dst[i] = cur
	}
}

fill_skewed_events :: proc "contextless" (dst: []u8, n: u32) {
	rng: u64 = 0x94D049BB133111EB
	for i in 0 ..< n {
		r := splitmix64(&rng)
		b := r & 0xFF
		if b < 110 {
			dst[i] = '0' + u8((r >> 8) & 3)
		} else if b < 195 {
			dst[i] = ','
		} else if b < 235 {
			dst[i] = 'A' + u8((r >> 12) % 8)
		} else {
			dst[i] = u8((r >> 20) & 0xFF)
		}
	}
}
