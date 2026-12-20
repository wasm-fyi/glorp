package main

// Paula 4-Channel DMA Audio Synthesizer + Stereo AM/FM Modulation

type PaulaChannel struct {
	LC      uint32 // Reload DMA address in Chip RAM
	CurPT   uint32 // Active DMA address
	LEN     uint16 // Reload word count
	CurLEN  uint16 // Active remaining word count
	PER     uint16 // Period in Paula clock ticks (clamped >= 124)
	PerCnt  uint16
	VOL     uint16 // 0..64
	DAT     uint16 // 2 signed 8-bit PCM samples
	CurSamp int8
	NextHi  bool
	Enabled bool
}

type Paula struct {
	Ch     [4]PaulaChannel
	ADKCON uint16 // Bits 0..3: AM (use ch i to modulate ch i+1 vol); Bits 4..7: FM (period)
}

func (p *Paula) Reset() {
	for i := 0; i < 4; i++ {
		p.Ch[i] = PaulaChannel{PER: 200, VOL: 64, NextHi: true}
	}
	p.ADKCON = 0
}

func (p *Paula) TriggerDMA(ram *[ChipRAMSize]byte, idx int) {
	c := &p.Ch[idx]
	c.Enabled = true
	c.CurPT = c.LC
	c.CurLEN = c.LEN
	if c.CurLEN == 0 {
		c.CurLEN = 1
	}
	c.DAT = readChip16(ram, c.CurPT)
	c.CurPT += 2
	c.CurLEN--
	if c.CurLEN == 0 {
		c.CurPT = c.LC
		c.CurLEN = c.LEN
	}
	c.CurSamp = int8(c.DAT >> 8)
	c.NextHi = false
	per := c.PER
	if per < 124 {
		per = 124
	}
	c.PerCnt = per
}

// Step Paula by `ticks` color clocks, returning mixed stereo (left, right) 16-bit PCM
func (p *Paula) Step(ram *[ChipRAMSize]byte, ticks uint16) (int32, int32) {
	var modVal [4]int16
	var outCh [4]int32

	for i := 0; i < 4; i++ {
		c := &p.Ch[i]
		if !c.Enabled {
			continue
		}
		rem := ticks
		for rem > 0 {
			if c.PerCnt > rem {
				c.PerCnt -= rem
				rem = 0
			} else {
				rem -= c.PerCnt
				if c.NextHi {
					c.DAT = readChip16(ram, c.CurPT)
					c.CurPT += 2
					if c.CurLEN > 0 {
						c.CurLEN--
					}
					if c.CurLEN == 0 {
						c.CurPT = c.LC
						c.CurLEN = c.LEN
					}
					c.CurSamp = int8(c.DAT >> 8)
					c.NextHi = false
				} else {
					c.CurSamp = int8(c.DAT & 0xFF)
					c.NextHi = true
				}

				per := c.PER
				if per < 124 {
					per = 124
				}
				// Apply FM modulation from previous channel if ADKCON bit (4 + i - 1) set
				if i > 0 && (p.ADKCON&(1<<uint(3+i))) != 0 {
					adj := int32(per) + int32(modVal[i-1]>>2)
					if adj < 124 {
						adj = 124
					}
					per = uint16(adj)
				}
				c.PerCnt = per
			}
		}

		vol := int32(c.VOL)
		if vol > 64 {
			vol = 64
		}
		// Apply AM modulation from previous channel if ADKCON bit (i - 1) set
		if i > 0 && (p.ADKCON&(1<<uint(i-1))) != 0 {
			vol = (vol * int32(uint8(modVal[i-1])&0x3F)) >> 6
		}
		modVal[i] = int16(c.CurSamp)
		outCh[i] = int32(c.CurSamp) * vol
	}

	// Authentic Paula stereo panning: Ch0 & Ch3 -> Left; Ch1 & Ch2 -> Right
	left := outCh[0] + outCh[3]
	right := outCh[1] + outCh[2]
	return left, right
}
