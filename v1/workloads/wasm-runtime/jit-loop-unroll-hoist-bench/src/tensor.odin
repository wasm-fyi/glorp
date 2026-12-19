package main

TENSOR_D :: 20
TENSOR_H :: 20
TENSOR_W :: 24
TENSOR_LEN :: TENSOR_D * TENSOR_H * TENSOR_W

Tensor3D :: struct {
	data: [TENSOR_LEN]f32,
	d:    int,
	h:    int,
	w:    int,
}

g_ten_a: Tensor3D
g_ten_b: Tensor3D
g_ten_c: Tensor3D

init_tensors :: proc "contextless" (seed: u32) {
	g_ten_a.d = TENSOR_D
	g_ten_a.h = TENSOR_H
	g_ten_a.w = TENSOR_W
	g_ten_b = g_ten_a
	g_ten_c = g_ten_a

	s := seed
	plane := TENSOR_H * TENSOR_W
	for z := 0; z < TENSOR_D; z += 1 {
		z_off := z * plane
		for y := 0; y < TENSOR_H; y += 1 {
			row_off := z_off + y * TENSOR_W
			for x := 0; x < TENSOR_W; x += 1 {
				s = s * 1664525 + 1013904223
				v := f32(i32(s >> 20) - 2048) * 0.001
				idx := row_off + x
				g_ten_a.data[idx] = v
				g_ten_b.data[idx] = v * 0.5 + f32(z - y + x) * 0.01
				g_ten_c.data[idx] = 0.0
			}
		}
	}
}

// Triply-nested 3D 7-point stencil with invariant stride predicates & bounds checks
stencil_3d_pass :: proc "contextless" (src: ^Tensor3D, dst: ^Tensor3D, alpha: f32, beta: f32) -> bool {
	d := src.d
	h := src.h
	w := src.w
	if d < 3 || h < 3 || w < 3 {
		return false
	}
	plane := h * w
	total := d * plane
	if total > TENSOR_LEN || dst.d != d || dst.h != h || dst.w != w {
		return false
	}

	// Loop-invariant coefficients
	c_center := 1.0 - 6.0 * alpha
	c_diag := beta * 0.125

	for z := 1; z < d - 1; z += 1 {
		z_off := z * plane
		if z_off - plane < 0 || z_off + plane + plane > total {
			return false
		}
		for y := 1; y < h - 1; y += 1 {
			row := z_off + y * w
			// Invariant inner bounds predicate for the entire x-row
			if row - plane < 0 || row + plane + w >= total {
				return false
			}
			for x := 1; x < w - 1; x += 1 {
				idx := row + x
				center := src.data[idx]
				neigh_x := src.data[idx - 1] + src.data[idx + 1]
				neigh_y := src.data[idx - w] + src.data[idx + w]
				neigh_z := src.data[idx - plane] + src.data[idx + plane]
				diag := src.data[idx - w - 1] + src.data[idx + w + 1]
				dst.data[idx] = center * c_center + (neigh_x + neigh_y + neigh_z) * alpha + diag * c_diag
			}
		}
	}
	return true
}

// Triply-nested tensor contraction with 4-way unrollable inner accumulators
// and strength-reduced row pointers.
tensor_contract_3d :: proc "contextless" (a: ^Tensor3D, b: ^Tensor3D, out: ^Tensor3D, scale: f32) -> (f64, bool) {
	d := a.d
	h := a.h
	w := a.w
	if w % 4 != 0 || d != b.d || h != b.h || w != b.w {
		return 0.0, false
	}
	plane := h * w
	total := d * plane
	if total > TENSOR_LEN {
		return 0.0, false
	}

	grand_sum: f64 = 0.0
	for z := 0; z < d; z += 1 {
		z_off := z * plane
		if z_off + plane > total {
			return 0.0, false
		}
		for y := 0; y < h; y += 1 {
			row_a := z_off + y * w
			row_b := ((d - 1 - z) * plane) + ((h - 1 - y) * w)
			if row_a + w > total || row_b + w > total {
				return 0.0, false
			}

			acc0: f32 = 0.0
			acc1: f32 = 0.0
			acc2: f32 = 0.0
			acc3: f32 = 0.0

			for x := 0; x < w; x += 4 {
				ia := row_a + x
				ib := row_b + x
				p0 := a.data[ia] * b.data[ib]
				p1 := a.data[ia + 1] * b.data[ib + 1]
				p2 := a.data[ia + 2] * b.data[ib + 2]
				p3 := a.data[ia + 3] * b.data[ib + 3]
				acc0 += p0
				acc1 += p1
				acc2 += p2
				acc3 += p3
				out.data[ia] = p0 * scale
				out.data[ia + 1] = p1 * scale
				out.data[ia + 2] = p2 * scale
				out.data[ia + 3] = p3 * scale
			}

			row_sum := (acc0 + acc1) + (acc2 + acc3)
			grand_sum += f64(row_sum)
		}
	}
	return grand_sum, true
}
