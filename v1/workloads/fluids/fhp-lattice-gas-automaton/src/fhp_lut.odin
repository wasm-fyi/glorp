package main

FHP_STATES :: 128

Lut_Pair :: struct {
	even: [FHP_STATES]u8,
	odd:  [FHP_STATES]u8,
}

state_mass :: proc "contextless" (s: u8) -> u32 {
	m: u32 = 0
	for i: u32 = 0; i < 7; i += 1 {
		if ((u32(s) >> i) & 1) != 0 {
			m += 1
		}
	}
	return m
}

// Exact integer hexagonal momentum:
// px = 2*(n0 - n3) + (n1 + n5 - n2 - n4)
// py = (n1 + n2 - n4 - n5)  (scaled by 1/sqrt(3))
state_momentum :: proc "contextless" (s: u8) -> (i32, i32) {
	n0 := i32((s >> 0) & 1)
	n1 := i32((s >> 1) & 1)
	n2 := i32((s >> 2) & 1)
	n3 := i32((s >> 3) & 1)
	n4 := i32((s >> 4) & 1)
	n5 := i32((s >> 5) & 1)
	px := 2 * (n0 - n3) + (n1 + n5 - n2 - n4)
	py := n1 + n2 - n4 - n5
	return px, py
}

// Build exact FHP-III 7-bit collision LUTs (6 moving bits + 1 rest bit).
// Every equivalence class with >1 state of identical (mass, px, py) cycles
// symmetrically between clockwise/counter-clockwise or rest-assisted transitions.
build_fhp3_lut :: proc "contextless" (luts: ^Lut_Pair) {
	masses: [FHP_STATES]u32
	pxs:    [FHP_STATES]i32
	pys:    [FHP_STATES]i32

	for s: u32 = 0; s < FHP_STATES; s += 1 {
		st := u8(s)
		masses[s] = state_mass(st)
		pxs[s], pys[s] = state_momentum(st)
		luts.even[s] = st
		luts.odd[s]  = st
	}

	cands: [16]u8
	for s: u32 = 0; s < FHP_STATES; s += 1 {
		m := masses[s]
		px := pxs[s]
		py := pys[s]
		cnt := 0
		for t: u32 = 0; t < FHP_STATES; t += 1 {
			if t == s do continue
			if masses[t] == m && pxs[t] == px && pys[t] == py {
				if cnt < 16 {
					cands[cnt] = u8(t)
					cnt += 1
				}
			}
		}
		if cnt == 1 {
			luts.even[s] = cands[0]
			luts.odd[s]  = cands[0]
		} else if cnt >= 2 {
			// Pick two distinct non-trivial collision partners for chiral alternation
			luts.even[s] = cands[0]
			luts.odd[s]  = cands[cnt - 1]
		}
	}
}

verify_lut_conservation :: proc "contextless" (luts: ^Lut_Pair) -> bool {
	non_trivial := 0
	for s: u32 = 0; s < FHP_STATES; s += 1 {
		st := u8(s)
		m0 := state_mass(st)
		px0, py0 := state_momentum(st)

		e := luts.even[s]
		o := luts.odd[s]
		if e >= FHP_STATES || o >= FHP_STATES do return false
		if state_mass(e) != m0 || state_mass(o) != m0 do return false
		epx, epy := state_momentum(e)
		opx, opy := state_momentum(o)
		if epx != px0 || epy != py0 do return false
		if opx != px0 || opy != py0 do return false
		if e != st || o != st do non_trivial += 1
	}
	return non_trivial >= 40
}
