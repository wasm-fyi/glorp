package main

// ARM7TDMI Barrel Shifter (LSL, LSR, ASR, ROR, RRX) with exact shifter carry-out (C_out).

const (
	ShiftLSL = 0
	ShiftLSR = 1
	ShiftASR = 2
	ShiftROR = 3
)

// barrelShiftImm evaluates a shift by 5-bit immediate amount (0..31).
// Implements ARM7TDMI special encodings:
//   - LSL #0  -> val unchanged, carry = carryIn
//   - LSR #0  -> LSR #32 -> 0, carry = bit 31 of val
//   - ASR #0  -> ASR #32 -> sign-filled (0 or 0xFFFFFFFF), carry = bit 31 of val
//   - ROR #0  -> RRX #1 -> (carryIn << 31) | (val >> 1), carry = bit 0 of val
func barrelShiftImm(val uint32, shiftType uint32, amount uint32, carryIn bool) (uint32, bool) {
	switch shiftType {
	case ShiftLSL:
		if amount == 0 {
			return val, carryIn
		}
		cout := ((val >> (32 - amount)) & 1) != 0
		return val << amount, cout

	case ShiftLSR:
		if amount == 0 {
			return 0, (val & 0x80000000) != 0
		}
		cout := ((val >> (amount - 1)) & 1) != 0
		return val >> amount, cout

	case ShiftASR:
		if amount == 0 {
			if (val & 0x80000000) != 0 {
				return 0xFFFFFFFF, true
			}
			return 0, false
		}
		cout := ((val >> (amount - 1)) & 1) != 0
		return uint32(int32(val) >> amount), cout

	default: // ShiftROR
		if amount == 0 {
			// RRX: 33-bit rotate right through carry
			cout := (val & 1) != 0
			res := val >> 1
			if carryIn {
				res |= 0x80000000
			}
			return res, cout
		}
		res := (val >> amount) | (val << (32 - amount))
		cout := (res & 0x80000000) != 0
		return res, cout
	}
}

// barrelShiftReg evaluates a shift by register amount (low 8 bits Rs[7:0]).
// Implements full ARM7TDMI edge cases for amount == 0, < 32, == 32, and > 32.
func barrelShiftReg(val uint32, shiftType uint32, amount uint32, carryIn bool) (uint32, bool) {
	amount &= 0xFF
	if amount == 0 {
		return val, carryIn
	}
	switch shiftType {
	case ShiftLSL:
		if amount < 32 {
			cout := ((val >> (32 - amount)) & 1) != 0
			return val << amount, cout
		}
		if amount == 32 {
			return 0, (val & 1) != 0
		}
		return 0, false

	case ShiftLSR:
		if amount < 32 {
			cout := ((val >> (amount - 1)) & 1) != 0
			return val >> amount, cout
		}
		if amount == 32 {
			return 0, (val & 0x80000000) != 0
		}
		return 0, false

	case ShiftASR:
		if amount < 32 {
			cout := ((val >> (amount - 1)) & 1) != 0
			return uint32(int32(val) >> amount), cout
		}
		if (val & 0x80000000) != 0 {
			return 0xFFFFFFFF, true
		}
		return 0, false

	default: // ShiftROR
		mod := amount & 31
		if mod == 0 {
			return val, (val & 0x80000000) != 0
		}
		res := (val >> mod) | (val << (32 - mod))
		return res, (res & 0x80000000) != 0
	}
}

// aluAdd computes a + b and updates N, Z, C, V flags if setFlags is true.
func (c *ARM7CPU) aluAdd(a, b uint32, setFlags bool) uint32 {
	res := a + b
	if setFlags {
		c.SetNZ(res)
		c.SetC(res < a)
		c.SetV((((^(a ^ b)) & (a ^ res)) & 0x80000000) != 0)
	}
	return res
}

// aluAdc computes a + b + carry and updates N, Z, C, V flags if setFlags is true.
func (c *ARM7CPU) aluAdc(a, b uint32, setFlags bool) uint32 {
	cy := uint64(c.GetCarry())
	sum64 := uint64(a) + uint64(b) + cy
	res := uint32(sum64)
	if setFlags {
		c.SetNZ(res)
		c.SetC(sum64 > 0xFFFFFFFF)
		c.SetV((((^(a ^ b)) & (a ^ res)) & 0x80000000) != 0)
	}
	return res
}

// aluSub computes a - b and updates N, Z, C (NOT borrow), V flags if setFlags is true.
func (c *ARM7CPU) aluSub(a, b uint32, setFlags bool) uint32 {
	res := a - b
	if setFlags {
		c.SetNZ(res)
		c.SetC(a >= b)
		c.SetV((((a ^ b) & (a ^ res)) & 0x80000000) != 0)
	}
	return res
}

// aluSbc computes a - b - (1 - C) and updates N, Z, C, V flags if setFlags is true.
func (c *ARM7CPU) aluSbc(a, b uint32, setFlags bool) uint32 {
	borrow := uint64(1 - c.GetCarry())
	diff64 := uint64(a) - uint64(b) - borrow
	res := uint32(diff64)
	if setFlags {
		c.SetNZ(res)
		c.SetC(uint64(a) >= uint64(b)+borrow)
		c.SetV((((a ^ b) & (a ^ res)) & 0x80000000) != 0)
	}
	return res
}
