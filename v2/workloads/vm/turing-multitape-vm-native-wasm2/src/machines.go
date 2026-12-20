package main

// -----------------------------------------------------------------------------
// Machine 1: 3-Tape Binary Multiplier (Tape 0 = A LSB-first, Tape 1 = B LSB-first, Tape 2 = A*B)
// Layout: sentinel '^' at index -1 on Tape 0 and Tape 2, operands start at index 0.
// -----------------------------------------------------------------------------
const (
	mulScanB uint8 = iota
	mulAddC0
	mulAddC1
	mulRewindA
	mulRewindOut
	mulShiftWrite0
	mulShiftMarker
	mulAccept
	mulReject
)

func buildBinaryMultiplier(tm *MultiTapeTM) {
	tm.ResetRules(mulAccept, mulReject)

	bits01 := []byte{'0', '1'}
	bits01Blank := []byte{'0', '1', '_'}

	// mulScanB: examine current bit of B on Tape 1
	for _, s0 := range bits01 {
		for _, s2 := range bits01Blank {
			// B bit is '_' -> finished, accept
			tm.AddRule(mulScanB, s0, '_', s2, mulAccept, s0, '_', s2, moveStay, moveStay, moveStay)
			// B bit is '0' -> skip addition, shift A left
			tm.AddRule(mulScanB, s0, '0', s2, mulShiftWrite0, s0, '0', s2, moveLeft, moveRight, moveStay)
			// B bit is '1' -> add A into Tape 2 with initial carry 0
			tm.AddRule(mulScanB, s0, '1', s2, mulAddC0, s0, '1', s2, moveStay, moveStay, moveStay)
		}
	}

	// mulAddC0 & mulAddC1: add Tape 0 into Tape 2 moving right together
	for _, b1 := range bits01 {
		for _, a := range bits01Blank {
			for _, c := range bits01Blank {
				if a == '_' && c == '_' {
					// End of both numbers: carry 0 -> rewind, carry 1 -> write '1' and rewind
					tm.AddRule(mulAddC0, '_', b1, '_', mulRewindA, '_', b1, '_', moveLeft, moveStay, moveLeft)
					tm.AddRule(mulAddC1, '_', b1, '_', mulRewindA, '_', b1, '1', moveLeft, moveStay, moveLeft)
					continue
				}
				av := uint8(0)
				if a == '1' {
					av = 1
				}
				cv := uint8(0)
				if c == '1' {
					cv = 1
				}

				// Carry = 0
				sum0 := av + cv
				out0 := byte('0')
				if (sum0 & 1) == 1 {
					out0 = '1'
				}
				next0 := mulAddC0
				if sum0 >= 2 {
					next0 = mulAddC1
				}
				m0 := moveRight
				if a == '_' {
					m0 = moveStay
				}
				tm.AddRule(mulAddC0, a, b1, c, next0, a, b1, out0, m0, moveStay, moveRight)

				// Carry = 1
				sum1 := av + cv + 1
				out1 := byte('0')
				if (sum1 & 1) == 1 {
					out1 = '1'
				}
				next1 := mulAddC0
				if sum1 >= 2 {
					next1 = mulAddC1
				}
				tm.AddRule(mulAddC1, a, b1, c, next1, a, b1, out1, m0, moveStay, moveRight)
			}
		}
	}

	// mulRewindA: move Tape 0 back left until '^' (stepping right to first bit), while Tape 2 also rewinds if not at '^'
	allT0 := []byte{'0', '1', '_', '^'}
	allT2 := []byte{'0', '1', '_', '^'}
	for _, b1 := range bits01 {
		for _, s0 := range allT0 {
			for _, s2 := range allT2 {
				if s0 == '^' {
					if s2 == '^' {
						// Both rewound: now shift A left and advance B
						tm.AddRule(mulRewindA, '^', b1, '^', mulShiftWrite0, '^', b1, '^', moveStay, moveRight, moveRight)
					} else {
						tm.AddRule(mulRewindA, '^', b1, s2, mulRewindOut, '^', b1, s2, moveStay, moveStay, moveLeft)
					}
				} else {
					m2 := moveLeft
					if s2 == '^' {
						m2 = moveStay
					}
					tm.AddRule(mulRewindA, s0, b1, s2, mulRewindA, s0, b1, s2, moveLeft, moveStay, m2)
				}
			}
		}
	}

	// mulRewindOut: finish rewinding Tape 2 to '^', then step right onto bit 0 and start shift of A
	for _, b1 := range bits01 {
		for _, s2 := range allT2 {
			if s2 == '^' {
				tm.AddRule(mulRewindOut, '^', b1, '^', mulShiftWrite0, '^', b1, '^', moveStay, moveRight, moveRight)
			} else {
				tm.AddRule(mulRewindOut, '^', b1, s2, mulRewindOut, '^', b1, s2, moveStay, moveStay, moveLeft)
			}
		}
	}

	// mulShiftWrite0: Tape 0 is at '^', overwrite '^' with '0' and move left to place new '^'
	for _, b1 := range bits01Blank {
		for _, s2 := range bits01Blank {
			tm.AddRule(mulShiftWrite0, '^', b1, s2, mulShiftMarker, '0', b1, s2, moveLeft, moveStay, moveStay)
		}
	}

	// mulShiftMarker: Tape 0 is at '_' left of old '^', write '^' and move right onto new LSB '0'
	for _, b1 := range bits01Blank {
		for _, s2 := range bits01Blank {
			tm.AddRule(mulShiftMarker, '_', b1, s2, mulScanB, '^', b1, s2, moveRight, moveStay, moveStay)
		}
	}
}

// -----------------------------------------------------------------------------
// Machine 2: 3-Tape Palindrome Verifier over {'a', 'b', '0', '1'}
// Tape 0 has '^' at -1 and word at 0..len-1. Tape 1 has '^' at -1.
// Tape 2 logs comparison checkpoints ('=' on match, '!' on mismatch).
// -----------------------------------------------------------------------------
const (
	palCopy uint8 = iota
	palRewind
	palCompare
	palAccept
	palReject
)

func buildPalindromeVerifier(tm *MultiTapeTM) {
	tm.ResetRules(palAccept, palReject)

	alpha := []byte{'a', 'b', '0', '1'}

	// Phase 1: Copy Tape 0 -> Tape 1 moving right
	for _, ch := range alpha {
		tm.AddRule(palCopy, ch, '_', '_', palCopy, ch, ch, '_', moveRight, moveRight, moveStay)
	}
	// Hit blank at end of Tape 0: step both left onto last character
	tm.AddRule(palCopy, '_', '_', '_', palRewind, '_', '_', '_', moveLeft, moveLeft, moveStay)

	// Phase 2: Rewind Tape 0 left to '^' while keeping Tape 1 at the last char
	for _, c0 := range alpha {
		for _, c1 := range alpha {
			tm.AddRule(palRewind, c0, c1, '_', palRewind, c0, c1, '_', moveLeft, moveStay, moveStay)
		}
		tm.AddRule(palRewind, '^', c0, '_', palCompare, '^', c0, '_', moveRight, moveStay, moveStay)
	}
	// Empty string edge case: Tape 0 is at '^', Tape 1 is at '^'
	tm.AddRule(palRewind, '^', '^', '_', palAccept, '^', '^', '=', moveStay, moveStay, moveStay)

	// Phase 3: Compare Tape 0 forward vs Tape 1 backward simultaneously
	for _, c0 := range alpha {
		for _, c1 := range alpha {
			if c0 == c1 {
				tm.AddRule(palCompare, c0, c1, '_', palCompare, c0, c1, '=', moveRight, moveLeft, moveRight)
			} else {
				tm.AddRule(palCompare, c0, c1, '_', palReject, c0, c1, '!', moveStay, moveStay, moveStay)
			}
		}
	}
	tm.AddRule(palCompare, '_', '^', '_', palAccept, '_', '^', '=', moveStay, moveStay, moveStay)
}
