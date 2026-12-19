package main

GRID_W :: 80
GRID_H :: 80
GRID_N :: GRID_W * GRID_H

g_field: [GRID_N]f64
g_next:  [GRID_N]f64
g_clean: [GRID_N]f64

splitmix64 :: proc "contextless" (state: ^u64) -> u64 {
	state^ += 0x9e3779b97f4a7c15
	z := state^
	z = (z ~ (z >> 30)) * 0xbf58476d1ce4e5b9
	z = (z ~ (z >> 27)) * 0x94d049bb133111eb
	return z ~ (z >> 31)
}

// Self-contained exp(-x) for x >= 0 (pure MVP, zero host imports)
exp_neg :: proc "contextless" (x: f64) -> f64 {
	if x <= 0.0 do return 1.0
	if x > 50.0 do return 0.0
	// Range reduction: exp(-x) = 2^(-k) * exp(-r), x = k*ln2 + r
	INV_LN2 :: 1.4426950408889634
	LN2_HI  :: 0.6931471805599453
	k := int(x * INV_LN2 + 0.5)
	r := -(x - f64(k) * LN2_HI)
	// Horner degree-7 polynomial for exp(r) on [-ln2/2, ln2/2]
	p := 1.0 + r * (1.0 + r * (0.5 + r * (0.16666666666666666 +
	     r * (0.041666666666666664 + r * (0.008333333333333333 +
	     r * (0.001388888888888889 + r * 0.0001984126984126984))))))
	// Scale by 2^(-k) via IEEE-754 exponent adjustment
	if k >= 1022 do return 0.0
	bits := u64(1023 - k) << 52
	scale := transmute(f64)bits
	return p * scale
}

init_shock_field :: proc "contextless" (noise_amp: f64) {
	rng: u64 = 0x5045524F4E413236
	for y in 0..<GRID_H {
		row := y * GRID_W
		for x in 0..<GRID_W {
			val := 1.0
			// Oblique shock discontinuity
			if f64(x) * 0.8 + f64(y) * 0.6 > 64.0 {
				val = 3.2
			}
			// Circular high-density bubble
			dx := f64(x) - 24.0
			dy := f64(y) - 24.0
			if dx*dx + dy*dy < 110.0 {
				val += 2.4
			}
			// Mach step corner
			if x >= 45 && x < 68 && y >= 10 && y < 30 {
				val += 1.5
			}
			g_clean[row + x] = val

			// Zero-mean pseudo-Gaussian noise (sum of 4 uniforms)
			acc: f64 = 0.0
			for _ in 0..<4 {
				u := splitmix64(&rng)
				acc += f64(u & 0xFFFF) / 65536.0 - 0.5
			}
			g_field[row + x] = val + noise_amp * acc
		}
	}
}

perona_malik_step :: proc "contextless" (k_param: f64, lambda: f64, use_exp: bool) {
	inv_k2 := 1.0 / (k_param * k_param)
	for y in 0..<GRID_H {
		row := y * GRID_W
		ym := y > 0 ? y - 1 : 0
		yp := y + 1 < GRID_H ? y + 1 : GRID_H - 1
		row_m := ym * GRID_W
		row_p := yp * GRID_W

		for x in 0..<GRID_W {
			xm := x > 0 ? x - 1 : 0
			xp := x + 1 < GRID_W ? x + 1 : GRID_W - 1

			c := g_field[row + x]
			dN := g_field[row_m + x] - c
			dS := g_field[row_p + x] - c
			dW := g_field[row + xm] - c
			dE := g_field[row + xp] - c

			cN, cS, cW, cE: f64
			if use_exp {
				cN = exp_neg((dN * dN) * inv_k2)
				cS = exp_neg((dS * dS) * inv_k2)
				cW = exp_neg((dW * dW) * inv_k2)
				cE = exp_neg((dE * dE) * inv_k2)
			} else {
				cN = 1.0 / (1.0 + (dN * dN) * inv_k2)
				cS = 1.0 / (1.0 + (dS * dS) * inv_k2)
				cW = 1.0 / (1.0 + (dW * dW) * inv_k2)
				cE = 1.0 / (1.0 + (dE * dE) * inv_k2)
			}

			g_next[row + x] = c + lambda * (cN*dN + cS*dS + cW*dW + cE*dE)
		}
	}
	for i in 0..<GRID_N {
		g_field[i] = g_next[i]
	}
}

field_mass :: proc "contextless" () -> f64 {
	sum: f64 = 0.0
	for i in 0..<GRID_N {
		sum += g_field[i]
	}
	return sum
}

field_noise_mse :: proc "contextless" () -> f64 {
	sum: f64 = 0.0
	for i in 0..<GRID_N {
		d := g_field[i] - g_clean[i]
		sum += d * d
	}
	return sum / f64(GRID_N)
}

max_shock_gradient :: proc "contextless" () -> f64 {
	max_g: f64 = 0.0
	for y in 1..<GRID_H-1 {
		row := y * GRID_W
		for x in 1..<GRID_W-1 {
			gx := g_field[row + x + 1] - g_field[row + x - 1]
			if gx < 0.0 do gx = -gx
			if gx > max_g do max_g = gx
		}
	}
	return max_g
}
