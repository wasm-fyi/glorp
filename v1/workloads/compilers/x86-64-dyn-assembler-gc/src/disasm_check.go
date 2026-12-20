package main

import "encoding/binary"

// Compact x86-64 instruction decoder/validator:
// Walks emitted machine code bytes, records instruction boundary bitmask,
// and verifies that every patched rel32 branch/call/RIP-rel target lands on a valid instruction boundary!
func verifyDecodedStream(a *Assembler) (int32, bool) {
	var isBoundary [MaxCodeBytes + 1]bool
	var branchTargets [MaxFixups]int32
	var numTargets int32

	pos := int32(0)
	decoded := int32(0)
	for pos < a.Len {
		isBoundary[pos] = true
		rex := false
		rexW := false
		if a.Code[pos] >= 0x40 && a.Code[pos] <= 0x4F {
			rex = true
			rexW = (a.Code[pos] & 0x08) != 0
			pos++
			if pos >= a.Len {
				return 0, false
			}
		}

		op := a.Code[pos]
		pos++

		switch {
		case op == 0xC3: // ret
			// 1 byte
		case (op >= 0x50 && op <= 0x5F): // push/pop r64
			// 1 byte
		case op >= 0xB8 && op <= 0xBF: // mov r, imm32/64
			if rex && rexW {
				pos += 8
			} else {
				pos += 4
			}
		case op == 0xE8 || op == 0xE9: // call/jmp rel32
			if pos+4 > a.Len {
				return 0, false
			}
			rel := int32(binary.LittleEndian.Uint32(a.Code[pos : pos+4]))
			pos += 4
			if numTargets < MaxFixups {
				branchTargets[numTargets] = pos + rel
				numTargets++
			}
		case op == 0x0F:
			if pos >= a.Len {
				return 0, false
			}
			op2 := a.Code[pos]
			pos++
			if op2 >= 0x80 && op2 <= 0x8F { // jcc rel32
				if pos+4 > a.Len {
					return 0, false
				}
				rel := int32(binary.LittleEndian.Uint32(a.Code[pos : pos+4]))
				pos += 4
				if numTargets < MaxFixups {
					branchTargets[numTargets] = pos + rel
					numTargets++
				}
			} else if op2 == 0xAF { // imul r, r/m
				var ok bool
				pos, ok = skipModRMSIB(a.Code[:a.Len], pos, &branchTargets, &numTargets)
				if !ok {
					return 0, false
				}
			} else {
				return 0, false
			}
		case op == 0x89 || op == 0x8B || op == 0x8D || op == 0x01 || op == 0x29 || op == 0x31 || op == 0x39 || op == 0xFF:
			var ok bool
			pos, ok = skipModRMSIB(a.Code[:a.Len], pos, &branchTargets, &numTargets)
			if !ok {
				return 0, false
			}
		case op == 0x83 || op == 0x6B: // ModRM + imm8
			var ok bool
			pos, ok = skipModRMSIB(a.Code[:a.Len], pos, &branchTargets, &numTargets)
			if !ok {
				return 0, false
			}
			pos++
		case op == 0x81 || op == 0xC7 || op == 0x69: // ModRM + imm32
			var ok bool
			pos, ok = skipModRMSIB(a.Code[:a.Len], pos, &branchTargets, &numTargets)
			if !ok {
				return 0, false
			}
			pos += 4
		default:
			return 0, false
		}

		if pos > a.Len {
			return 0, false
		}
		decoded++
	}
	isBoundary[a.Len] = true

	if decoded != a.InsnCount {
		return 0, false
	}

	for i := int32(0); i < numTargets; i++ {
		t := branchTargets[i]
		if t < 0 || t > a.Len || !isBoundary[t] {
			return 0, false
		}
	}
	return decoded, true
}

func skipModRMSIB(code []byte, pos int32, targets *[MaxFixups]int32, numTargets *int32) (int32, bool) {
	if pos >= int32(len(code)) {
		return 0, false
	}
	m := code[pos]
	pos++
	mod := (m >> 6) & 3
	rm := m & 7
	if mod == 3 {
		return pos, true
	}
	hasSIB := rm == 4
	var sibBase byte
	if hasSIB {
		if pos >= int32(len(code)) {
			return 0, false
		}
		sibBase = code[pos] & 7
		pos++
	}
	if mod == 0 && rm == 5 {
		if pos+4 > int32(len(code)) {
			return 0, false
		}
		// RIP-relative disp32
		pos += 4
	} else if mod == 0 && hasSIB && sibBase == 5 {
		pos += 4
	} else if mod == 1 {
		pos += 1
	} else if mod == 2 {
		pos += 4
	}
	return pos, pos <= int32(len(code))
}
