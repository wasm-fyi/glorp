package main

import (
	"encoding/binary"
	"math"
)

const (
	EncapCdrBE   uint16 = 0x0000
	EncapCdrLE   uint16 = 0x0001
	EncapPlCdrBE uint16 = 0x0002
	EncapPlCdrLE uint16 = 0x0003
)

type CdrEncoder struct {
	buf    []byte
	pos    int
	origin int
	order  binary.ByteOrder
	encap  uint16
}

func (e *CdrEncoder) Reset(backing []byte, encap uint16) {
	e.buf = backing
	e.pos = 0
	e.origin = 4
	e.encap = encap
	if encap == EncapCdrBE || encap == EncapPlCdrBE {
		e.order = binary.BigEndian
	} else {
		e.order = binary.LittleEndian
	}
	// OMG RTPS/DDS CDR 4-byte representation header:
	// [0] = 0x00, [1] = encapKind (0=CDR_BE, 1=CDR_LE, 2=PL_CDR_BE, 3=PL_CDR_LE), [2..3] = options (0x0000)
	e.buf[0] = 0x00
	e.buf[1] = byte(encap & 0xFF)
	e.buf[2] = 0x00
	e.buf[3] = 0x00
	e.pos = 4
}

func (e *CdrEncoder) Bytes() []byte {
	return e.buf[:e.pos]
}

func (e *CdrEncoder) Align(n int) {
	rel := e.pos - e.origin
	rem := rel & (n - 1)
	if rem != 0 {
		pad := n - rem
		for i := 0; i < pad; i++ {
			e.buf[e.pos+i] = 0
		}
		e.pos += pad
	}
}

func (e *CdrEncoder) WriteUint8(v uint8) {
	e.buf[e.pos] = v
	e.pos++
}

func (e *CdrEncoder) WriteBool(v bool) {
	if v {
		e.WriteUint8(1)
	} else {
		e.WriteUint8(0)
	}
}

func (e *CdrEncoder) WriteUint16(v uint16) {
	e.Align(2)
	e.order.PutUint16(e.buf[e.pos:e.pos+2], v)
	e.pos += 2
}

func (e *CdrEncoder) WriteInt32(v int32) {
	e.Align(4)
	e.order.PutUint32(e.buf[e.pos:e.pos+4], uint32(v))
	e.pos += 4
}

func (e *CdrEncoder) WriteUint32(v uint32) {
	e.Align(4)
	e.order.PutUint32(e.buf[e.pos:e.pos+4], v)
	e.pos += 4
}

func (e *CdrEncoder) WriteInt64(v int64) {
	e.Align(8)
	e.order.PutUint64(e.buf[e.pos:e.pos+8], uint64(v))
	e.pos += 8
}

func (e *CdrEncoder) WriteUint64(v uint64) {
	e.Align(8)
	e.order.PutUint64(e.buf[e.pos:e.pos+8], v)
	e.pos += 8
}

func (e *CdrEncoder) WriteFloat32(v float32) {
	e.WriteUint32(math.Float32bits(v))
}

func (e *CdrEncoder) WriteFloat64(v float64) {
	e.WriteUint64(math.Float64bits(v))
}

func (e *CdrEncoder) WriteString(s string) {
	// CDR string: uint32 length INCLUDING trailing NUL byte, then raw bytes + 0x00
	e.WriteUint32(uint32(len(s) + 1))
	copy(e.buf[e.pos:e.pos+len(s)], s)
	e.pos += len(s)
	e.buf[e.pos] = 0
	e.pos++
}

func (e *CdrEncoder) BeginParam(pid uint16) (lenOff int, valStart int) {
	e.Align(4)
	e.order.PutUint16(e.buf[e.pos:e.pos+2], pid)
	lenOff = e.pos + 2
	e.pos += 4
	valStart = e.pos
	return lenOff, valStart
}

func (e *CdrEncoder) EndParam(lenOff int, valStart int) {
	e.Align(4)
	paramLen := e.pos - valStart
	e.order.PutUint16(e.buf[lenOff:lenOff+2], uint16(paramLen))
}

func (e *CdrEncoder) WriteParamSentinel() {
	e.Align(4)
	e.order.PutUint16(e.buf[e.pos:e.pos+2], 0x0001) // PID_SENTINEL
	e.order.PutUint16(e.buf[e.pos+2:e.pos+4], 0)
	e.pos += 4
}

type CdrDecoder struct {
	buf    []byte
	pos    int
	origin int
	order  binary.ByteOrder
	encap  uint16
}

func (d *CdrDecoder) Init(data []byte) bool {
	if len(data) < 4 || data[0] != 0x00 {
		return false
	}
	d.buf = data
	d.encap = uint16(data[1])
	if d.encap == EncapCdrBE || d.encap == EncapPlCdrBE {
		d.order = binary.BigEndian
	} else if d.encap == EncapCdrLE || d.encap == EncapPlCdrLE {
		d.order = binary.LittleEndian
	} else {
		return false
	}
	d.origin = 4
	d.pos = 4
	return true
}

func (d *CdrDecoder) Align(n int) bool {
	rel := d.pos - d.origin
	rem := rel & (n - 1)
	if rem != 0 {
		pad := n - rem
		if d.pos+pad > len(d.buf) {
			return false
		}
		d.pos += pad
	}
	return true
}

func (d *CdrDecoder) ReadUint8() (uint8, bool) {
	if d.pos+1 > len(d.buf) {
		return 0, false
	}
	v := d.buf[d.pos]
	d.pos++
	return v, true
}

func (d *CdrDecoder) ReadBool() (bool, bool) {
	v, ok := d.ReadUint8()
	if !ok || v > 1 {
		return false, false
	}
	return v == 1, true
}

func (d *CdrDecoder) ReadUint16() (uint16, bool) {
	if !d.Align(2) || d.pos+2 > len(d.buf) {
		return 0, false
	}
	v := d.order.Uint16(d.buf[d.pos : d.pos+2])
	d.pos += 2
	return v, true
}

func (d *CdrDecoder) ReadInt32() (int32, bool) {
	v, ok := d.ReadUint32()
	return int32(v), ok
}

func (d *CdrDecoder) ReadUint32() (uint32, bool) {
	if !d.Align(4) || d.pos+4 > len(d.buf) {
		return 0, false
	}
	v := d.order.Uint32(d.buf[d.pos : d.pos+4])
	d.pos += 4
	return v, true
}

func (d *CdrDecoder) ReadUint64() (uint64, bool) {
	if !d.Align(8) || d.pos+8 > len(d.buf) {
		return 0, false
	}
	v := d.order.Uint64(d.buf[d.pos : d.pos+8])
	d.pos += 8
	return v, true
}

func (d *CdrDecoder) ReadFloat32() (float32, bool) {
	bits, ok := d.ReadUint32()
	if !ok {
		return 0, false
	}
	return math.Float32frombits(bits), true
}

func (d *CdrDecoder) ReadFloat64() (float64, bool) {
	bits, ok := d.ReadUint64()
	if !ok {
		return 0, false
	}
	return math.Float64frombits(bits), true
}

func (d *CdrDecoder) ReadString(out []byte) (int, bool) {
	n, ok := d.ReadUint32()
	if !ok || n == 0 || int(n) > len(d.buf)-d.pos || int(n)-1 > len(out) {
		return 0, false
	}
	strLen := int(n) - 1
	copy(out[:strLen], d.buf[d.pos:d.pos+strLen])
	if d.buf[d.pos+strLen] != 0 {
		return 0, false
	}
	d.pos += int(n)
	return strLen, true
}
