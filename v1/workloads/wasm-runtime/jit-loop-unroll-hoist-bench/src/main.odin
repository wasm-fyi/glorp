package main

fnv64 :: proc "contextless" (h: u64, v: u64) -> u64 {
	return (h ~ v) * 1099511628211
}

quant_f64 :: proc "contextless" (h: u64, v: f64) -> u64 {
	q := i64(v * 65536.0 + (v >= 0.0 ? 0.5 : -0.5))
	return fnv64(h, u64(q))
}

verify_tensor_kat :: proc "contextless" () -> bool {
	init_tensors(0x11223344)
	// Constant field test: stencil with beta=0 preserves constant value 1.0 at interior points
	for i := 0; i < TENSOR_LEN; i += 1 {
		g_ten_a.data[i] = 1.0
		g_ten_b.data[i] = 0.0
	}
	if !stencil_3d_pass(&g_ten_a, &g_ten_b, 0.125, 0.0) {
		return false
	}
	mid := (10 * TENSOR_H + 10) * TENSOR_W + 12
	diff := g_ten_b.data[mid] - 1.0
	if diff < -1e-5 || diff > 1e-5 {
		return false
	}
	return true
}

@(export)
benchmark :: proc "c" () -> u64 {
	if !verify_tensor_kat() {
		return 0xDEAD0001
	}

	init_tensors(0x9E3779B9)
	h: u64 = 14695981039346656037

	for pass := 0; pass < 6; pass += 1 {
		if (pass & 1) == 0 {
			if !stencil_3d_pass(&g_ten_a, &g_ten_b, 0.0625, 0.03125) {
				return 0xDEAD0002
			}
			s, ok := tensor_contract_3d(&g_ten_b, &g_ten_a, &g_ten_c, 0.25)
			if !ok do return 0xDEAD0003
			h = quant_f64(h, s)
		} else {
			if !stencil_3d_pass(&g_ten_b, &g_ten_a, 0.0625, 0.03125) {
				return 0xDEAD0004
			}
			s, ok := tensor_contract_3d(&g_ten_a, &g_ten_b, &g_ten_c, 0.25)
			if !ok do return 0xDEAD0005
			h = quant_f64(h, s)
		}
	}

	for i := 0; i < TENSOR_LEN; i += 17 {
		v := g_ten_c.data[i]
		q := i64(f64(v) * 1048576.0 + (v >= 0.0 ? 0.5 : -0.5))
		h = fnv64(h, u64(q))
	}

	return h
}
