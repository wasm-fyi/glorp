package main

MAX_N :: 88
MAX_LOOP :: 14
MIN_HAIRPIN :: 3
NEG_INF :: f32(-1.0e20)

// RT at 37 C (310.15 K) in kcal/mol: 1.987204e-3 * 310.15
RT_KCAL :: f32(0.616331)
INV_RT :: f32(1.0 / 0.616331)

// Multibranch linear penalty: a + b*unpaired + c*branches (kcal/mol)
ML_A :: f32(3.40)
ML_B :: f32(0.05)
ML_C :: f32(0.40)

// Base codes: A=0, C=1, G=2, U=3
// Pair codes: CG=0, GC=1, AU=2, UA=3, GU=4, UG=5, invalid=-1
pair_type :: proc "contextless" (b1, b2: u8) -> i32 {
	if b1 == 1 && b2 == 2 { return 0 } // C-G
	if b1 == 2 && b2 == 1 { return 1 } // G-C
	if b1 == 0 && b2 == 3 { return 2 } // A-U
	if b1 == 3 && b2 == 0 { return 3 } // U-A
	if b1 == 2 && b2 == 3 { return 4 } // G-U
	if b1 == 3 && b2 == 2 { return 5 } // U-G
	return -1
}

// Turner 2004-style Watson-Crick + GU stacking free energies (kcal/mol)
// Rows: outer pair p1 (0..5), Cols: inner pair p2 (0..5)
@(rodata)
STACK_ENERGY := [6][6]f32{
	// CG,    GC,    AU,    UA,    GU,    UG
	{ -2.40, -3.30, -2.10, -2.20, -1.40, -2.10 }, // CG
	{ -3.40, -2.40, -2.20, -2.40, -1.50, -2.50 }, // GC
	{ -2.10, -2.10, -0.90, -1.10, -0.60, -1.40 }, // AU
	{ -2.40, -2.20, -1.30, -0.90, -1.00, -1.30 }, // UA
	{ -2.10, -1.50, -1.40, -0.60, -0.50, +0.30 }, // GU
	{ -1.40, -2.50, -1.30, -1.00, +1.30, -0.50 }, // UG
}

// Hairpin loop initiation energies for loop size 0..30 (kcal/mol)
@(rodata)
HAIRPIN_INIT := [31]f32{
	99.0, 99.0, 99.0, 5.40, 5.60, 5.70, 5.40, 6.00, 5.50, 6.40,
	6.50, 6.60, 6.70, 6.80, 6.90, 6.90, 7.00, 7.10, 7.10, 7.20,
	7.20, 7.30, 7.30, 7.40, 7.40, 7.50, 7.50, 7.50, 7.60, 7.60,
	7.70,
}

@(rodata)
BULGE_INIT := [31]f32{
	99.0, 3.80, 2.80, 3.20, 3.60, 4.00, 4.40, 4.60, 4.70, 4.80,
	4.90, 5.00, 5.10, 5.20, 5.30, 5.40, 5.40, 5.50, 5.50, 5.60,
	5.70, 5.70, 5.80, 5.80, 5.90, 5.90, 6.00, 6.00, 6.00, 6.10,
	6.10,
}

@(rodata)
INTERNAL_INIT := [31]f32{
	99.0, 99.0, 1.10, 2.00, 1.70, 1.80, 2.00, 2.20, 2.30, 2.40,
	2.50, 2.60, 2.70, 2.80, 2.90, 2.90, 3.00, 3.10, 3.10, 3.20,
	3.30, 3.30, 3.40, 3.40, 3.50, 3.50, 3.60, 3.60, 3.70, 3.70,
	3.70,
}

au_gu_penalty :: proc "contextless" (pt: i32) -> f32 {
	return 0.50 if pt >= 2 else 0.0
}

// Terminal mismatch bonus for hairpin or internal loop closing pair + adjacent bases
terminal_mismatch :: proc "contextless" (pt: i32, b_in_l, b_in_r: u8) -> f32 {
	if pt < 0 { return 0.0 }
	// Purine-purine (G-A or A-G) or U-U non-canonical stabilizing mismatch
	if (b_in_l == 0 && b_in_r == 2) || (b_in_l == 2 && b_in_r == 0) {
		return -0.80
	}
	if b_in_l == 3 && b_in_r == 3 {
		return -0.50
	}
	return -0.20 if pt <= 1 else 0.0
}

ln_approx :: proc "contextless" (x_in: f32) -> f32 {
	if x_in <= 1.0e-30 { return -69.0 }
	x := x_in
	exp2 := 0
	for x >= 2.0 {
		x *= 0.5
		exp2 += 1
	}
	for x < 1.0 {
		x *= 2.0
		exp2 -= 1
	}
	y := (x - 1.0) / (x + 1.0)
	y2 := y * y
	s := 2.0 * y * (1.0 + y2 * (1.0 / 3.0 + y2 * (1.0 / 5.0 + y2 * (1.0 / 7.0 + y2 / 9.0))))
	LN2 :: f32(0.6931471805599453)
	return s + f32(exp2) * LN2
}

exp_approx :: proc "contextless" (x_in: f32) -> f32 {
	if x_in < -60.0 { return 0.0 }
	if x_in > 60.0 { return 1.14e26 }
	INV_LN2 :: f32(1.4426950408889634)
	LN2 :: f32(0.6931471805599453)
	k := i32(x_in * INV_LN2)
	if x_in < 0.0 { k -= 1 }
	r := x_in - f32(k) * LN2
	er := 1.0 + r * (1.0 + r * (0.5 + r * (1.0 / 6.0 + r * (1.0 / 24.0 + r * (1.0 / 120.0 + r / 720.0)))))
	scale := f32(1.0)
	for k > 0 { scale *= 2.0; k -= 1 }
	for k < 0 { scale *= 0.5; k += 1 }
	return er * scale
}

hairpin_energy :: proc "contextless" (seq: []u8, i, j: int) -> f32 {
	pt := pair_type(seq[i], seq[j])
	if pt < 0 { return 99.0 }
	len := j - i - 1
	if len < MIN_HAIRPIN { return 99.0 }
	e: f32
	if len <= 30 {
		e = HAIRPIN_INIT[len]
	} else {
		e = HAIRPIN_INIT[30] + 1.75 * RT_KCAL * ln_approx(f32(len) / 30.0)
	}
	if len == 3 {
		e += au_gu_penalty(pt)
	} else {
		e += terminal_mismatch(pt, seq[i + 1], seq[j - 1])
	}
	return e
}

loop_energy :: proc "contextless" (seq: []u8, i, j, p, q: int) -> f32 {
	pt_out := pair_type(seq[i], seq[j])
	pt_in := pair_type(seq[p], seq[q])
	if pt_out < 0 || pt_in < 0 { return 99.0 }

	l1 := p - i - 1
	l2 := j - q - 1
	if l1 == 0 && l2 == 0 {
		return STACK_ENERGY[pt_out][pt_in]
	}
	if l1 == 0 || l2 == 0 {
		bl := l1 + l2
		e := BULGE_INIT[bl] if bl <= 30 else BULGE_INIT[30] + 1.75 * RT_KCAL * ln_approx(f32(bl) / 30.0)
		if bl == 1 {
			e += STACK_ENERGY[pt_out][pt_in]
		} else {
			e += au_gu_penalty(pt_out) + au_gu_penalty(pt_in)
		}
		return e
	}
	sz := l1 + l2
	e := INTERNAL_INIT[sz] if sz <= 30 else INTERNAL_INIT[30] + 1.75 * RT_KCAL * ln_approx(f32(sz) / 30.0)
	asym := f32(l1 - l2 if l1 >= l2 else l2 - l1) * 0.50
	if asym > 3.0 { asym = 3.0 }
	e += asym
	e += terminal_mismatch(pt_out, seq[i + 1], seq[j - 1])
	e += terminal_mismatch(pt_in, seq[q + 1], seq[p - 1])
	return e
}
