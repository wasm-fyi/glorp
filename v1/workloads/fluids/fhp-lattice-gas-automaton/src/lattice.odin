package main

GRID_W :: 96
GRID_H :: 48
GRID_N :: GRID_W * GRID_H
SOLID_BIT :: u8(0x80)

Lattice :: struct {
	a:     [GRID_N]u8,
	b:     [GRID_N]u8,
	solid: [GRID_N]u8,
}

splitmix64 :: proc "contextless" (state: ^u64) -> u64 {
	state^ += 0x9e3779b97f4a7c15
	z := state^
	z = (z ~ (z >> 30)) * 0xbf58476d1ce4e5b9
	z = (z ~ (z >> 27)) * 0x94d049bb133111eb
	return z ~ (z >> 31)
}

lattice_init_periodic :: proc "contextless" (lat: ^Lattice, seed: u64) {
	rng := seed
	for y := 0; y < GRID_H; y += 1 {
		for x := 0; x < GRID_W; x += 1 {
			idx := y * GRID_W + x
			lat.solid[idx] = 0
			r := splitmix64(&rng)
			// Shear layer: upper half flows East, lower half flows West + rest particles
			st: u8 = u8(r & 0x7F)
			if y < GRID_H / 2 {
				st = (st & 0x40) | 0x01 | (u8((r >> 8) & 1) << 1) | (u8((r >> 9) & 1) << 5)
			} else {
				st = (st & 0x40) | 0x08 | (u8((r >> 10) & 1) << 2) | (u8((r >> 11) & 1) << 4)
			}
			lat.a[idx] = st
			lat.b[idx] = 0
		}
	}
}

lattice_init_channel :: proc "contextless" (lat: ^Lattice, seed: u64) {
	rng := seed
	cx := GRID_W / 4
	cy := GRID_H / 2
	r2 := 5 * 5

	for y := 0; y < GRID_H; y += 1 {
		for x := 0; x < GRID_W; x += 1 {
			idx := y * GRID_W + x
			dx := x - cx
			dy := y - cy
			is_solid := (y == 0) || (y == GRID_H - 1) || (dx * dx + dy * dy <= r2)
			if is_solid {
				lat.solid[idx] = 1
				lat.a[idx] = SOLID_BIT
			} else {
				lat.solid[idx] = 0
				r := splitmix64(&rng)
				// Seed fluid with rightward bias + thermal background
				st: u8 = u8(r & 0x47) | 0x01
				if (r & 0x300) != 0 do st |= 0x20
				lat.a[idx] = st
			}
			lat.b[idx] = 0
		}
	}
}

// Compute hexagonal neighbor coordinate for direction d in 0..5
hex_neighbor :: proc "contextless" (x, y: int, d: u32) -> (int, int) {
	odd := y & 1
	nx := x
	ny := y
	switch d {
	case 0: // East
		nx = x + 1
	case 1: // NE
		nx = x + odd
		ny = y - 1
	case 2: // NW
		nx = x - (1 - odd)
		ny = y - 1
	case 3: // West
		nx = x - 1
	case 4: // SW
		nx = x - (1 - odd)
		ny = y + 1
	case 5: // SE
		nx = x + odd
		ny = y + 1
	}
	if nx >= GRID_W do nx -= GRID_W
	if nx < 0 do nx += GRID_W
	if ny >= GRID_H do ny -= GRID_H
	if ny < 0 do ny += GRID_H
	return nx, ny
}

lattice_step :: proc "contextless" (lat: ^Lattice, luts: ^Lut_Pair, step_idx: int, force_inflow: bool, rng: ^u64) {
	// 1. Collision + bounce-back reflection on solid nodes
	for y := 0; y < GRID_H; y += 1 {
		for x := 0; x < GRID_W; x += 1 {
			idx := y * GRID_W + x
			if lat.solid[idx] != 0 {
				// No-slip bounce-back: flip opposite directions (d <-> (d + 3) % 6)
				s := lat.a[idx] & 0x3F
				flipped := ((s & 0x07) << 3) | ((s >> 3) & 0x07)
				lat.a[idx] = flipped | (lat.a[idx] & 0x40)
				lat.b[idx] = 0
				continue
			}

			st := lat.a[idx] & 0x7F
			if force_inflow && x < 2 {
				// Poiseuille body-force along +x: convert leftward to rightward particles
				r := splitmix64(rng)
				if (r & 3) == 0 && (st & 0x08) != 0 && (st & 0x01) == 0 {
					st = (st & ~u8(0x08)) | u8(0x01)
				}
			}
			parity := (x + y + step_idx) & 1
			lat.a[idx] = parity == 0 ? luts.even[st] : luts.odd[st]
			lat.b[idx] = 0
		}
	}

	// 2. Streaming to hexagonal neighbors
	for y := 0; y < GRID_H; y += 1 {
		for x := 0; x < GRID_W; x += 1 {
			idx := y * GRID_W + x
			st := lat.a[idx]
			// Rest particle stays at node (only if fluid)
			if lat.solid[idx] == 0 {
				lat.b[idx] |= (st & 0x40)
			}
			for d: u32 = 0; d < 6; d += 1 {
				if ((u32(st) >> d) & 1) != 0 {
					nx, ny := hex_neighbor(x, y, d)
					nidx := ny * GRID_W + nx
					lat.b[nidx] |= u8(1 << d)
				}
			}
		}
	}

	for i := 0; i < GRID_N; i += 1 {
		lat.a[i] = lat.b[i]
	}
}

lattice_totals :: proc "contextless" (lat: ^Lattice) -> (u64, i64, i64) {
	mass: u64 = 0
	px_tot: i64 = 0
	py_tot: i64 = 0
	for i := 0; i < GRID_N; i += 1 {
		st := lat.a[i] & 0x7F
		mass += u64(state_mass(st))
		px, py := state_momentum(st)
		px_tot += i64(px)
		py_tot += i64(py)
	}
	return mass, px_tot, py_tot
}
