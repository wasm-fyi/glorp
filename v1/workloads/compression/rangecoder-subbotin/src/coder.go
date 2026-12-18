package main

const (
	rcTop uint32 = 1 << 24
	rcBot uint32 = 1 << 16
)

// SubbotinEncoder implements Dmitry Subbotin's carryless byte-renormalized range coder.
type SubbotinEncoder struct {
	low    uint32
	rang   uint32
	out    []byte
	outLen int
}

func (e *SubbotinEncoder) Reset(dst []byte) {
	e.low = 0
	e.rang = 0xFFFFFFFF
	e.out = dst
	e.outLen = 0
}

func (e *SubbotinEncoder) emitByte(b byte) {
	if e.outLen < len(e.out) {
		e.out[e.outLen] = b
	}
	e.outLen++
}

func (e *SubbotinEncoder) Encode(cum, freq, total uint32) {
	r := e.rang / total
	e.low += cum * r
	e.rang = freq * r

	for (e.low^(e.low+e.rang)) < rcTop || e.rang < rcBot {
		if (e.low^(e.low+e.rang)) >= rcTop && e.rang < rcBot {
			e.rang = uint32(-int32(e.low)) & (rcBot - 1)
		}
		e.emitByte(byte(e.low >> 24))
		e.rang <<= 8
		e.low <<= 8
	}
}

func (e *SubbotinEncoder) Finish() int {
	for i := 0; i < 4; i++ {
		e.emitByte(byte(e.low >> 24))
		e.low <<= 8
	}
	return e.outLen
}

// SubbotinDecoder implements the matching carryless byte-renormalized range decoder.
type SubbotinDecoder struct {
	low  uint32
	rang uint32
	code uint32
	in   []byte
	pos  int
}

func (d *SubbotinDecoder) readByte() uint32 {
	if d.pos < len(d.in) {
		b := d.in[d.pos]
		d.pos++
		return uint32(b)
	}
	return 0
}

func (d *SubbotinDecoder) Reset(src []byte) {
	d.low = 0
	d.rang = 0xFFFFFFFF
	d.code = 0
	d.in = src
	d.pos = 0
	for i := 0; i < 4; i++ {
		d.code = (d.code << 8) | d.readByte()
	}
}

func (d *SubbotinDecoder) DecodeSymbol(m *AdaptiveModel) byte {
	r := d.rang / m.total
	target := (d.code - d.low) / r
	if target >= m.total {
		target = m.total - 1
	}
	sym, cum, freq := m.FindByCount(target)

	d.low += cum * r
	d.rang = freq * r

	for (d.low^(d.low+d.rang)) < rcTop || d.rang < rcBot {
		if (d.low^(d.low+d.rang)) >= rcTop && d.rang < rcBot {
			d.rang = uint32(-int32(d.low)) & (rcBot - 1)
		}
		d.code = (d.code << 8) | d.readByte()
		d.rang <<= 8
		d.low <<= 8
	}
	return sym
}
