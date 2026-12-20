package main

import "core:math"

g_ws: ProcrustesWorkspace
g_a: [MAX_D * MAX_N]f64
g_b: [MAX_D * MAX_N]f64
g_r_true: [MAX_D * MAX_D]f64
g_tmp_r: [MAX_D * MAX_D]f64

splitmix64 :: proc "contextless" (state: ^u64) -> u64 {
	state^ += 0x9E3779B97F4A7C15
	z := state^
	z = (z ~ (z >> 30)) * 0xBF58476D1CE4E5B9
	z = (z ~ (z >> 27)) * 0x94D049BB133111EB
	return z ~ (z >> 31)
}

rand_uniform :: proc "contextless" (state: ^u64) -> f64 {
	u := splitmix64(state) >> 11
	return f64(u) * (1.0 / 9007199254740992.0) - 0.5
}

mix64 :: proc "contextless" (h: u64, v: u64) -> u64 {
	x := (h ~ v) * 0x9E3779B97F4A7C15
	x = (x ~ (x >> 30)) * 0xBF58476D1CE4E5B9
	return x ~ (x >> 31)
}

quant_hash :: proc "contextless" (h: u64, val: f64, scale: f64) -> u64 {
	clean := 0.0 if val == 0.0 else val
	scaled := clean * scale
	if scaled > 9.0e15 do scaled = 9.0e15
	if scaled < -9.0e15 do scaled = -9.0e15
	q := i64(scaled + (0.5 if scaled >= 0.0 else -0.5))
	return mix64(h, transmute(u64)q)
}

// Builds a proper rotation matrix in SO(d) via a product of planar Givens rotations.
build_proper_rotation :: proc "contextless" (r: []f64, d: int, rng: ^u64) {
	for i := 0; i < d * d; i += 1 {
		r[i] = 0.0
	}
	for i := 0; i < d; i += 1 {
		r[i * d + i] = 1.0
	}
	for pass := 0; pass < 3; pass += 1 {
		for p := 0; p < d - 1; p += 1 {
			for q := p + 1; q < d; q += 1 {
				theta := rand_uniform(rng) * 2.1
				c := pure_cos(theta)
				s := pure_sin(theta)
				for k := 0; k < d; k += 1 {
					rp := r[p * d + k]
					rq := r[q * d + k]
					r[p * d + k] = c * rp - s * rq
					r[q * d + k] = s * rp + c * rq
				}
			}
		}
	}
}

run_case :: proc "contextless" (
	d: int,
	n: int,
	reflect_trap: bool,
	noise: f64,
	seed: u64,
	acc: u64,
) -> (u64, bool) {
	rng := seed
	a := g_a[:d*n]
	b := g_b[:d*n]
	r_true := g_r_true[:d*d]

	for i := 0; i < d; i += 1 {
		for k := 0; k < n; k += 1 {
			// Helical / structured point cloud + jitter
			t := f64(k) * 0.17 + f64(i) * 0.7
			a[i * n + k] = 2.5 * pure_sin(t) + 0.8 * rand_uniform(&rng) + 1.2 * f64(i % 3)
		}
	}

	build_proper_rotation(r_true, d, &rng)
	if reflect_trap {
		// Apply reflection to axis 0 on target so raw SVD has det == -1
		for j := 0; j < d; j += 1 {
			r_true[j] = -r_true[j]
		}
	}

	shift: [MAX_D]f64
	for i := 0; i < d; i += 1 {
		shift[i] = 3.0 * rand_uniform(&rng)
	}

	for k := 0; k < n; k += 1 {
		for i := 0; i < d; i += 1 {
			s := shift[i] + noise * rand_uniform(&rng)
			for j := 0; j < d; j += 1 {
				s += r_true[i * d + j] * a[j * n + k]
			}
			b[i * n + k] = s
		}
	}

	res := procrustes_kabsch_align(&g_ws, a, b, d, n)
	if res.ortho_err > 1e-10 || math.abs(res.det_guarded - 1.0) > 1e-10 {
		return 0, false
	}
	if reflect_trap && !res.flipped {
		return 0, false
	}
	if !reflect_trap {
		// Verify R closely recovers R_true
		diff_sq := 0.0
		for i := 0; i < d * d; i += 1 {
			e := res.rot[i] - r_true[i]
			diff_sq += e * e
		}
		if math.sqrt(diff_sq) > 0.08 {
			return 0, false
		}
	}

	h := mix64(acc, u64(1 if res.flipped else 0))
	h = quant_hash(h, res.det_raw, 1e9)
	h = quant_hash(h, res.det_guarded, 1e9)
	h = quant_hash(h, res.ortho_err, 1e12)
	h = quant_hash(h, res.rmsd, 1e9)
	h = quant_hash(h, res.iso_scale, 1e9)
	for i := 0; i < d; i += 1 {
		h = quant_hash(h, res.rot[i * d + i], 1e8)
		h = quant_hash(h, res.trans[i], 1e8)
	}
	return h, true
}

@(export)
benchmark :: proc "c" () -> u64 {
	acc: u64 = 14695981039346656037
	ok: bool

	// 1. 3D Kabsch alignment (N=256 points, proper rotation + noise)
	acc, ok = run_case(3, 256, false, 0.008, 0x4B41425343480001, acc)
	if !ok do return 0xDEAD0101

	// 2. 3D Reflection-trap alignment (N=192 points, forces SO(3) determinant guard)
	acc, ok = run_case(3, 192, true, 0.012, 0x4B41425343480002, acc)
	if !ok do return 0xDEAD0201

	// 3. 12D Orthogonal Procrustes alignment (N=128)
	acc, ok = run_case(12, 128, false, 0.005, 0x4B41425343480003, acc)
	if !ok do return 0xDEAD0301

	// 4. 16D Orthogonal Procrustes alignment with reflection guard (N=96)
	acc, ok = run_case(16, 96, true, 0.005, 0x4B41425343480004, acc)
	if !ok do return 0xDEAD0401

	return acc
}
