package main

const (
	EgOff     byte = 0
	EgAttack  byte = 1
	EgDecay   byte = 2
	EgSustain byte = 3
	EgRelease byte = 4
)

var lfoCycles = [8]uint16{108, 77, 71, 67, 62, 44, 8, 5}

var detuneTable = [4][32]uint8{
	{0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0},
	{0, 0, 0, 0, 1, 1, 1, 1, 1, 1, 1, 1, 2, 2, 2, 2, 2, 3, 3, 3, 4, 4, 4, 5, 5, 6, 6, 7, 8, 8, 8, 8},
	{1, 1, 1, 1, 2, 2, 2, 2, 2, 3, 3, 3, 4, 4, 4, 5, 5, 6, 6, 7, 8, 8, 9, 10, 11, 12, 13, 14, 16, 16, 16, 16},
	{2, 2, 2, 2, 2, 3, 3, 3, 4, 4, 4, 5, 5, 6, 6, 7, 8, 8, 9, 10, 11, 12, 13, 14, 16, 17, 19, 20, 22, 22, 22, 22},
}

// YM2612 LFO PM table (8 PMS levels x 8 phase steps)
var lfoPmTable = [8][8]uint8{
	{0, 0, 0, 0, 0, 0, 0, 0},
	{0, 0, 0, 0, 1, 1, 1, 1},
	{0, 0, 0, 1, 1, 1, 2, 2},
	{0, 0, 1, 1, 2, 2, 3, 3},
	{0, 0, 1, 2, 2, 3, 4, 4},
	{0, 0, 1, 2, 3, 4, 5, 6},
	{0, 1, 2, 4, 5, 6, 8, 9},
	{0, 2, 4, 6, 8, 10, 12, 14},
}

// Standard 4-bit F-number note index -> keycode table
var fnumNoteTab = [16]uint8{0, 0, 0, 0, 0, 0, 0, 1, 2, 3, 3, 3, 3, 3, 3, 3}

var egStepTab = [64][8]uint8{
	{0, 0, 0, 0, 0, 0, 0, 0}, {0, 0, 0, 0, 0, 0, 0, 0}, {0, 1, 0, 1, 0, 1, 0, 1}, {0, 1, 0, 1, 0, 1, 0, 1},
	{0, 1, 0, 1, 0, 1, 0, 1}, {0, 1, 0, 1, 0, 1, 0, 1}, {0, 1, 1, 1, 0, 1, 1, 1}, {0, 1, 1, 1, 0, 1, 1, 1},
	{0, 1, 0, 1, 0, 1, 0, 1}, {0, 1, 0, 1, 1, 1, 0, 1}, {0, 1, 1, 1, 0, 1, 1, 1}, {0, 1, 1, 1, 1, 1, 1, 1},
	{0, 1, 0, 1, 0, 1, 0, 1}, {0, 1, 0, 1, 1, 1, 0, 1}, {0, 1, 1, 1, 0, 1, 1, 1}, {0, 1, 1, 1, 1, 1, 1, 1},
	{0, 1, 0, 1, 0, 1, 0, 1}, {0, 1, 0, 1, 1, 1, 0, 1}, {0, 1, 1, 1, 0, 1, 1, 1}, {0, 1, 1, 1, 1, 1, 1, 1},
	{0, 1, 0, 1, 0, 1, 0, 1}, {0, 1, 0, 1, 1, 1, 0, 1}, {0, 1, 1, 1, 0, 1, 1, 1}, {0, 1, 1, 1, 1, 1, 1, 1},
	{0, 1, 0, 1, 0, 1, 0, 1}, {0, 1, 0, 1, 1, 1, 0, 1}, {0, 1, 1, 1, 0, 1, 1, 1}, {0, 1, 1, 1, 1, 1, 1, 1},
	{0, 1, 0, 1, 0, 1, 0, 1}, {0, 1, 0, 1, 1, 1, 0, 1}, {0, 1, 1, 1, 0, 1, 1, 1}, {0, 1, 1, 1, 1, 1, 1, 1},
	{0, 1, 0, 1, 0, 1, 0, 1}, {0, 1, 0, 1, 1, 1, 0, 1}, {0, 1, 1, 1, 0, 1, 1, 1}, {0, 1, 1, 1, 1, 1, 1, 1},
	{0, 1, 0, 1, 0, 1, 0, 1}, {0, 1, 0, 1, 1, 1, 0, 1}, {0, 1, 1, 1, 0, 1, 1, 1}, {0, 1, 1, 1, 1, 1, 1, 1},
	{0, 1, 0, 1, 0, 1, 0, 1}, {0, 1, 0, 1, 1, 1, 0, 1}, {0, 1, 1, 1, 0, 1, 1, 1}, {0, 1, 1, 1, 1, 1, 1, 1},
	{0, 1, 0, 1, 0, 1, 0, 1}, {0, 1, 0, 1, 1, 1, 0, 1}, {0, 1, 1, 1, 0, 1, 1, 1}, {0, 1, 1, 1, 1, 1, 1, 1},
	{1, 1, 1, 1, 1, 1, 1, 1}, {1, 1, 1, 2, 1, 1, 1, 2}, {1, 2, 1, 2, 1, 2, 1, 2}, {1, 2, 2, 2, 1, 2, 2, 2},
	{2, 2, 2, 2, 2, 2, 2, 2}, {2, 2, 2, 4, 2, 2, 2, 4}, {2, 4, 2, 4, 2, 4, 2, 4}, {2, 4, 4, 4, 2, 4, 4, 4},
	{4, 4, 4, 4, 4, 4, 4, 4}, {4, 4, 4, 8, 4, 4, 4, 8}, {4, 8, 4, 8, 4, 8, 4, 8}, {4, 8, 8, 8, 4, 8, 8, 8},
	{8, 8, 8, 8, 8, 8, 8, 8}, {8, 8, 8, 8, 8, 8, 8, 8}, {8, 8, 8, 8, 8, 8, 8, 8}, {8, 8, 8, 8, 8, 8, 8, 8},
}

type Operator struct {
	dt  uint8
	mul uint8
	tl  uint8
	rs  uint8
	ar  uint8
	am  bool
	d1r uint8
	d2r uint8
	sl  uint8
	rr  uint8

	phase   uint32
	egState byte
	egLevel uint16
	keyOn   bool
}

type FmChannel struct {
	ops    [4]Operator // 0=S1, 1=S3, 2=S2, 3=S4 (hardware slot order, mapped cleanly)
	fnum   uint16
	block  uint8
	alg    uint8
	fb     uint8
	panL   bool
	panR   bool
	ams    uint8
	pms    uint8
	fbPrev [2]int32
}

type YM2612 struct {
	ch        [6]FmChannel
	lfoEn     bool
	lfoFreq   uint8
	lfoCnt    uint16
	lfoStep   uint8
	dacEn     bool
	dacSample uint8
	egClock   uint32
	sampleCnt uint32
}

func (y *YM2612) Reset() {
	for c := 0; c < 6; c++ {
		y.ch[c] = FmChannel{
			panL: true,
			panR: true,
		}
		for s := 0; s < 4; s++ {
			y.ch[c].ops[s].egLevel = 1023
			y.ch[c].ops[s].egState = EgOff
		}
	}
	y.lfoEn = false
	y.lfoFreq = 0
	y.lfoCnt = 0
	y.lfoStep = 0
	y.dacEn = false
	y.dacSample = 0x80
	y.egClock = 0
	y.sampleCnt = 0
}

func slotFromReg(reg uint32) int {
	// YM2612 slot bits (reg >> 2) & 3: 0->S1(0), 1->S3(2), 2->S2(1), 3->S4(3)
	switch (reg >> 2) & 3 {
	case 0:
		return 0
	case 1:
		return 2
	case 2:
		return 1
	default:
		return 3
	}
}

func (op *Operator) setKeyOn(on bool) {
	if on && !op.keyOn {
		op.keyOn = true
		op.phase = 0
		if (op.ar * 2) >= 62 {
			op.egState = EgDecay
			op.egLevel = 0
		} else {
			op.egState = EgAttack
		}
	} else if !on && op.keyOn {
		op.keyOn = false
		if op.egState != EgOff {
			op.egState = EgRelease
		}
	}
}

func (y *YM2612) WritePort(port uint32, reg uint32, val uint32) {
	if port == 0 {
		switch reg {
		case 0x22:
			y.lfoEn = (val & 0x08) != 0
			y.lfoFreq = byte(val & 0x07)
			if !y.lfoEn {
				y.lfoStep = 0
				y.lfoCnt = 0
			}
			return
		case 0x28:
			chIdx := int(val & 3)
			if chIdx == 3 {
				return
			}
			if (val & 4) != 0 {
				chIdx += 3
			}
			for s := 0; s < 4; s++ {
				y.ch[chIdx].ops[s].setKeyOn((val & (uint32(0x10) << uint(s))) != 0)
			}
			return
		case 0x2A:
			y.dacSample = byte(val)
			return
		case 0x2B:
			y.dacEn = (val & 0x80) != 0
			return
		}
	}

	if reg < 0x30 || reg > 0xB6 {
		return
	}
	chOff := int(reg & 3)
	if chOff == 3 {
		return
	}
	chIdx := chOff
	if port != 0 {
		chIdx += 3
	}

	if reg < 0xA0 {
		op := &y.ch[chIdx].ops[slotFromReg(reg)]
		switch reg & 0xF0 {
		case 0x30:
			op.dt = byte((val >> 4) & 7)
			op.mul = byte(val & 15)
		case 0x40:
			op.tl = byte(val & 0x7F)
		case 0x50:
			op.rs = byte((val >> 6) & 3)
			op.ar = byte(val & 0x1F)
		case 0x60:
			op.am = (val & 0x80) != 0
			op.d1r = byte(val & 0x1F)
		case 0x70:
			op.d2r = byte(val & 0x1F)
		case 0x80:
			op.sl = byte((val >> 4) & 0x0F)
			op.rr = byte(val & 0x0F)
		}
	} else {
		ch := &y.ch[chIdx]
		switch reg & 0xFC {
		case 0xA0:
			ch.fnum = (ch.fnum & 0x0700) | uint16(val)
		case 0xA4:
			ch.block = byte((val >> 3) & 7)
			ch.fnum = (ch.fnum & 0x00FF) | (uint16(val&7) << 8)
		case 0xB0:
			ch.fb = byte((val >> 3) & 7)
			ch.alg = byte(val & 7)
		case 0xB4:
			ch.panL = (val & 0x80) != 0
			ch.panR = (val & 0x40) != 0
			ch.ams = byte((val >> 4) & 3)
			ch.pms = byte(val & 7)
		}
	}
}

func (y *YM2612) stepLfo() {
	if !y.lfoEn {
		return
	}
	y.lfoCnt++
	if y.lfoCnt >= lfoCycles[y.lfoFreq] {
		y.lfoCnt = 0
		y.lfoStep = (y.lfoStep + 1) & 127
	}
}

func (y *YM2612) stepEnvelope(op *Operator, keyCode uint8) {
	var rate uint8
	switch op.egState {
	case EgOff:
		op.egLevel = 1023
		return
	case EgAttack:
		if op.ar == 0 {
			return
		}
		rate = op.ar*2 + (keyCode >> (3 - op.rs))
	case EgDecay:
		if op.d1r == 0 {
			return
		}
		rate = op.d1r*2 + (keyCode >> (3 - op.rs))
	case EgSustain:
		if op.d2r == 0 {
			return
		}
		rate = op.d2r*2 + (keyCode >> (3 - op.rs))
	case EgRelease:
		rate = (op.rr*2+1)*2 + (keyCode >> (3 - op.rs))
	}

	if rate > 63 {
		rate = 63
	}
	shift := 11 - int(rate>>2)
	if shift < 0 {
		shift = 0
	}
	mask := (uint32(1) << uint(shift)) - 1
	if (y.egClock & mask) != 0 {
		return
	}
	stepIdx := (y.egClock >> uint(shift)) & 7
	inc := uint16(egStepTab[rate][stepIdx])
	if inc == 0 {
		return
	}

	switch op.egState {
	case EgAttack:
		if op.egLevel == 0 {
			op.egState = EgDecay
		} else {
			dec := (uint32(op.egLevel) * uint32(inc)) >> 4
			if dec == 0 {
				dec = 1
			}
			if uint32(op.egLevel) <= dec {
				op.egLevel = 0
				op.egState = EgDecay
			} else {
				op.egLevel -= uint16(dec)
			}
		}
	case EgDecay:
		slTarget := uint16(op.sl) << 5
		if op.sl == 15 {
			slTarget = 31 << 5
		}
		op.egLevel += inc
		if op.egLevel >= 1023 {
			op.egLevel = 1023
			op.egState = EgOff
		} else if op.egLevel >= slTarget {
			op.egState = EgSustain
		}
	case EgSustain, EgRelease:
		op.egLevel += inc
		if op.egLevel >= 1023 {
			op.egLevel = 1023
			op.egState = EgOff
		}
	}
}

func (y *YM2612) stepPhase(ch *FmChannel, op *Operator, keyCode uint8) {
	fnum := int32(ch.fnum)
	if y.lfoEn && ch.pms != 0 {
		lfoQuarter := int(y.lfoStep >> 2) & 31
		pmIdx := lfoQuarter & 7
		if (lfoQuarter & 8) != 0 {
			pmIdx = 7 - pmIdx
		}
		delta := (int32(lfoPmTable[ch.pms][pmIdx]) * (fnum >> 5)) >> 4
		if (y.lfoStep & 64) != 0 {
			delta = -delta
		}
		fnum += delta
	}

	baseFreq := (uint32(fnum) << uint(ch.block)) >> 1
	dtVal := int32(detuneTable[op.dt&3][keyCode&31])
	if (op.dt & 4) != 0 {
		dtVal = -dtVal
	}
	freq := int32(baseFreq) + dtVal
	if freq < 0 {
		freq = 0
	}
	var phaseInc uint32
	if op.mul == 0 {
		phaseInc = uint32(freq) >> 1
	} else {
		phaseInc = uint32(freq) * uint32(op.mul)
	}
	op.phase = (op.phase + phaseInc) & 0xFFFFF
}

func opEval(phase20 uint32, envAtten uint16, mod int32) int32 {
	p := (int32(phase20>>10) + (mod >> 1)) & 0x3FF
	quad := (p >> 8) & 3
	idx := p & 0xFF
	if (quad & 1) != 0 {
		idx = 255 - idx
	}
	atten := uint32(logSinTab[idx]) + (uint32(envAtten) << 2)
	if atten >= 0x1FFF {
		return 0
	}
	expIdx := atten & 0xFF
	shift := atten >> 8
	val := int32(expTab[expIdx] << 2) >> uint(shift)
	if (quad & 2) != 0 {
		return -val
	}
	return val
}

func (y *YM2612) opEnvTotal(ch *FmChannel, op *Operator) uint16 {
	atten := uint32(op.egLevel) + (uint32(op.tl) << 3)
	if y.lfoEn && op.am && ch.ams != 0 {
		amVal := uint32(y.lfoStep)
		if amVal >= 64 {
			amVal = 127 - amVal
		}
		amShift := uint(3 - ch.ams)
		atten += (amVal << 1) >> amShift
	}
	if atten > 1023 {
		atten = 1023
	}
	return uint16(atten)
}

func quantize9BitDac(v int32) int32 {
	// Clamp 14-bit signed accumulator to 9-bit YM2612 DAC resolution with crossover ladder bias
	if v > 8191 {
		v = 8191
	} else if v < -8192 {
		v = -8192
	}
	q := v &^ 0x1F
	if q >= 0 {
		q += 16 // Authentic OPN2 zero-cross ladder bias
	}
	return q
}

func (y *YM2612) StepSample() (int32, int32) {
	y.sampleCnt++
	y.stepLfo()
	clockEg := (y.sampleCnt % 3) == 0
	if clockEg {
		y.egClock++
	}

	var mixL int32
	var mixR int32

	for c := 0; c < 6; c++ {
		ch := &y.ch[c]
		keyCode := (ch.block << 2) | fnumNoteTab[(ch.fnum>>7)&15]

		for s := 0; s < 4; s++ {
			if clockEg {
				y.stepEnvelope(&ch.ops[s], keyCode)
			}
			y.stepPhase(ch, &ch.ops[s], keyCode)
		}

		var out int32
		if c == 5 && y.dacEn {
			out = (int32(y.dacSample) - 128) << 6
		} else {
			// Operator 1 self-feedback
			var fbMod int32
			if ch.fb != 0 {
				fbMod = (ch.fbPrev[0] + ch.fbPrev[1]) >> uint(10-ch.fb)
			}
			s1 := opEval(ch.ops[0].phase, y.opEnvTotal(ch, &ch.ops[0]), fbMod)
			ch.fbPrev[1] = ch.fbPrev[0]
			ch.fbPrev[0] = s1

			e2 := y.opEnvTotal(ch, &ch.ops[1])
			e3 := y.opEnvTotal(ch, &ch.ops[2])
			e4 := y.opEnvTotal(ch, &ch.ops[3])

			switch ch.alg {
			case 0:
				s2 := opEval(ch.ops[1].phase, e2, s1)
				s3 := opEval(ch.ops[2].phase, e3, s2)
				out = opEval(ch.ops[3].phase, e4, s3)
			case 1:
				s2 := opEval(ch.ops[1].phase, e2, 0)
				s3 := opEval(ch.ops[2].phase, e3, s1+s2)
				out = opEval(ch.ops[3].phase, e4, s3)
			case 2:
				s2 := opEval(ch.ops[1].phase, e2, 0)
				s3 := opEval(ch.ops[2].phase, e3, s2)
				out = opEval(ch.ops[3].phase, e4, s1+s3)
			case 3:
				s2 := opEval(ch.ops[1].phase, e2, s1)
				s3 := opEval(ch.ops[2].phase, e3, 0)
				out = opEval(ch.ops[3].phase, e4, s2+s3)
			case 4:
				s2 := opEval(ch.ops[1].phase, e2, 0)
				s3 := opEval(ch.ops[2].phase, e3, s1)
				s4 := opEval(ch.ops[3].phase, e4, s2)
				out = s3 + s4
			case 5:
				s2 := opEval(ch.ops[1].phase, e2, s1)
				s3 := opEval(ch.ops[2].phase, e3, s1)
				s4 := opEval(ch.ops[3].phase, e4, s1)
				out = s2 + s3 + s4
			case 6:
				s2 := opEval(ch.ops[1].phase, e2, s1)
				s3 := opEval(ch.ops[2].phase, e3, 0)
				s4 := opEval(ch.ops[3].phase, e4, 0)
				out = s2 + s3 + s4
			default: // 7
				s2 := opEval(ch.ops[1].phase, e2, 0)
				s3 := opEval(ch.ops[2].phase, e3, 0)
				s4 := opEval(ch.ops[3].phase, e4, 0)
				out = s1 + s2 + s3 + s4
			}
		}

		q := quantize9BitDac(out)
		if ch.panL {
			mixL += q
		}
		if ch.panR {
			mixR += q
		}
	}

	return mixL, mixR
}
