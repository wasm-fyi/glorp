package main

import "encoding/binary"

// GBA Memory Map sizes
const (
	BIOSSize  = 4 * 1024   // 4KB BIOS vectors & SWI/IRQ/FIQ handlers
	EWRAMSize = 256 * 1024 // 256KB On-board WRAM (0x02000000)
	IWRAMSize = 32 * 1024  // 32KB On-chip fast WRAM (0x03000000)
	ROMSize   = 64 * 1024  // 64KB Game Pak ROM (0x08000000)
)

// GBA IO Register addresses (0x04000000 region)
const (
	RegDMASAD  uint32 = 0x040000B0
	RegDMADAD  uint32 = 0x040000B4
	RegDMACNT  uint32 = 0x040000B8
	RegTM0CNT  uint32 = 0x04000100
	RegTM0CTRL uint32 = 0x04000102
	RegTM1CNT  uint32 = 0x04000104
	RegTM1CTRL uint32 = 0x04000106
	RegIE      uint32 = 0x04000200
	RegIF      uint32 = 0x04000202
	RegIME     uint32 = 0x04000208
	RegFIQTRIG uint32 = 0x0400020C // Synthetic FIQ pulse control for FIQ bank test
	RegHALT    uint32 = 0x04000300 // Write non-zero to halt cleanly
)

type GBATimer struct {
	Counter uint16
	Reload  uint16
	Control uint16 // bit 7=enable, bit 6=IRQ enable, bits 1:0=prescaler
	SubTick uint16
}

type GBABus struct {
	BIOS  [BIOSSize]byte
	EWRAM [EWRAMSize]byte
	IWRAM [IWRAMSize]byte
	ROM   [ROMSize]byte

	// IO & interrupt controller
	IE         uint16
	IF         uint16
	IME        uint16
	FIQPending bool
	DMASAD     uint32
	DMADAD     uint32
	DMACount   uint32
	Timer      [2]GBATimer
	HaltReq    bool
}

func (b *GBABus) Reset() {
	for i := range b.BIOS {
		b.BIOS[i] = 0
	}
	for i := range b.EWRAM {
		b.EWRAM[i] = 0
	}
	for i := range b.IWRAM {
		b.IWRAM[i] = 0
	}
	for i := range b.ROM {
		b.ROM[i] = 0
	}
	b.IE = 0
	b.IF = 0
	b.IME = 0
	b.FIQPending = false
	b.DMASAD = 0
	b.DMADAD = 0
	b.DMACount = 0
	b.Timer[0] = GBATimer{}
	b.Timer[1] = GBATimer{}
	b.HaltReq = false
}

func (b *GBABus) IRQPending() bool {
	return (b.IME&1) != 0 && (b.IE&b.IF) != 0
}

func (b *GBABus) TickTimers(cycles uint16) {
	for i := 0; i < 2; i++ {
		t := &b.Timer[i]
		if (t.Control & 0x0080) == 0 {
			continue
		}
		shift := uint((t.Control & 3) * 2) // prescale 1, 4, 16, 64
		t.SubTick += cycles
		step := uint16(1 << shift)
		for t.SubTick >= step {
			t.SubTick -= step
			t.Counter++
			if t.Counter == 0 {
				t.Counter = t.Reload
				if (t.Control & 0x0040) != 0 {
					if i == 0 {
						b.IF |= 0x0008 // Timer 0 IRQ bit
					} else {
						// Timer 1 fires FIQ if bit 8 of Control is set, else Timer 1 IRQ
						if (t.Control & 0x0100) != 0 {
							b.FIQPending = true
						} else {
							b.IF |= 0x0010
						}
					}
				}
			}
		}
	}
}

func (b *GBABus) Read8(addr uint32) byte {
	region := addr >> 24
	switch region {
	case 0x00:
		return b.BIOS[addr&(BIOSSize-1)]
	case 0x02:
		return b.EWRAM[addr&(EWRAMSize-1)]
	case 0x03:
		return b.IWRAM[addr&(IWRAMSize-1)]
	case 0x04:
		w := b.readIO16(addr &^ 1)
		if (addr & 1) != 0 {
			return byte(w >> 8)
		}
		return byte(w)
	case 0x08, 0x09, 0x0A, 0x0B:
		return b.ROM[addr&(ROMSize-1)]
	default:
		return 0
	}
}

func (b *GBABus) Read16(addr uint32) uint16 {
	a := addr &^ 1
	region := a >> 24
	switch region {
	case 0x00:
		off := a & (BIOSSize - 1)
		return binary.LittleEndian.Uint16(b.BIOS[off : off+2])
	case 0x02:
		off := a & (EWRAMSize - 1)
		return binary.LittleEndian.Uint16(b.EWRAM[off : off+2])
	case 0x03:
		off := a & (IWRAMSize - 1)
		return binary.LittleEndian.Uint16(b.IWRAM[off : off+2])
	case 0x04:
		return b.readIO16(a)
	case 0x08, 0x09, 0x0A, 0x0B:
		off := a & (ROMSize - 1)
		return binary.LittleEndian.Uint16(b.ROM[off : off+2])
	default:
		return 0
	}
}

func (b *GBABus) Read32(addr uint32) uint32 {
	a := addr &^ 3
	region := a >> 24
	switch region {
	case 0x00:
		off := a & (BIOSSize - 1)
		return binary.LittleEndian.Uint32(b.BIOS[off : off+4])
	case 0x02:
		off := a & (EWRAMSize - 1)
		return binary.LittleEndian.Uint32(b.EWRAM[off : off+4])
	case 0x03:
		off := a & (IWRAMSize - 1)
		return binary.LittleEndian.Uint32(b.IWRAM[off : off+4])
	case 0x04:
		lo := uint32(b.readIO16(a))
		hi := uint32(b.readIO16(a + 2))
		return lo | (hi << 16)
	case 0x08, 0x09, 0x0A, 0x0B:
		off := a & (ROMSize - 1)
		return binary.LittleEndian.Uint32(b.ROM[off : off+4])
	default:
		return 0
	}
}

// Read32Rotated implements ARM7TDMI unaligned LDR word rotation.
func (b *GBABus) Read32Rotated(addr uint32) uint32 {
	val := b.Read32(addr)
	rot := (addr & 3) * 8
	if rot != 0 {
		val = (val >> rot) | (val << (32 - rot))
	}
	return val
}

// Read16Rotated implements ARM7TDMI unaligned LDRH rotation.
func (b *GBABus) Read16Rotated(addr uint32) uint32 {
	val := uint32(b.Read16(addr))
	if (addr & 1) != 0 {
		val = (val >> 8) | (val << 24)
	}
	return val
}

func (b *GBABus) Write8(addr uint32, val byte) {
	region := addr >> 24
	switch region {
	case 0x02:
		b.EWRAM[addr&(EWRAMSize-1)] = val
	case 0x03:
		b.IWRAM[addr&(IWRAMSize-1)] = val
	case 0x04:
		b.writeIO16(addr&^1, uint16(val))
	}
}

func (b *GBABus) Write16(addr uint32, val uint16) {
	a := addr &^ 1
	region := a >> 24
	switch region {
	case 0x02:
		off := a & (EWRAMSize - 1)
		binary.LittleEndian.PutUint16(b.EWRAM[off:off+2], val)
	case 0x03:
		off := a & (IWRAMSize - 1)
		binary.LittleEndian.PutUint16(b.IWRAM[off:off+2], val)
	case 0x04:
		b.writeIO16(a, val)
	}
}

func (b *GBABus) Write32(addr uint32, val uint32) {
	a := addr &^ 3
	region := a >> 24
	switch region {
	case 0x02:
		off := a & (EWRAMSize - 1)
		binary.LittleEndian.PutUint32(b.EWRAM[off:off+4], val)
	case 0x03:
		off := a & (IWRAMSize - 1)
		binary.LittleEndian.PutUint32(b.IWRAM[off:off+4], val)
	case 0x04:
		if a == RegDMASAD {
			b.DMASAD = val
			return
		}
		if a == RegDMADAD {
			b.DMADAD = val
			return
		}
		if a == RegDMACNT {
			b.runDMA(val)
			return
		}
		b.writeIO16(a, uint16(val))
		b.writeIO16(a+2, uint16(val>>16))
	}
}

func (b *GBABus) readIO16(addr uint32) uint16 {
	switch addr {
	case RegTM0CNT:
		return b.Timer[0].Counter
	case RegTM0CTRL:
		return b.Timer[0].Control
	case RegTM1CNT:
		return b.Timer[1].Counter
	case RegTM1CTRL:
		return b.Timer[1].Control
	case RegIE:
		return b.IE
	case RegIF:
		return b.IF
	case RegIME:
		return b.IME
	default:
		return 0
	}
}

func (b *GBABus) writeIO16(addr uint32, val uint16) {
	switch addr {
	case RegTM0CNT:
		b.Timer[0].Reload = val
	case RegTM0CTRL:
		wasEnabled := (b.Timer[0].Control & 0x80) != 0
		b.Timer[0].Control = val
		if !wasEnabled && (val&0x80) != 0 {
			b.Timer[0].Counter = b.Timer[0].Reload
		}
	case RegTM1CNT:
		b.Timer[1].Reload = val
	case RegTM1CTRL:
		wasEnabled := (b.Timer[1].Control & 0x80) != 0
		b.Timer[1].Control = val
		if !wasEnabled && (val&0x80) != 0 {
			b.Timer[1].Counter = b.Timer[1].Reload
		}
	case RegIE:
		b.IE = val
	case RegIF:
		// GBA IF acknowledgement: writing 1 bits clears those pending flags
		b.IF &^= val
	case RegIME:
		b.IME = val & 1
	case RegFIQTRIG:
		if val != 0 {
			b.FIQPending = true
		}
	case RegHALT:
		if val != 0 {
			b.HaltReq = true
		}
	}
}

func (b *GBABus) runDMA(ctrl uint32) {
	if (ctrl & (1 << 31)) == 0 {
		return
	}
	count := ctrl & 0xFFFF
	if count == 0 {
		count = 0x10000
	}
	is32 := (ctrl & (1 << 26)) != 0
	src := b.DMASAD
	dst := b.DMADAD
	if is32 {
		// Fast bulk-memory copy when both in EWRAM/IWRAM
		if (src>>24) == 0x02 && (dst>>24) == 0x02 {
			sOff := src & (EWRAMSize - 1)
			dOff := dst & (EWRAMSize - 1)
			n := count * 4
			if sOff+n <= EWRAMSize && dOff+n <= EWRAMSize {
				copy(b.EWRAM[dOff:dOff+n], b.EWRAM[sOff:sOff+n])
				b.DMACount += count
				return
			}
		}
		for i := uint32(0); i < count; i++ {
			b.Write32(dst, b.Read32(src))
			src += 4
			dst += 4
		}
	} else {
		for i := uint32(0); i < count; i++ {
			b.Write16(dst, b.Read16(src))
			src += 2
			dst += 2
		}
	}
	b.DMACount += count
}
