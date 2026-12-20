package main

type CtcChannel struct {
	control      uint8
	timeConst    uint16 // 1..256 (0 written -> 256)
	downCounter  uint16
	prescaler    uint16
	awaitingTC   bool
	waitingTrig  bool
	prevTrig     bool
	pendingInt   bool
	underService bool
	zcCount      uint32
}

type Z80CTC struct {
	ch         [4]CtcChannel
	baseVector uint8
}

func (c *Z80CTC) Reset() {
	*c = Z80CTC{}
	for i := 0; i < 4; i++ {
		c.ch[i].timeConst = 256
		c.ch[i].downCounter = 256
	}
}

func (c *Z80CTC) Write(reg uint8, val uint8) {
	idx := int(reg & 3)
	ch := &c.ch[idx]

	if ch.awaitingTC {
		if val == 0 {
			ch.timeConst = 256
		} else {
			ch.timeConst = uint16(val)
		}
		ch.downCounter = ch.timeConst
		ch.prescaler = 0
		ch.awaitingTC = false
		ch.waitingTrig = (ch.control & 0x40) == 0 && (ch.control&0x08) != 0
		return
	}

	if (val & 0x01) == 0 {
		// Interrupt vector word (shared across all 4 channels; bits 7..3)
		c.baseVector = val & 0xF8
		return
	}

	ch.control = val
	if (val & 0x02) != 0 {
		// Software reset stops counting and clears pending interrupt
		ch.pendingInt = false
		ch.prescaler = 0
	}
	if (val & 0x04) != 0 {
		ch.awaitingTC = true
	} else {
		ch.waitingTrig = (val & 0x40) == 0 && (val&0x08) != 0
	}
	if (val & 0x80) == 0 {
		ch.pendingInt = false
	}
}

func (c *Z80CTC) Step(trgMask uint8) uint8 {
	var zcOut uint8
	for i := 0; i < 4; i++ {
		ch := &c.ch[i]
		trigPin := ((trgMask >> uint(i)) & 1) != 0
		rising := !ch.prevTrig && trigPin
		falling := ch.prevTrig && !trigPin
		ch.prevTrig = trigPin
		activeEdge := rising
		if (ch.control & 0x10) == 0 {
			activeEdge = falling
		}

		// Skip stopped channel (reset bit set without new time constant)
		if (ch.control&0x02) != 0 && !ch.awaitingTC && ch.downCounter == 0 {
			continue
		}

		if ch.awaitingTC {
			continue
		}

		var pulse bool
		if (ch.control & 0x40) != 0 {
			// Counter mode: counts external CLK/TRG edges
			if activeEdge {
				pulse = true
			}
		} else {
			// Timer mode: prescaler 16 or 256
			if ch.waitingTrig {
				if activeEdge {
					ch.waitingTrig = false
				}
			}
			if !ch.waitingTrig {
				limit := uint16(16)
				if (ch.control & 0x20) != 0 {
					limit = 256
				}
				ch.prescaler++
				if ch.prescaler >= limit {
					ch.prescaler = 0
					pulse = true
				}
			}
		}

		if pulse {
			if ch.downCounter <= 1 {
				ch.downCounter = ch.timeConst
				zcOut |= 1 << uint(i)
				ch.zcCount++
				if (ch.control & 0x80) != 0 {
					ch.pendingInt = true
				}
			} else {
				ch.downCounter--
			}
		}
	}
	return zcOut
}

func (c *Z80CTC) HasInt(iei bool) bool {
	if !iei {
		return false
	}
	for i := 0; i < 4; i++ {
		if c.ch[i].underService {
			return false
		}
		if c.ch[i].pendingInt {
			return true
		}
	}
	return false
}

func (c *Z80CTC) AckInt(iei bool) (uint8, bool, bool) {
	if !iei {
		return 0, false, false
	}
	for i := 0; i < 4; i++ {
		if c.ch[i].underService {
			return 0, false, false
		}
		if c.ch[i].pendingInt {
			c.ch[i].pendingInt = false
			c.ch[i].underService = true
			return c.baseVector | uint8(i<<1), true, false
		}
	}
	return 0, false, true
}

func (c *Z80CTC) Reti(iei bool) (bool, bool) {
	if !iei {
		return false, false
	}
	for i := 0; i < 4; i++ {
		if c.ch[i].underService {
			c.ch[i].underService = false
			return true, false
		}
	}
	return false, true
}
