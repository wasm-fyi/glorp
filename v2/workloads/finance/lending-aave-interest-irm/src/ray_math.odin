package main

WAD :: u128(1_000_000_000_000_000_000)
RAY :: u128(1_000_000_000_000_000_000_000_000_000)
HALF_WAD :: WAD / 2
HALF_RAY :: RAY / 2
WAD_RAY_RATIO :: u128(1_000_000_000)
HALF_WAD_RAY :: WAD_RAY_RATIO / 2
SECONDS_PER_YEAR :: u128(31_536_000)
BPS_BASE :: u128(10_000)

// Exact 256-bit (hi, lo) = a * b
mul_u128_wide :: proc "contextless" (a, b: u128) -> (hi: u128, lo: u128) {
	a_lo := u128(u64(a))
	a_hi := u128(u64(a >> 64))
	b_lo := u128(u64(b))
	b_hi := u128(u64(b >> 64))

	p00 := a_lo * b_lo
	p01 := a_lo * b_hi
	p10 := a_hi * b_lo
	p11 := a_hi * b_hi

	mid := (p00 >> 64) + u128(u64(p01)) + u128(u64(p10))
	lo = (p00 & 0xFFFF_FFFF_FFFF_FFFF) | (mid << 64)
	hi = p11 + (p01 >> 64) + (p10 >> 64) + (mid >> 64)
	return
}

// Exact 256-bit half-up rounded mulDiv: (a * b + d/2) / d
mul_div_round :: proc "contextless" (a, b, d: u128) -> u128 {
	if a == 0 || b == 0 || d == 0 { return 0 }
	hi, lo := mul_u128_wide(a, b)
	half_d := d >> 1
	new_lo := lo + half_d
	if new_lo < lo {
		hi += 1
	}
	lo = new_lo

	// Fast path when product fits in u128
	if hi == 0 {
		return lo / d
	}

	// Shift-subtract division (hi, lo) / d
	rem := hi % d
	q: u128 = 0
	cur_lo := lo
	for i := 0; i < 128; i += 1 {
		msb_rem := rem >> 127
		rem = (rem << 1) | (cur_lo >> 127)
		cur_lo <<= 1
		q <<= 1
		if msb_rem != 0 || rem >= d {
			rem -= d
			q |= 1
		}
	}
	return q
}

ray_mul :: proc "contextless" (a, b: u128) -> u128 {
	return mul_div_round(a, b, RAY)
}

ray_div :: proc "contextless" (a, b: u128) -> u128 {
	return mul_div_round(a, RAY, b)
}

wad_mul :: proc "contextless" (a, b: u128) -> u128 {
	return mul_div_round(a, b, WAD)
}

wad_div :: proc "contextless" (a, b: u128) -> u128 {
	return mul_div_round(a, WAD, b)
}

wad_to_ray :: proc "contextless" (a: u128) -> u128 {
	return a * WAD_RAY_RATIO
}

ray_to_wad :: proc "contextless" (a: u128) -> u128 {
	return (a + HALF_WAD_RAY) / WAD_RAY_RATIO
}

// Aave v3 exact 3-term Taylor expansion for compounded interest over dt seconds
calculate_compounded_interest :: proc "contextless" (rate: u128, dt: u64) -> u128 {
	if dt == 0 || rate == 0 { return RAY }
	exp := u128(dt)
	exp_minus_one := exp - 1
	exp_minus_two := exp > 2 ? (exp - 2) : 0

	base_power_two := ray_mul(rate, rate) / (SECONDS_PER_YEAR * SECONDS_PER_YEAR)
	base_power_three := ray_mul(base_power_two, rate) / SECONDS_PER_YEAR

	second_term := (exp * exp_minus_one * base_power_two) / 2
	third_term := (exp * exp_minus_one * exp_minus_two * base_power_three) / 6

	return RAY + (rate * exp) / SECONDS_PER_YEAR + second_term + third_term
}

calculate_linear_interest :: proc "contextless" (rate: u128, dt: u64) -> u128 {
	if dt == 0 || rate == 0 { return RAY }
	return RAY + (rate * u128(dt)) / SECONDS_PER_YEAR
}
