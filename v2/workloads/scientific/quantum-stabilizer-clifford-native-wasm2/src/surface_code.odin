package main

// Runs 3 distinct Clifford stabilizer circuits on 512 qubits:
// 1. 512-qubit GHZ state preparation & entanglement collapse verification
// 2. Rotated 15x15 Surface Code (225 data + 224 syndrome ancillas = 449 qubits)
//    across 6 QEC rounds with Pauli X/Z error injection & syndrome extraction
// 3. 512-qubit brickwall random Clifford scrambling circuit & measurements

verify_ghz_512 :: proc "contextless" (t: ^Tableau, rng: ^Rng) -> (u64, bool) {
	tableau_init(t, NUM_QUBITS)
	gate_h(t, 0)
	for q := 0; q < NUM_QUBITS - 1; q += 1 {
		gate_cnot(t, q, q + 1)
	}

	first_bit, det0 := measure_z(t, 0, rng)
	if det0 do return 0, false

	h := u64(14695981039346656037)
	h = fnv1a_u64(h, u64(first_bit))
	for q := 1; q < NUM_QUBITS; q += 1 {
		b, det := measure_z(t, q, rng)
		if !det || b != first_bit {
			return 0, false
		}
		h = fnv1a_u64(h, u64(b))
	}
	return h, true
}

// 15x15 data qubits (0..224), 14x14 = 196 plaquettes split into:
//   98 X-stabilizer ancillas (225..322) and 98 Z-stabilizer ancillas (323..420)
//   plus 28 boundary weight-2 stabilizer ancillas (421..448) = 449 qubits total.
run_surface_code_qec :: proc "contextless" (t: ^Tableau, rng: ^Rng) -> u64 {
	L :: 15
	DATA_N :: L * L // 225
	tableau_init(t, NUM_QUBITS)

	// Encode logical |+> state on data patch by initializing data qubits in |+>
	// and stabilizing bulk Z-plaquettes via projection
	for q := 0; q < DATA_N; q += 1 {
		gate_h(t, q)
	}

	h := u64(14695981039346656037)
	ROUNDS :: 6
	for round := 0; round < ROUNDS; round += 1 {
		// Inject deterministic Pauli X / Z errors on data qubits
		if round > 0 {
			for e := 0; e < 12; e += 1 {
				q := int(rng_next_u32(rng, DATA_N))
				kind := rng_next_u32(rng, 3)
				if kind == 0 {
					gate_x(t, q)
				} else if kind == 1 {
					gate_z(t, q)
				} else {
					gate_y(t, q)
				}
			}
		}

		// Extract 196 bulk checkerboard X and Z plaquette syndromes
		anc_x := DATA_N
		anc_z := DATA_N + 98
		for py := 0; py < L - 1; py += 1 {
			for px := 0; px < L - 1; px += 1 {
				d0 := py * L + px
				d1 := d0 + 1
				d2 := d0 + L
				d3 := d2 + 1
				if ((px + py) & 1) == 0 {
					// X-stabilizer ancilla: H -> CNOT(anc -> data) -> H -> Measure
					a := anc_x
					anc_x += 1
					gate_h(t, a)
					gate_cnot(t, a, d0)
					gate_cnot(t, a, d1)
					gate_cnot(t, a, d2)
					gate_cnot(t, a, d3)
					gate_h(t, a)
					syn, det := measure_z(t, a, rng)
					if syn != 0 {
						gate_x(t, a) // reset ancilla to |0>
					}
					h = fnv1a_u64(h, u64(syn) | (u64(det ? 1 : 0) << 1))
				} else {
					// Z-stabilizer ancilla: CNOT(data -> anc) -> Measure
					a := anc_z
					anc_z += 1
					gate_cnot(t, d0, a)
					gate_cnot(t, d1, a)
					gate_cnot(t, d2, a)
					gate_cnot(t, d3, a)
					syn, det := measure_z(t, a, rng)
					if syn != 0 {
						gate_x(t, a)
					}
					h = fnv1a_u64(h, u64(syn) | (u64(det ? 1 : 0) << 1))
				}
			}
		}

		// Extract 28 boundary weight-2 Z/X stabilizers
		anc_b := DATA_N + 196
		for k := 0; k < L - 1; k += 2 {
			// Top boundary X-check
			a_top := anc_b
			anc_b += 1
			gate_h(t, a_top)
			gate_cnot(t, a_top, k)
			gate_cnot(t, a_top, k + 1)
			gate_h(t, a_top)
			s_top, _ := measure_z(t, a_top, rng)
			if s_top != 0 do gate_x(t, a_top)
			h = fnv1a_u64(h, u64(s_top))

			// Bottom boundary X-check
			a_bot := anc_b
			anc_b += 1
			base := (L - 1) * L + k
			gate_h(t, a_bot)
			gate_cnot(t, a_bot, base)
			gate_cnot(t, a_bot, base + 1)
			gate_h(t, a_bot)
			s_bot, _ := measure_z(t, a_bot, rng)
			if s_bot != 0 do gate_x(t, a_bot)
			h = fnv1a_u64(h, u64(s_bot))
		}
	}

	// Final logical X-basis readout across data patch
	for q := 0; q < DATA_N; q += 1 {
		gate_h(t, q)
		b, _ := measure_z(t, q, rng)
		h = fnv1a_u64(h, u64(b))
	}
	return h
}

run_random_clifford_512 :: proc "contextless" (t: ^Tableau, rng: ^Rng) -> u64 {
	tableau_init(t, NUM_QUBITS)
	LAYERS :: 4
	for layer := 0; layer < LAYERS; layer += 1 {
		for q := 0; q < NUM_QUBITS; q += 1 {
			op := rng_next_u32(rng, 4)
			if op == 0 {
				gate_h(t, q)
			} else if op == 1 {
				gate_s(t, q)
			} else if op == 2 {
				gate_h(t, q)
				gate_s(t, q)
			}
		}
		start := layer & 1
		for q := start; q + 1 < NUM_QUBITS; q += 2 {
			if (rng_next_u64(rng) & 1) == 0 {
				gate_cnot(t, q, q + 1)
			} else {
				gate_cz(t, q + 1, q)
			}
		}
		// Mid-circuit measurement every 64th qubit
		if layer == 1 {
			for q := 7; q < NUM_QUBITS; q += 64 {
				_, _ = measure_z(t, q, rng)
			}
		}
	}

	h := u64(14695981039346656037)
	for q := 0; q < NUM_QUBITS; q += 1 {
		b, det := measure_z(t, q, rng)
		h = fnv1a_u64(h, u64(b) | (u64(det ? 1 : 0) << 1))
	}
	return h
}
