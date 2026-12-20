package main

// Intel 8253 Programmable Interval Timer (3 channels, modes 0..5, binary & BCD)

type PitChannel struct {
	mode       uint8
	rwMode     uint8
	bcd        bool
	gate       bool
	prevGate   bool
	out        bool
	count      uint16
	reload     uint16
	latch      uint16
	latched    bool
	writeLo    bool
	readLo     bool
	armed      bool
	counting   bool
	strobeDone bool
	nullCount  bool
	oddHalf    bool
}

type Pit8253 struct {
	ch [3]PitChannel
}

func (p *Pit8253) Reset() {
	for i := 0; i < 3; i++ {
		p.ch[i] = PitChannel{
			rwMode:   3,
			gate:     true,
			prevGate: true,
			out:      true,
			writeLo:  true,
			readLo:   true,
		}
	}
}

func decBcd16(v uint16) uint16 {
	d0 := v & 0x000F
	d1 := (v >> 4) & 0x000F
	d2 := (v >> 8) & 0x000F
	d3 := (v >> 12) & 0x000F

	if d0 > 0 {
		d0--
	} else {
		d0 = 9
		if d1 > 0 {
			d1--
		} else {
			d1 = 9
			if d2 > 0 {
				d2--
			} else {
				d2 = 9
				if d3 > 0 {
					d3--
				} else {
					d3 = 9
				}
			}
		}
	}
	return (d3 << 12) | (d2 << 8) | (d1 << 4) | d0
}

func decCounter(v uint16, bcd bool, step uint16) uint16 {
	if !bcd {
		return v - step
	}
	for i := uint16(0); i < step; i++ {
		v = decBcd16(v)
	}
	return v
}

func (c *PitChannel) loadReloadIntoCount() {
	c.count = c.reload
	c.nullCount = false
	c.oddHalf = (c.reload & 1) != 0
}

func (p *Pit8253) SetGate(idx int, high bool) {
	c := &p.ch[idx&3]
	rising := !c.prevGate && high
	c.prevGate = c.gate
	c.gate = high

	switch c.mode {
	case 1:
		if rising && c.armed {
			c.loadReloadIntoCount()
			c.counting = true
			c.out = false
		}
	case 2, 3:
		if !high {
			c.out = true
		} else if rising && c.armed {
			c.loadReloadIntoCount()
			c.counting = true
			c.out = true
		}
	case 5:
		if rising && c.armed {
			c.loadReloadIntoCount()
			c.counting = true
			c.strobeDone = false
			c.out = true
		}
	}
}

func (p *Pit8253) WritePort(port uint8, val uint8) {
	if port == 3 {
		sc := (val >> 6) & 3
		if sc == 3 {
			// Intel 8253 ignores SC=11 (no read-back command on 8253)
			return
		}
		c := &p.ch[sc]
		rw := (val >> 4) & 3
		if rw == 0 {
			// Counter Latch Command
			if !c.latched {
				c.latch = c.count
				c.latched = true
				c.readLo = true
			}
			return
		}
		mode := (val >> 1) & 7
		if mode >= 6 {
			mode -= 4
		}
		c.rwMode = rw
		c.mode = mode
		c.bcd = (val & 1) != 0
		c.writeLo = (rw == 1 || rw == 3)
		c.readLo = (rw == 1 || rw == 3)
		c.latched = false
		c.armed = false
		c.counting = false
		c.strobeDone = false
		c.nullCount = true
		c.out = (mode != 0)
		return
	}

	c := &p.ch[port&3]
	done := false
	switch c.rwMode {
	case 1: // LSB only
		c.reload = (c.reload & 0xFF00) | uint16(val)
		done = true
	case 2: // MSB only
		c.reload = (c.reload & 0x00FF) | (uint16(val) << 8)
		done = true
	case 3: // LSB then MSB
		if c.writeLo {
			c.reload = (c.reload & 0xFF00) | uint16(val)
			c.writeLo = false
			if c.mode == 0 {
				c.counting = false
				c.out = false
			}
		} else {
			c.reload = (c.reload & 0x00FF) | (uint16(val) << 8)
			c.writeLo = true
			done = true
		}
	}

	if done {
		c.armed = true
		switch c.mode {
		case 0:
			c.loadReloadIntoCount()
			c.counting = true
			c.out = false
		case 1, 5:
			// Hardware triggered on GATE rising edge
			c.nullCount = true
		case 2, 3:
			if !c.counting {
				c.loadReloadIntoCount()
				c.counting = true
			}
			c.out = true
		case 4:
			c.loadReloadIntoCount()
			c.counting = true
			c.strobeDone = false
			c.out = true
		}
	}
}

func (p *Pit8253) ReadPort(port uint8) uint8 {
	if port >= 3 {
		return 0xFF
	}
	c := &p.ch[port]
	src := c.count
	if c.latched {
		src = c.latch
	}

	var out uint8
	switch c.rwMode {
	case 1:
		out = uint8(src & 0xFF)
		c.latched = false
	case 2:
		out = uint8(src >> 8)
		c.latched = false
	default:
		if c.readLo {
			out = uint8(src & 0xFF)
			c.readLo = false
		} else {
			out = uint8(src >> 8)
			c.readLo = true
			c.latched = false
		}
	}
	return out
}

func (p *Pit8253) ClockChannel(idx int) bool {
	c := &p.ch[idx&3]
	if !c.counting {
		return c.out
	}

	switch c.mode {
	case 0:
		if c.gate {
			c.count = decCounter(c.count, c.bcd, 1)
			if c.count == 0 {
				c.out = true
			}
		}
	case 1:
		// Gate only triggers, does not pause counting
		c.count = decCounter(c.count, c.bcd, 1)
		if c.count == 0 {
			c.out = true
		}
	case 2:
		if c.gate {
			if c.count == 1 {
				c.loadReloadIntoCount()
				c.out = true
			} else {
				c.count = decCounter(c.count, c.bcd, 1)
				if c.count == 1 {
					c.out = false
				}
			}
		}
	case 3:
		if c.gate {
			// Square wave decrements by 2; handles odd reload counts asymmetrically
			if c.count <= 2 {
				if c.out && c.oddHalf {
					// Extra 1-cycle high phase on odd counts
					if c.count == 2 {
						c.count = 1
						break
					}
				}
				c.out = !c.out
				c.loadReloadIntoCount()
				if c.oddHalf && !c.out {
					// Low phase is (N-1)/2 -> mask LSB
					c.count = decCounter(c.count, c.bcd, 1)
				}
			} else {
				c.count = decCounter(c.count, c.bcd, 2)
			}
		}
	case 4:
		if c.gate {
			if c.strobeDone {
				c.out = true
				c.count = decCounter(c.count, c.bcd, 1)
			} else {
				c.count = decCounter(c.count, c.bcd, 1)
				if c.count == 0 {
					c.out = false
					c.strobeDone = true
				}
			}
		}
	case 5:
		if c.strobeDone {
			c.out = true
			c.count = decCounter(c.count, c.bcd, 1)
		} else {
			c.count = decCounter(c.count, c.bcd, 1)
			if c.count == 0 {
				c.out = false
				c.strobeDone = true
			}
		}
	}

	return c.out
}

func (p *Pit8253) ClockAll(cycles int, hash *uint64) {
	for i := 0; i < cycles; i++ {
		var bits uint64
		for ch := 0; ch < 3; ch++ {
			if p.ClockChannel(ch) {
				bits |= 1 << uint(ch)
			}
		}
		*hash = (*hash ^ bits) * 1099511628211
	}
}
