package main

const (
	rcTop           uint32 = 0xFFFFFFFF
	rcHalf          uint32 = 0x80000000
	rcQuarter       uint32 = 0x40000000
	rcThreeQuarters uint32 = 0xC0000000
)

// ArithEncoder implements a 32-bit exact integer arithmetic encoder with E1/E2/E3 scaling.
type ArithEncoder struct {
	low       uint32
	high      uint32
	underflow uint32
	out       []byte
	outLen    int
	bitBuf    byte
	bitCount  uint8
}

func (e *ArithEncoder) Reset(buf []byte) {
	e.low = 0
	e.high = rcTop
	e.underflow = 0
	e.out = buf
	e.outLen = 0
	e.bitBuf = 0
	e.bitCount = 0
}

func (e *ArithEncoder) writeBit(b uint32) {
	e.bitBuf = (e.bitBuf << 1) | byte(b&1)
	e.bitCount++
	if e.bitCount == 8 {
		if e.outLen < len(e.out) {
			e.out[e.outLen] = e.bitBuf
		}
		e.outLen++
		e.bitBuf = 0
		e.bitCount = 0
	}
}

func (e *ArithEncoder) bitPlusFollow(b uint32) {
	e.writeBit(b)
	inv := b ^ 1
	for e.underflow > 0 {
		e.writeBit(inv)
		e.underflow--
	}
}

func (e *ArithEncoder) Encode(cumLow, cumHigh, total uint32) {
	rng := uint64(e.high) - uint64(e.low) + 1
	e.high = e.low + uint32((rng*uint64(cumHigh))/uint64(total)-1)
	e.low = e.low + uint32((rng*uint64(cumLow))/uint64(total))

	for {
		if e.high < rcHalf {
			e.bitPlusFollow(0)
		} else if e.low >= rcHalf {
			e.bitPlusFollow(1)
			e.low -= rcHalf
			e.high -= rcHalf
		} else if e.low >= rcQuarter && e.high < rcThreeQuarters {
			e.underflow++
			e.low -= rcQuarter
			e.high -= rcQuarter
		} else {
			break
		}
		e.low <<= 1
		e.high = (e.high << 1) | 1
	}
}

func (e *ArithEncoder) Finish() int {
	e.underflow++
	if e.low < rcQuarter {
		e.bitPlusFollow(0)
	} else {
		e.bitPlusFollow(1)
	}
	if e.bitCount > 0 {
		e.bitBuf <<= (8 - e.bitCount)
		if e.outLen < len(e.out) {
			e.out[e.outLen] = e.bitBuf
		}
		e.outLen++
		e.bitBuf = 0
		e.bitCount = 0
	}
	return e.outLen
}

// ArithDecoder implements the exact matching 32-bit integer arithmetic decoder.
type ArithDecoder struct {
	low     uint32
	high    uint32
	value   uint32
	in      []byte
	bytePos int
	bitMask byte
	curByte byte
}

func (d *ArithDecoder) readBit() uint32 {
	if d.bitMask == 0 {
		if d.bytePos < len(d.in) {
			d.curByte = d.in[d.bytePos]
			d.bytePos++
		} else {
			d.curByte = 0
		}
		d.bitMask = 0x80
	}
	var bit uint32
	if (d.curByte & d.bitMask) != 0 {
		bit = 1
	}
	d.bitMask >>= 1
	return bit
}

func (d *ArithDecoder) Reset(in []byte) {
	d.low = 0
	d.high = rcTop
	d.value = 0
	d.in = in
	d.bytePos = 0
	d.bitMask = 0
	d.curByte = 0
	for i := 0; i < 32; i++ {
		d.value = (d.value << 1) | d.readBit()
	}
}

func (d *ArithDecoder) GetTarget(total uint32) uint32 {
	rng := uint64(d.high) - uint64(d.low) + 1
	offset := uint64(d.value) - uint64(d.low)
	return uint32(((offset+1)*uint64(total) - 1) / rng)
}

func (d *ArithDecoder) Decode(cumLow, cumHigh, total uint32) {
	rng := uint64(d.high) - uint64(d.low) + 1
	d.high = d.low + uint32((rng*uint64(cumHigh))/uint64(total)-1)
	d.low = d.low + uint32((rng*uint64(cumLow))/uint64(total))

	for {
		if d.high < rcHalf {
			// no offset adjustment
		} else if d.low >= rcHalf {
			d.value -= rcHalf
			d.low -= rcHalf
			d.high -= rcHalf
		} else if d.low >= rcQuarter && d.high < rcThreeQuarters {
			d.value -= rcQuarter
			d.low -= rcQuarter
			d.high -= rcQuarter
		} else {
			break
		}
		d.low <<= 1
		d.high = (d.high << 1) | 1
		d.value = (d.value << 1) | d.readBit()
	}
}
