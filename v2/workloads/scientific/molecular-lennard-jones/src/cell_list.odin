package main

import "core:math"

N_ATOMS :: 512
MAX_NB_PER_ATOM :: 112
MAX_CELLS_X :: 6
MAX_CELLS_Y :: 6
MAX_CELLS_Z :: 10
MAX_CELLS :: MAX_CELLS_X * MAX_CELLS_Y * MAX_CELLS_Z

RCUT :: 2.5
RSKIN :: 2.85
RCUT2 :: RCUT * RCUT
RSKIN2 :: RSKIN * RSKIN

SimBox :: struct {
	lx, ly, lz:             f64,
	inv_lx, inv_ly, inv_lz: f64,
	nx, ny, nz:             int,
	n_cells:                int,
	cell_head:              [MAX_CELLS]i32,
	atom_next:              [N_ATOMS]i32,
	nb_count:               [N_ATOMS]i32,
	nb_list:                [N_ATOMS * MAX_NB_PER_ATOM]i32,
	ref_pos:                [N_ATOMS][4]f64,
	rebuilds:               i32,
}

wrap_coord :: proc "contextless" (v, l, inv_l: f64) -> f64 {
	r := v - l * math.floor(v * inv_l)
	if r >= l {
		r -= l
	} else if r < 0.0 {
		r += l
	}
	return r
}

init_cell_grid :: proc "contextless" (box: ^SimBox, lx, ly, lz: f64) {
	box.lx = lx
	box.ly = ly
	box.lz = lz
	box.inv_lx = 1.0 / lx
	box.inv_ly = 1.0 / ly
	box.inv_lz = 1.0 / lz

	nx := int(math.floor(lx / RSKIN))
	ny := int(math.floor(ly / RSKIN))
	nz := int(math.floor(lz / RSKIN))
	if nx < 1 { nx = 1 } else if nx > MAX_CELLS_X { nx = MAX_CELLS_X }
	if ny < 1 { ny = 1 } else if ny > MAX_CELLS_Y { ny = MAX_CELLS_Y }
	if nz < 1 { nz = 1 } else if nz > MAX_CELLS_Z { nz = MAX_CELLS_Z }
	box.nx = nx
	box.ny = ny
	box.nz = nz
	box.n_cells = nx * ny * nz
	box.rebuilds = 0
}

build_cell_and_verlet_lists :: proc "contextless" (
	box: ^SimBox,
	pos: ^[N_ATOMS][4]f64,
) {
	box.rebuilds += 1
	for c := 0; c < box.n_cells; c += 1 {
		box.cell_head[c] = -1
	}

	nx := box.nx
	ny := box.ny
	nz := box.nz
	cx_inv := f64(nx) * box.inv_lx
	cy_inv := f64(ny) * box.inv_ly
	cz_inv := f64(nz) * box.inv_lz

	for i := 0; i < N_ATOMS; i += 1 {
		px := wrap_coord(pos[i][0], box.lx, box.inv_lx)
		py := wrap_coord(pos[i][1], box.ly, box.inv_ly)
		pz := wrap_coord(pos[i][2], box.lz, box.inv_lz)
		pos[i][0] = px
		pos[i][1] = py
		pos[i][2] = pz
		box.ref_pos[i] = pos[i]

		ix := int(px * cx_inv)
		iy := int(py * cy_inv)
		iz := int(pz * cz_inv)
		if ix >= nx { ix = nx - 1 }
		if iy >= ny { iy = ny - 1 }
		if iz >= nz { iz = nz - 1 }
		c_idx := (iz * ny + iy) * nx + ix
		box.atom_next[i] = box.cell_head[c_idx]
		box.cell_head[c_idx] = i32(i)
		box.nb_count[i] = 0
	}

	// Build j > i Verlet neighbor list by visiting the 27 periodic neighbor cells
	// (if nx <= 2, wrap modulo avoids double-counting distinct cell indices).
	for iz := 0; iz < nz; iz += 1 {
		for iy := 0; iy < ny; iy += 1 {
			for ix := 0; ix < nx; ix += 1 {
				c_i := (iz * ny + iy) * nx + ix
				i := box.cell_head[c_i]
				for i >= 0 {
					pi := pos[i]
					base := int(i) * MAX_NB_PER_ATOM
					cnt := int(box.nb_count[i])

					for dz := -1; dz <= 1; dz += 1 {
						jz := (iz + dz + nz) % nz
						if nz == 2 && dz == -1 { continue }
						for dy := -1; dy <= 1; dy += 1 {
							jy := (iy + dy + ny) % ny
							if ny == 2 && dy == -1 { continue }
							for dx := -1; dx <= 1; dx += 1 {
								jx := (ix + dx + nx) % nx
								if nx == 2 && dx == -1 { continue }
								c_j := (jz * ny + jy) * nx + jx
								j := box.cell_head[c_j]
								for j >= 0 {
									if j > i {
										pj := pos[j]
										rx := pj[0] - pi[0]
										ry := pj[1] - pi[1]
										rz := pj[2] - pi[2]
										rx -= box.lx * math.round(rx * box.inv_lx)
										ry -= box.ly * math.round(ry * box.inv_ly)
										rz -= box.lz * math.round(rz * box.inv_lz)
										r2 := rx * rx + ry * ry + rz * rz
										if r2 < RSKIN2 && cnt < MAX_NB_PER_ATOM {
											box.nb_list[base + cnt] = j
											cnt += 1
										}
									}
									j = box.atom_next[j]
								}
							}
						}
					}

					box.nb_count[i] = i32(cnt)
					i = box.atom_next[i]
				}
			}
		}
	}
}

needs_verlet_rebuild :: proc "contextless" (box: ^SimBox, pos: ^[N_ATOMS][4]f64) -> bool {
	max_disp2 := 0.0
	half_skin := 0.5 * (RSKIN - RCUT)
	thresh2 := half_skin * half_skin
	for i := 0; i < N_ATOMS; i += 1 {
		dx := pos[i][0] - box.ref_pos[i][0]
		dy := pos[i][1] - box.ref_pos[i][1]
		dz := pos[i][2] - box.ref_pos[i][2]
		dx -= box.lx * math.round(dx * box.inv_lx)
		dy -= box.ly * math.round(dy * box.inv_ly)
		dz -= box.lz * math.round(dz * box.inv_lz)
		d2 := dx * dx + dy * dy + dz * dz
		if d2 > max_disp2 {
			max_disp2 = d2
		}
	}
	return max_disp2 > thresh2
}
