package main

import "base:intrinsics"

NUM_QUBITS :: 512
NUM_WORDS  :: 8     // 512 / 64
NUM_ROWS   :: 1025  // 2*n rows + 1 scratch row at index 1024

Tableau :: struct {
	x: [NUM_ROWS][NUM_WORDS]u64,
	z: [NUM_ROWS][NUM_WORDS]u64,
	r: [NUM_ROWS]u8,
	n: int,
}

g_tab: Tableau

tableau_init :: proc "contextless" (t: ^Tableau, n: int) {
	t.n = n
	for row := 0; row < 2 * n + 1; row += 1 {
		for w := 0; w < NUM_WORDS; w += 1 {
			t.x[row][w] = 0
			t.z[row][w] = 0
		}
		t.r[row] = 0
	}
	for i := 0; i < n; i += 1 {
		w := i >> 6
		bit := u64(1) << uint(i & 63)
		// Destabilizer i = X_i
		t.x[i][w] = bit
		// Stabilizer i = Z_i
		t.z[n + i][w] = bit
	}
}

get_bit :: proc "contextless" (words: ^[NUM_WORDS]u64, q: int) -> u64 {
	return (words[q >> 6] >> uint(q & 63)) & 1
}

set_bit :: proc "contextless" (words: ^[NUM_WORDS]u64, q: int, val: u64) {
	w := q >> 6
	mask := u64(1) << uint(q & 63)
	if val != 0 {
		words[w] |= mask
	} else {
		words[w] &= ~mask
	}
}

toggle_bit :: proc "contextless" (words: ^[NUM_WORDS]u64, q: int) {
	words[q >> 6] ~= u64(1) << uint(q & 63)
}

// SWAR bit-parallel Aaronson-Gottesman rowsum(h, i): sets row h = row h * row i
rowsum :: proc "contextless" (t: ^Tableau, h: int, i: int) {
	pos_sum: i32 = 0
	neg_sum: i32 = 0
	for w := 0; w < NUM_WORDS; w += 1 {
		x1 := t.x[i][w]
		z1 := t.z[i][w]
		x2 := t.x[h][w]
		z2 := t.z[h][w]

		// +1 cases of g(x1,z1,x2,z2)
		pos := (x1 & z1 & ~x2 & z2) | (x1 & ~z1 & x2 & z2) | (~x1 & z1 & x2 & ~z2)
		// -1 cases of g(x1,z1,x2,z2)
		neg := (x1 & z1 & x2 & ~z2) | (x1 & ~z1 & ~x2 & z2) | (~x1 & z1 & x2 & z2)

		pos_sum += i32(intrinsics.count_ones(pos))
		neg_sum += i32(intrinsics.count_ones(neg))

		t.x[h][w] = x2 ~ x1
		t.z[h][w] = z2 ~ z1
	}
	total := 2 * i32(t.r[h]) + 2 * i32(t.r[i]) + pos_sum - neg_sum
	t.r[h] = u8(((total & 3) >> 1) & 1)
}

gate_h :: proc "contextless" (t: ^Tableau, a: int) {
	w := a >> 6
	mask := u64(1) << uint(a & 63)
	sh := uint(a & 63)
	rows := 2 * t.n
	for i := 0; i < rows; i += 1 {
		xi := (t.x[i][w] >> sh) & 1
		zi := (t.z[i][w] >> sh) & 1
		t.r[i] ~= u8(xi & zi)
		if xi != zi {
			t.x[i][w] ~= mask
			t.z[i][w] ~= mask
		}
	}
}

gate_s :: proc "contextless" (t: ^Tableau, a: int) {
	w := a >> 6
	mask := u64(1) << uint(a & 63)
	sh := uint(a & 63)
	rows := 2 * t.n
	for i := 0; i < rows; i += 1 {
		xi := (t.x[i][w] >> sh) & 1
		zi := (t.z[i][w] >> sh) & 1
		t.r[i] ~= u8(xi & zi)
		if xi != 0 {
			t.z[i][w] ~= mask
		}
	}
}

gate_x :: proc "contextless" (t: ^Tableau, a: int) {
	w := a >> 6
	sh := uint(a & 63)
	rows := 2 * t.n
	for i := 0; i < rows; i += 1 {
		zi := (t.z[i][w] >> sh) & 1
		t.r[i] ~= u8(zi)
	}
}

gate_z :: proc "contextless" (t: ^Tableau, a: int) {
	w := a >> 6
	sh := uint(a & 63)
	rows := 2 * t.n
	for i := 0; i < rows; i += 1 {
		xi := (t.x[i][w] >> sh) & 1
		t.r[i] ~= u8(xi)
	}
}

gate_y :: proc "contextless" (t: ^Tableau, a: int) {
	w := a >> 6
	sh := uint(a & 63)
	rows := 2 * t.n
	for i := 0; i < rows; i += 1 {
		xi := (t.x[i][w] >> sh) & 1
		zi := (t.z[i][w] >> sh) & 1
		t.r[i] ~= u8(xi ~ zi)
	}
}

gate_cnot :: proc "contextless" (t: ^Tableau, ctrl: int, targ: int) {
	wc := ctrl >> 6
	wt := targ >> 6
	sc := uint(ctrl & 63)
	st := uint(targ & 63)
	mc := u64(1) << sc
	mt := u64(1) << st
	rows := 2 * t.n
	for i := 0; i < rows; i += 1 {
		xc := (t.x[i][wc] >> sc) & 1
		zc := (t.z[i][wc] >> sc) & 1
		xt := (t.x[i][wt] >> st) & 1
		zt := (t.z[i][wt] >> st) & 1
		t.r[i] ~= u8(xc & zt & (xt ~ zc ~ 1))
		if xc != 0 {
			t.x[i][wt] ~= mt
		}
		if zt != 0 {
			t.z[i][wc] ~= mc
		}
	}
}

gate_cz :: proc "contextless" (t: ^Tableau, a: int, b: int) {
	gate_h(t, b)
	gate_cnot(t, a, b)
	gate_h(t, b)
}

// Aaronson-Gottesman projective Z-basis measurement of qubit a.
// Returns outcome in {0, 1} and deterministic flag.
measure_z :: proc "contextless" (t: ^Tableau, a: int, rng: ^Rng) -> (outcome: u8, deterministic: bool) {
	n := t.n
	w := a >> 6
	sh := uint(a & 63)

	p := -1
	for i := n; i < 2 * n; i += 1 {
		if ((t.x[i][w] >> sh) & 1) != 0 {
			p = i
			break
		}
	}

	if p >= 0 {
		// Random measurement outcome: anticommutes with stabilizer p
		for i := 0; i < 2 * n; i += 1 {
			if i != p && (((t.x[i][w] >> sh) & 1) != 0) {
				rowsum(t, i, p)
			}
		}
		// Copy row p into destabilizer row p - n
		for k := 0; k < NUM_WORDS; k += 1 {
			t.x[p - n][k] = t.x[p][k]
			t.z[p - n][k] = t.z[p][k]
		}
		t.r[p - n] = t.r[p]

		// Set row p = +/- Z_a
		for k := 0; k < NUM_WORDS; k += 1 {
			t.x[p][k] = 0
			t.z[p][k] = 0
		}
		t.z[p][w] = u64(1) << sh
		out := rng_next_bit(rng)
		t.r[p] = out
		return out, false
	}

	// Deterministic outcome: compute using destabilizer rows into scratch row 2*n
	scratch := 2 * n
	for k := 0; k < NUM_WORDS; k += 1 {
		t.x[scratch][k] = 0
		t.z[scratch][k] = 0
	}
	t.r[scratch] = 0

	for i := 0; i < n; i += 1 {
		if ((t.x[i][w] >> sh) & 1) != 0 {
			rowsum(t, scratch, n + i)
		}
	}
	return t.r[scratch], true
}
