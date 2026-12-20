package main

const (
	PioModeOutput     = 0
	PioModeInput      = 1
	PioModeBidir      = 2
	PioModeBitControl = 3
)

type PioPort struct {
	mode         uint8
	vector       uint8
	ioDirMask    uint8
	intCtrl      uint8
	intMask      uint8
	outLatch     uint8
	inPins       uint8
	rdy          bool
	prevStb      bool
	prevMatch    bool
	awaitingDir  bool
	awaitingMask bool
	pendingInt   bool
	underService bool
	matchCount   uint32
}

type Z80PIO struct {
	ports [2]PioPort
}

func (p *Z80PIO) Reset() {
	*p = Z80PIO{}
	for i := 0; i < 2; i++ {
		p.ports[i].mode = PioModeInput
		p.ports[i].intMask = 0xFF
		p.ports[i].ioDirMask = 0xFF
	}
}

func (p *Z80PIO) WriteCtrl(portIdx int, val uint8) {
	port := &p.ports[portIdx&1]

	if port.awaitingDir {
		port.ioDirMask = val
		port.awaitingDir = false
		return
	}
	if port.awaitingMask {
		port.intMask = val
		port.awaitingMask = false
		port.evalBitMatch()
		return
	}

	if (val & 0x01) == 0 {
		// Interrupt vector word (even bit 0 = 0)
		port.vector = val
		return
	}

	switch val & 0x0F {
	case 0x0F:
		// Mode select word (bits 7..6)
		port.mode = (val >> 6) & 3
		if port.mode == PioModeBitControl {
			port.awaitingDir = true
		}
	case 0x07:
		// Interrupt control word
		port.intCtrl = val
		if (val & 0x10) != 0 {
			port.awaitingMask = true
		}
		if (val & 0x80) == 0 {
			port.pendingInt = false
		} else {
			port.evalBitMatch()
		}
	case 0x03:
		// Enable/disable interrupt flip-flop (bit 7)
		if (val & 0x80) != 0 {
			port.intCtrl |= 0x80
			port.evalBitMatch()
		} else {
			port.intCtrl &^= 0x80
			port.pendingInt = false
		}
	}
}

func (p *Z80PIO) WriteData(portIdx int, val uint8) {
	port := &p.ports[portIdx&1]
	port.outLatch = val
	if port.mode == PioModeOutput || port.mode == PioModeBidir {
		port.rdy = true
	}
	if port.mode == PioModeBitControl {
		port.evalBitMatch()
	}
}

func (p *Z80PIO) ReadData(portIdx int) uint8 {
	port := &p.ports[portIdx&1]
	if port.mode == PioModeBitControl {
		return (port.inPins & port.ioDirMask) | (port.outLatch & ^port.ioDirMask)
	}
	if port.mode == PioModeOutput {
		return port.outLatch
	}
	return port.inPins
}

func (p *Z80PIO) SetPins(portIdx int, pins uint8, stb bool) {
	port := &p.ports[portIdx&1]
	port.inPins = pins

	stbRising := !port.prevStb && stb
	port.prevStb = stb

	if port.mode == PioModeInput && stbRising {
		port.rdy = false
		if (port.intCtrl & 0x80) != 0 {
			port.pendingInt = true
		}
	} else if port.mode == PioModeBitControl {
		port.evalBitMatch()
	}
}

func (port *PioPort) evalBitMatch() {
	if port.mode != PioModeBitControl {
		return
	}
	// Monitored pins are those where intMask bit == 0
	monitored := ^port.intMask
	if monitored == 0 {
		port.prevMatch = false
		return
	}

	effective := (port.inPins & port.ioDirMask) | (port.outLatch & ^port.ioDirMask)
	activeHigh := (port.intCtrl & 0x20) != 0
	andLogic := (port.intCtrl & 0x40) != 0

	var match bool
	if activeHigh {
		if andLogic {
			match = (effective & monitored) == monitored
		} else {
			match = (effective & monitored) != 0
		}
	} else {
		inv := ^effective
		if andLogic {
			match = (inv & monitored) == monitored
		} else {
			match = (inv & monitored) != 0
		}
	}

	if match && !port.prevMatch {
		port.matchCount++
		if (port.intCtrl & 0x80) != 0 {
			port.pendingInt = true
		}
	}
	port.prevMatch = match
}

func (p *Z80PIO) HasInt(iei bool) bool {
	if !iei {
		return false
	}
	for i := 0; i < 2; i++ {
		if p.ports[i].underService {
			return false
		}
		if p.ports[i].pendingInt {
			return true
		}
	}
	return false
}

func (p *Z80PIO) AckInt(iei bool) (uint8, bool, bool) {
	if !iei {
		return 0, false, false
	}
	for i := 0; i < 2; i++ {
		if p.ports[i].underService {
			return 0, false, false
		}
		if p.ports[i].pendingInt {
			p.ports[i].pendingInt = false
			p.ports[i].underService = true
			return p.ports[i].vector, true, false
		}
	}
	return 0, false, true
}

func (p *Z80PIO) Reti(iei bool) (bool, bool) {
	if !iei {
		return false, false
	}
	for i := 0; i < 2; i++ {
		if p.ports[i].underService {
			p.ports[i].underService = false
			return true, false
		}
	}
	return false, true
}
