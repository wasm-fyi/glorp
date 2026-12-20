package main

fnv1a64_f64 :: proc "contextless" (h: u64, v: f64) -> u64 {
	bits := transmute(u64)v
	acc := h ~ bits
	return acc * 0x100000001b3
}

@(export)
benchmark :: proc "c" () -> u64 {
	checksum: u64 = 0xcbf29ce484222325

	// Pass 1: Perona-Malik Model 1 (exponential edge-stopping conductance)
	init_shock_field(0.42)
	m0 := field_mass()
	mse0 := field_noise_mse()
	for _ in 0..<35 {
		perona_malik_step(0.65, 0.20, true)
	}
	m1 := field_mass()
	mse1 := field_noise_mse()
	grad1 := max_shock_gradient()

	dm1 := m1 - m0
	if dm1 < 0.0 do dm1 = -dm1
	if dm1 > 1e-8 || mse1 >= mse0 || grad1 < 1.8 {
		return 0xDEAD000100000001
	}

	for i in 0..<GRID_N {
		checksum = fnv1a64_f64(checksum, g_field[i])
	}

	// Pass 2: Perona-Malik Model 2 (rational Cauchy conductance)
	init_shock_field(0.42)
	m2_0 := field_mass()
	mse2_0 := field_noise_mse()
	for _ in 0..<35 {
		perona_malik_step(0.55, 0.20, false)
	}
	m2_1 := field_mass()
	mse2_1 := field_noise_mse()
	grad2 := max_shock_gradient()

	dm2 := m2_1 - m2_0
	if dm2 < 0.0 do dm2 = -dm2
	if dm2 > 1e-8 || mse2_1 >= mse2_0 || grad2 < 1.8 {
		return 0xDEAD000100000002
	}

	for i in 0..<GRID_N {
		checksum = fnv1a64_f64(checksum, g_field[i])
	}
	checksum = fnv1a64_f64(checksum, mse1)
	checksum = fnv1a64_f64(checksum, mse2_1)

	return checksum
}
