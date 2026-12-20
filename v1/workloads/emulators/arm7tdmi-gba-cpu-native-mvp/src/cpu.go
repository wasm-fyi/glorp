package main

// ARM7TDMI Processor Modes (CPSR bits [4:0])
const (
	ModeUSR uint32 = 0x10
	ModeFIQ uint32 = 0x11
	ModeIRQ uint32 = 0x12
	ModeSVC uint32 = 0x13
	ModeABT uint32 = 0x17
	ModeUND uint32 = 0x1B
	ModeSYS uint32 = 0x1F
)

// CPSR flag bit masks
const (
	FlagN    uint32 = 1 << 31
	FlagZ    uint32 = 1 << 30
	FlagC    uint32 = 1 << 29
	FlagV    uint32 = 1 << 28
	FlagIRQD uint32 = 1 << 7 // IRQ disable
	FlagFIQD uint32 = 1 << 6 // FIQ disable
	FlagT    uint32 = 1 << 5 // Thumb state
	ModeMask uint32 = 0x1F
)

// Bank indices for banked register storage
const (
	BankUSR = 0
	BankFIQ = 1
	BankIRQ = 2
	BankSVC = 3
	BankABT = 4
	BankUND = 5
)

// Exception vectors in GBA BIOS space
const (
	VecReset uint32 = 0x00000000
	VecUND   uint32 = 0x00000004
	VecSWI   uint32 = 0x00000008
	VecPABT  uint32 = 0x0000000C
	VecDABT  uint32 = 0x00000010
	VecIRQ   uint32 = 0x00000018
	VecFIQ   uint32 = 0x0000001C
)

// ARM7CPU models the complete ARM7TDMI architecture:
//   - 16 visible registers R[0..15] (R13=SP, R14=LR, R15=PC)
//   - 37 total physical 32-bit registers:
//     * R0..R7 unbanked (8)
//     * R8..R12 USR/SYS + FIQ banked (10)
//     * R13..R14 banked across 6 modes USR/FIQ/IRQ/SVC/ABT/UND (12)
//     * R15 PC (1) + CPSR (1) + 5 SPSRs for FIQ/IRQ/SVC/ABT/UND (5) => 37 registers!
//   - 3-stage Fetch / Decode / Execute pipeline (prefetch[0]=decode, prefetch[1]=fetch)
type ARM7CPU struct {
	R    [16]uint32
	CPSR uint32

	// Banked physical register storage
	BankR8to12 [2][5]uint32 // [0]=USR/SYS/IRQ/SVC/ABT/UND, [1]=FIQ
	BankR13    [6]uint32    // SP for USR, FIQ, IRQ, SVC, ABT, UND
	BankR14    [6]uint32    // LR for USR, FIQ, IRQ, SVC, ABT, UND
	SPSR       [6]uint32    // SPSR[1..5] for FIQ, IRQ, SVC, ABT, UND

	// 3-stage pipeline prefetch queue
	Pipe      [2]uint32
	PipeThumb [2]bool

	// Execution counters & bus
	Cycles    uint64
	InsnCount uint64
	ArmCount  uint64
	ThmCount  uint64
	IRQCount  uint32
	FIQCount  uint32
	SWICount  uint32
	Halted    bool

	Bus GBABus
}

func modeToBank(mode uint32) int {
	switch mode & ModeMask {
	case ModeFIQ:
		return BankFIQ
	case ModeIRQ:
		return BankIRQ
	case ModeSVC:
		return BankSVC
	case ModeABT:
		return BankABT
	case ModeUND:
		return BankUND
	default:
		return BankUSR
	}
}

func (c *ARM7CPU) Reset() {
	for i := range c.R {
		c.R[i] = 0
	}
	for i := range c.BankR8to12 {
		for j := range c.BankR8to12[i] {
			c.BankR8to12[i][j] = 0
		}
	}
	for i := range c.BankR13 {
		c.BankR13[i] = 0
		c.BankR14[i] = 0
		c.SPSR[i] = 0
	}

	c.Bus.Reset()

	// Initialize per-mode stack pointers in IWRAM (0x03007F00 downward)
	c.BankR13[BankUSR] = 0x03007F00
	c.BankR13[BankIRQ] = 0x03007FA0
	c.BankR13[BankFIQ] = 0x03007FC0
	c.BankR13[BankSVC] = 0x03007FE0
	c.BankR13[BankABT] = 0x03007E80
	c.BankR13[BankUND] = 0x03007E40

	c.CPSR = ModeSYS // Start in SYS mode (shares USR bank, privileged)
	c.R[13] = c.BankR13[BankUSR]
	c.R[14] = 0
	c.R[15] = 0x08000000 // GBA ROM entry point

	c.Cycles = 0
	c.InsnCount = 0
	c.ArmCount = 0
	c.ThmCount = 0
	c.IRQCount = 0
	c.FIQCount = 0
	c.SWICount = 0
	c.Halted = false

	c.FlushPipeline()
}

// SwitchMode swaps banked registers when changing CPSR mode bits.
func (c *ARM7CPU) SwitchMode(newMode uint32) {
	oldMode := c.CPSR & ModeMask
	newMode &= ModeMask
	if oldMode == newMode {
		return
	}
	oldBank := modeToBank(oldMode)
	newBank := modeToBank(newMode)

	// Save outgoing R13/R14
	c.BankR13[oldBank] = c.R[13]
	c.BankR14[oldBank] = c.R[14]

	// Save/load FIQ R8..R12 bank if crossing FIQ boundary
	if oldBank == BankFIQ && newBank != BankFIQ {
		for i := 0; i < 5; i++ {
			c.BankR8to12[1][i] = c.R[8+i]
			c.R[8+i] = c.BankR8to12[0][i]
		}
	} else if oldBank != BankFIQ && newBank == BankFIQ {
		for i := 0; i < 5; i++ {
			c.BankR8to12[0][i] = c.R[8+i]
			c.R[8+i] = c.BankR8to12[1][i]
		}
	}

	// Load incoming R13/R14
	c.R[13] = c.BankR13[newBank]
	c.R[14] = c.BankR14[newBank]

	c.CPSR = (c.CPSR &^ ModeMask) | newMode
}

func (c *ARM7CPU) GetSPSR() uint32 {
	b := modeToBank(c.CPSR)
	if b == BankUSR {
		return c.CPSR
	}
	return c.SPSR[b]
}

func (c *ARM7CPU) SetSPSR(val uint32) {
	b := modeToBank(c.CPSR)
	if b != BankUSR {
		c.SPSR[b] = val
	}
}

// SyncVisibleToBanks writes current visible registers into bank slots for complete state hashing.
func (c *ARM7CPU) SyncVisibleToBanks() {
	b := modeToBank(c.CPSR)
	c.BankR13[b] = c.R[13]
	c.BankR14[b] = c.R[14]
	if b == BankFIQ {
		for i := 0; i < 5; i++ {
			c.BankR8to12[1][i] = c.R[8+i]
		}
	} else {
		for i := 0; i < 5; i++ {
			c.BankR8to12[0][i] = c.R[8+i]
		}
	}
}

// FlushPipeline refills the 2-slot prefetch queue after any PC write or mode/state switch.
// After FlushPipeline, R[15] points to PC+8 (ARM) or PC+4 (Thumb), matching ARM7TDMI hardware!
func (c *ARM7CPU) FlushPipeline() {
	if (c.CPSR & FlagT) != 0 {
		pc := c.R[15] &^ 1
		c.Pipe[0] = uint32(c.Bus.Read16(pc))
		c.PipeThumb[0] = true
		c.Pipe[1] = uint32(c.Bus.Read16(pc + 2))
		c.PipeThumb[1] = true
		c.R[15] = pc + 4
	} else {
		pc := c.R[15] &^ 3
		c.Pipe[0] = c.Bus.Read32(pc)
		c.PipeThumb[0] = false
		c.Pipe[1] = c.Bus.Read32(pc + 4)
		c.PipeThumb[1] = false
		c.R[15] = pc + 8
	}
}

// CheckCond evaluates the 4-bit ARM condition field against CPSR N/Z/C/V flags.
func (c *ARM7CPU) CheckCond(cond uint32) bool {
	if cond == 0xE {
		return true
	}
	n := (c.CPSR & FlagN) != 0
	z := (c.CPSR & FlagZ) != 0
	cy := (c.CPSR & FlagC) != 0
	v := (c.CPSR & FlagV) != 0
	switch cond {
	case 0x0: // EQ
		return z
	case 0x1: // NE
		return !z
	case 0x2: // CS/HS
		return cy
	case 0x3: // CC/LO
		return !cy
	case 0x4: // MI
		return n
	case 0x5: // PL
		return !n
	case 0x6: // VS
		return v
	case 0x7: // VC
		return !v
	case 0x8: // HI
		return cy && !z
	case 0x9: // LS
		return !cy || z
	case 0xA: // GE
		return n == v
	case 0xB: // LT
		return n != v
	case 0xC: // GT
		return !z && (n == v)
	case 0xD: // LE
		return z || (n != v)
	case 0xE: // AL
		return true
	default: // NV
		return false
	}
}

func (c *ARM7CPU) SetNZ(val uint32) {
	c.CPSR &^= (FlagN | FlagZ)
	if (val & 0x80000000) != 0 {
		c.CPSR |= FlagN
	}
	if val == 0 {
		c.CPSR |= FlagZ
	}
}

func (c *ARM7CPU) SetC(carry bool) {
	if carry {
		c.CPSR |= FlagC
	} else {
		c.CPSR &^= FlagC
	}
}

func (c *ARM7CPU) SetV(ovf bool) {
	if ovf {
		c.CPSR |= FlagV
	} else {
		c.CPSR &^= FlagV
	}
}

func (c *ARM7CPU) GetCarry() uint32 {
	if (c.CPSR & FlagC) != 0 {
		return 1
	}
	return 0
}

// EnterException switches into the exception mode, saves CPSR -> SPSR, saves return address -> LR,
// clears Thumb flag, disables IRQ (and FIQ on FIQ), and jumps to vector.
func (c *ARM7CPU) EnterException(newMode uint32, vector uint32, retAddr uint32, disableFIQ bool) {
	savedCPSR := c.CPSR
	c.SwitchMode(newMode)
	c.SetSPSR(savedCPSR)
	c.R[14] = retAddr
	c.CPSR &^= FlagT
	c.CPSR |= FlagIRQD
	if disableFIQ {
		c.CPSR |= FlagFIQD
	}
	c.R[15] = vector
	c.FlushPipeline()
}

// Step advances the ARM7TDMI 3-stage pipeline by one instruction and checks pending FIQ/IRQ.
func (c *ARM7CPU) Step() {
	if c.Halted {
		return
	}

	// Check pending FIQ first (higher priority than IRQ)
	if c.Bus.FIQPending && (c.CPSR&FlagFIQD) == 0 {
		c.Bus.FIQPending = false
		c.FIQCount++
		var ret uint32
		if (c.CPSR & FlagT) != 0 {
			ret = c.R[15] // Thumb PC is +4 ahead of next exec instruction -> LR_fiq = next + 4
		} else {
			ret = c.R[15] - 4 // ARM PC is +8 ahead of next exec instruction -> LR_fiq = next + 4
		}
		c.EnterException(ModeFIQ, VecFIQ, ret, true)
		c.Cycles += 3
		return
	}

	// Check pending IRQ
	if c.Bus.IRQPending() && (c.CPSR&FlagIRQD) == 0 {
		c.IRQCount++
		var ret uint32
		if (c.CPSR & FlagT) != 0 {
			ret = c.R[15]
		} else {
			ret = c.R[15] - 4
		}
		c.EnterException(ModeIRQ, VecIRQ, ret, false)
		c.Cycles += 3
		return
	}

	// Fetch next instruction into pipeline and execute Pipe[0]
	insn := c.Pipe[0]
	isThumb := c.PipeThumb[0]
	c.Pipe[0] = c.Pipe[1]
	c.PipeThumb[0] = c.PipeThumb[1]

	if isThumb {
		c.Pipe[1] = uint32(c.Bus.Read16(c.R[15]))
		c.PipeThumb[1] = true
		c.ThmCount++
		c.InsnCount++
		c.execThumb(uint16(insn))
	} else {
		c.Pipe[1] = c.Bus.Read32(c.R[15])
		c.PipeThumb[1] = false
		c.ArmCount++
		c.InsnCount++
		c.execARM(insn)
	}

	c.Bus.TickTimers(2)
}
