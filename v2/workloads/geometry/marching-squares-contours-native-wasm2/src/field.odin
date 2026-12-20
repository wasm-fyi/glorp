package main

MAX_GRID :: 128

// Deterministic integer/fixed-point polynomial & metaball heightfields (exact across all engines)
// Values stored in f64; generated purely from exact rational polynomials and Gauss-like rational kernels
// so zero libm trig imports are needed!

generate_metaball_field :: proc "contextless" (field: []f64, w: int, h: int, seed: u64) {
	// 8 deterministic metaball centers inside the domain (leaving 0-value border so loops close!)
	cx := [8]f64{0.28, 0.71, 0.45, 0.62, 0.33, 0.55, 0.76, 0.24}
	cy := [8]f64{0.31, 0.29, 0.54, 0.72, 0.68, 0.38, 0.61, 0.48}
	wt := [8]f64{1.25, 1.05, 1.40, 0.95, 1.15, -0.75, 0.85, 0.90}

	phase := f64(seed & 15) * 0.008
	inv_w := 1.0 / f64(w - 1)
	inv_h := 1.0 / f64(h - 1)

	for y := 0; y < h; y += 1 {
		ny := f64(y) * inv_h
		// Smooth border window 16 * nx*(1-nx)*ny*(1-ny) clamps boundary to 0
		wy := 4.0 * ny * (1.0 - ny)
		for x := 0; x < w; x += 1 {
			nx := f64(x) * inv_w
			wx := 4.0 * nx * (1.0 - nx)
			border := wx * wy
			sum: f64 = 0.0
			for k := 0; k < 8; k += 1 {
				dx := nx - (cx[k] + phase * f64(k - 3))
				dy := ny - (cy[k] - phase * f64(k - 4))
				r2 := dx * dx + dy * dy + 0.012
				sum += wt[k] / (1.0 + 36.0 * r2 + 240.0 * r2 * r2)
			}
			field[y * w + x] = sum * border
		}
	}
}

generate_saddle_lattice :: proc "contextless" (field: []f64, w: int, h: int) {
	// Checkerboard of positive peaks & negative valleys producing many ambiguous saddle cells (cases 5 & 10)
	inv_w := 1.0 / f64(w - 1)
	inv_h := 1.0 / f64(h - 1)
	for y := 0; y < h; y += 1 {
		ny := f64(y) * inv_h
		wy := 4.0 * ny * (1.0 - ny)
		// Triangle wave in y
		ty := ny * 6.0
		iy := int(ty)
		fy := ty - f64(iy)
		sy := (iy & 1) == 0 ? (2.0 * fy - 1.0) : (1.0 - 2.0 * fy)
		for x := 0; x < w; x += 1 {
			nx := f64(x) * inv_w
			wx := 4.0 * nx * (1.0 - nx)
			tx := nx * 6.0
			ix := int(tx)
			fx := tx - f64(ix)
			sx := (ix & 1) == 0 ? (2.0 * fx - 1.0) : (1.0 - 2.0 * fx)

			// Smooth cubic shaping of triangle waves + gentle radial bias
			px := sx * (1.5 - 0.5 * sx * sx)
			py := sy * (1.5 - 0.5 * sy * sy)
			rx := nx - 0.5
			ry := ny - 0.5
			radial := 0.35 * (1.0 - 3.0 * (rx * rx + ry * ry))
			field[y * w + x] = (px * py + radial) * wx * wy
		}
	}
}
