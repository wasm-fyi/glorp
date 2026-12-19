package main

fnv1a64_u64 :: proc "contextless" (h: u64, v: u64) -> u64 {
	acc := h
	for s: u32 = 0; s < 64; s += 8 {
		acc ~= (v >> s) & 0xFF
		acc *= 1099511628211
	}
	return acc
}

g_luts: Lut_Pair
g_lat: Lattice

@(export)
benchmark :: proc "c" () -> u64 {
	build_fhp3_lut(&g_luts)
	if !verify_lut_conservation(&g_luts) do return 0xDEAD0001

	h: u64 = 14695981039346656037
	rng: u64 = 0x517cc1b727220a95

	// 1. Periodic shear-layer simulation: verify EXACT mass and momentum conservation
	lattice_init_periodic(&g_lat, 0x123456789ABCDEF0)
	m0, px0, py0 := lattice_totals(&g_lat)
	for step := 0; step < 48; step += 1 {
		lattice_step(&g_lat, &g_luts, step, false, &rng)
	}
	m1, px1, py1 := lattice_totals(&g_lat)
	if m0 != m1 || px0 != px1 || py0 != py1 {
		return 0xDEAD0002
	}
	h = fnv1a64_u64(h, m1)
	h = fnv1a64_u64(h, u64(px1))
	h = fnv1a64_u64(h, u64(py1))

	// 2. Cylinder wake channel simulation with no-slip bounce-back + inflow forcing
	lattice_init_channel(&g_lat, 0xFEDCBA9876543210)
	for step := 0; step < 80; step += 1 {
		lattice_step(&g_lat, &g_luts, step, true, &rng)
		if (step & 15) == 15 {
			mc, pxc, pyc := lattice_totals(&g_lat)
			h = fnv1a64_u64(h, mc)
			h = fnv1a64_u64(h, u64(pxc))
			h = fnv1a64_u64(h, u64(pyc))
		}
	}

	// Coarse-grain 8x8 blocks to measure macroscopic hydrodynamic velocity & vorticity
	BW :: 8
	BH :: 8
	CW :: GRID_W / BW
	CH :: GRID_H / BH
	ux_blk: [CW * CH]i64
	uy_blk: [CW * CH]i64

	for by := 0; by < CH; by += 1 {
		for bx := 0; bx < CW; bx += 1 {
			sx: i64 = 0
			sy: i64 = 0
			for dy := 0; dy < BH; dy += 1 {
				for dx := 0; dx < BW; dx += 1 {
					idx := (by * BH + dy) * GRID_W + (bx * BW + dx)
					if g_lat.solid[idx] == 0 {
						px, py := state_momentum(g_lat.a[idx] & 0x7F)
						sx += i64(px)
						sy += i64(py)
					}
				}
			}
			bidx := by * CW + bx
			ux_blk[bidx] = sx
			uy_blk[bidx] = sy
			h = fnv1a64_u64(h, u64(sx))
			h = fnv1a64_u64(h, u64(sy))
		}
	}

	// Discrete vorticity sum in the cylinder wake
	vort_energy: u64 = 0
	for by := 1; by < CH - 1; by += 1 {
		for bx := 1; bx < CW - 1; bx += 1 {
			duy_dx := uy_blk[by * CW + (bx + 1)] - uy_blk[by * CW + (bx - 1)]
			dux_dy := ux_blk[(by + 1) * CW + bx] - ux_blk[(by - 1) * CW + bx]
			v := duy_dx - dux_dy
			vort_energy += u64(v * v)
		}
	}
	h = fnv1a64_u64(h, vort_energy)

	return h
}
