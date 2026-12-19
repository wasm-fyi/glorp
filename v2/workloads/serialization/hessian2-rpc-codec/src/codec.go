package main

import (
	"encoding/binary"
	"math"
)

const (
	maxWireBytes = 65536
	maxTypeDefs  = 32
	maxObjRefs   = 512
	maxStrPool   = 128
)

type ValueKind uint8

const (
	KindNull ValueKind = iota
	KindBool
	KindInt32
	KindInt64
	KindDouble
	KindString
	KindBytes
	KindList
	KindMap
	KindObject
)

type FieldDef struct {
	Name string
}

type ClassDef struct {
	TypeName string
	Fields   []string
}

type MapEntry struct {
	Key Val
	Val Val
}

type ObjData struct {
	ClassName string
	Fields    []string
	Values    []Val
	GraphID   int32
}

type Val struct {
	Kind ValueKind
	B    bool
	I32  int32
	I64  int64
	F64  float64
	Str  string
	Raw  []byte
	List []Val
	Map  []MapEntry
	Obj  *ObjData
}

type Encoder struct {
	buf      [maxWireBytes]byte
	pos      int
	typeRefs [maxTypeDefs]string
	numTypes int
	objPtrs  [maxObjRefs]*ObjData
	numObjs  int
}

func (e *Encoder) Reset() {
	e.pos = 0
	e.numTypes = 0
	e.numObjs = 0
}

func (e *Encoder) Bytes() []byte {
	return e.buf[:e.pos]
}

func (e *Encoder) writeByte(b byte) {
	if e.pos < maxWireBytes {
		e.buf[e.pos] = b
		e.pos++
	}
}

func (e *Encoder) writeBytesRaw(p []byte) {
	if e.pos+len(p) <= maxWireBytes {
		copy(e.buf[e.pos:], p)
		e.pos += len(p)
	}
}

func (e *Encoder) writeU16(v uint16) {
	if e.pos+2 <= maxWireBytes {
		binary.BigEndian.PutUint16(e.buf[e.pos:e.pos+2], v)
		e.pos += 2
	}
}

func (e *Encoder) writeU32(v uint32) {
	if e.pos+4 <= maxWireBytes {
		binary.BigEndian.PutUint32(e.buf[e.pos:e.pos+4], v)
		e.pos += 4
	}
}

func (e *Encoder) writeU64(v uint64) {
	if e.pos+8 <= maxWireBytes {
		binary.BigEndian.PutUint64(e.buf[e.pos:e.pos+8], v)
		e.pos += 8
	}
}

func (e *Encoder) WriteInt32(v int32) {
	if v >= -16 && v <= 47 {
		e.writeByte(byte(v + 0x90))
	} else if v >= -2048 && v <= 2047 {
		e.writeByte(byte(0xC8 + (v >> 8)))
		e.writeByte(byte(v & 0xFF))
	} else if v >= -262144 && v <= 262143 {
		e.writeByte(byte(0xD4 + (v >> 16)))
		e.writeByte(byte((v >> 8) & 0xFF))
		e.writeByte(byte(v & 0xFF))
	} else {
		e.writeByte('I')
		e.writeU32(uint32(v))
	}
}

func (e *Encoder) WriteInt64(v int64) {
	if v >= -8 && v <= 15 {
		e.writeByte(byte(v + 0xE0))
	} else if v >= -2048 && v <= 2047 {
		e.writeByte(byte(0xF8 + (v >> 8)))
		e.writeByte(byte(v & 0xFF))
	} else if v >= -262144 && v <= 262143 {
		e.writeByte(byte(0x3C + (v >> 16)))
		e.writeByte(byte((v >> 8) & 0xFF))
		e.writeByte(byte(v & 0xFF))
	} else if v >= -2147483648 && v <= 2147483647 {
		e.writeByte('Y')
		e.writeU32(uint32(int32(v)))
	} else {
		e.writeByte('L')
		e.writeU64(uint64(v))
	}
}

func (e *Encoder) WriteDouble(v float64) {
	if v == 0.0 && !math.Signbit(v) {
		e.writeByte(0x5B)
		return
	}
	if v == 1.0 {
		e.writeByte(0x5C)
		return
	}
	iv := int64(v)
	if float64(iv) == v {
		if iv >= -128 && iv <= 127 {
			e.writeByte(0x5D)
			e.writeByte(byte(int8(iv)))
			return
		}
		if iv >= -32768 && iv <= 32767 {
			e.writeByte(0x5E)
			e.writeU16(uint16(int16(iv)))
			return
		}
	}
	e.writeByte('D')
	e.writeU64(math.Float64bits(v))
}

func (e *Encoder) WriteString(s string) {
	n := len(s)
	if n <= 31 {
		e.writeByte(byte(n))
		e.writeBytesRaw([]byte(s))
		return
	}
	if n <= 1023 {
		e.writeByte(byte(0x30 + (n >> 8)))
		e.writeByte(byte(n & 0xFF))
		e.writeBytesRaw([]byte(s))
		return
	}
	off := 0
	for n-off > 1024 {
		e.writeByte('R')
		e.writeU16(1024)
		e.writeBytesRaw([]byte(s[off : off+1024]))
		off += 1024
	}
	rem := n - off
	e.writeByte('S')
	e.writeU16(uint16(rem))
	e.writeBytesRaw([]byte(s[off:]))
}

func (e *Encoder) WriteBytes(b []byte) {
	n := len(b)
	if n <= 15 {
		e.writeByte(byte(0x20 + n))
		e.writeBytesRaw(b)
		return
	}
	if n <= 1023 {
		e.writeByte(byte(0x34 + (n >> 8)))
		e.writeByte(byte(n & 0xFF))
		e.writeBytesRaw(b)
		return
	}
	off := 0
	for n-off > 1024 {
		e.writeByte('A')
		e.writeU16(1024)
		e.writeBytesRaw(b[off : off+1024])
		off += 1024
	}
	rem := n - off
	e.writeByte('B')
	e.writeU16(uint16(rem))
	e.writeBytesRaw(b[off:])
}

func (e *Encoder) findTypeRef(name string) int {
	for i := 0; i < e.numTypes; i++ {
		if e.typeRefs[i] == name {
			return i
		}
	}
	return -1
}

func (e *Encoder) findObjRef(obj *ObjData) int {
	for i := 0; i < e.numObjs; i++ {
		if e.objPtrs[i] == obj {
			return i
		}
	}
	return -1
}

func (e *Encoder) WriteVal(v Val) {
	switch v.Kind {
	case KindNull:
		e.writeByte('N')
	case KindBool:
		if v.B {
			e.writeByte('T')
		} else {
			e.writeByte('F')
		}
	case KindInt32:
		e.WriteInt32(v.I32)
	case KindInt64:
		e.WriteInt64(v.I64)
	case KindDouble:
		e.WriteDouble(v.F64)
	case KindString:
		e.WriteString(v.Str)
	case KindBytes:
		e.WriteBytes(v.Raw)
	case KindList:
		n := len(v.List)
		if n <= 7 {
			e.writeByte(byte(0x78 + n))
			for i := 0; i < n; i++ {
				e.WriteVal(v.List[i])
			}
		} else {
			e.writeByte(0x58) // untyped variable-length list 'X'? Spec: 0x57='W' untyped fixed, 0x58='X' untyped var
			for i := 0; i < n; i++ {
				e.WriteVal(v.List[i])
			}
			e.writeByte('Z')
		}
	case KindMap:
		e.writeByte('H')
		for i := 0; i < len(v.Map); i++ {
			e.WriteVal(v.Map[i].Key)
			e.WriteVal(v.Map[i].Val)
		}
		e.writeByte('Z')
	case KindObject:
		if v.Obj == nil {
			e.writeByte('N')
			return
		}
		if ref := e.findObjRef(v.Obj); ref >= 0 {
			e.writeByte('Q')
			e.WriteInt32(int32(ref))
			return
		}
		tref := e.findTypeRef(v.Obj.ClassName)
		if tref < 0 {
			tref = e.numTypes
			if e.numTypes < maxTypeDefs {
				e.typeRefs[e.numTypes] = v.Obj.ClassName
				e.numTypes++
			}
			e.writeByte('C')
			e.WriteString(v.Obj.ClassName)
			e.WriteInt32(int32(len(v.Obj.Fields)))
			for i := 0; i < len(v.Obj.Fields); i++ {
				e.WriteString(v.Obj.Fields[i])
			}
		}
		if e.numObjs < maxObjRefs {
			e.objPtrs[e.numObjs] = v.Obj
			e.numObjs++
		}
		if tref < 16 {
			e.writeByte(byte(0x60 + tref))
		} else {
			e.writeByte('O')
			e.WriteInt32(int32(tref))
		}
		for i := 0; i < len(v.Obj.Values); i++ {
			e.WriteVal(v.Obj.Values[i])
		}
	}
}

func (e *Encoder) WriteRpcCall(method string, args []Val) {
	e.writeByte('H')
	e.writeByte(0x02)
	e.writeByte(0x00)
	e.writeByte('C')
	e.WriteString(method)
	e.WriteInt32(int32(len(args)))
	for i := 0; i < len(args); i++ {
		e.WriteVal(args[i])
	}
}

type Decoder struct {
	data      []byte
	pos       int
	classes   [maxTypeDefs]ClassDef
	numClass  int
	objs      [maxObjRefs]*ObjData
	numObjs   int
	arenaObj  [maxObjRefs]ObjData
	valPool   [4096]Val
	valTop    int
	mapPool   [1024]MapEntry
	mapTop    int
	strPool   [512]string
	strTop    int
	bytePool  [8192]byte
	byteTop   int
}

func (d *Decoder) Reset(b []byte) {
	d.data = b
	d.pos = 0
	d.numClass = 0
	d.numObjs = 0
	d.valTop = 0
	d.mapTop = 0
	d.strTop = 0
	d.byteTop = 0
}

func (d *Decoder) allocVals(n int) ([]Val, bool) {
	if d.valTop+n > len(d.valPool) {
		return nil, false
	}
	s := d.valPool[d.valTop : d.valTop+n]
	d.valTop += n
	return s, true
}

func (d *Decoder) allocMaps(n int) ([]MapEntry, bool) {
	if d.mapTop+n > len(d.mapPool) {
		return nil, false
	}
	s := d.mapPool[d.mapTop : d.mapTop+n]
	d.mapTop += n
	return s, true
}

func (d *Decoder) allocStrings(n int) ([]string, bool) {
	if d.strTop+n > len(d.strPool) {
		return nil, false
	}
	s := d.strPool[d.strTop : d.strTop+n]
	d.strTop += n
	return s, true
}

func (d *Decoder) allocBytes(n int) ([]byte, bool) {
	if d.byteTop+n > len(d.bytePool) {
		return nil, false
	}
	s := d.bytePool[d.byteTop : d.byteTop+n]
	d.byteTop += n
	return s, true
}

func (d *Decoder) readByte() (byte, bool) {
	if d.pos >= len(d.data) {
		return 0, false
	}
	b := d.data[d.pos]
	d.pos++
	return b, true
}

func (d *Decoder) readU16() (uint16, bool) {
	if d.pos+2 > len(d.data) {
		return 0, false
	}
	v := binary.BigEndian.Uint16(d.data[d.pos : d.pos+2])
	d.pos += 2
	return v, true
}

func (d *Decoder) readU32() (uint32, bool) {
	if d.pos+4 > len(d.data) {
		return 0, false
	}
	v := binary.BigEndian.Uint32(d.data[d.pos : d.pos+4])
	d.pos += 4
	return v, true
}

func (d *Decoder) readU64() (uint64, bool) {
	if d.pos+8 > len(d.data) {
		return 0, false
	}
	v := binary.BigEndian.Uint64(d.data[d.pos : d.pos+8])
	d.pos += 8
	return v, true
}

func (d *Decoder) readInt32Tag(tag byte) (int32, bool) {
	if tag >= 0x80 && tag <= 0xBF {
		return int32(tag) - 0x90, true
	}
	if tag >= 0xC0 && tag <= 0xCF {
		b1, ok := d.readByte()
		if !ok {
			return 0, false
		}
		return (int32(int8(tag-0xC8)) << 8) | int32(b1), true
	}
	if tag >= 0xD0 && tag <= 0xD7 {
		b1, ok1 := d.readByte()
		b2, ok2 := d.readByte()
		if !ok1 || !ok2 {
			return 0, false
		}
		return (int32(int8(tag-0xD4)) << 16) | (int32(b1) << 8) | int32(b2), true
	}
	if tag == 'I' {
		u, ok := d.readU32()
		return int32(u), ok
	}
	return 0, false
}

func (d *Decoder) ReadInt32() (int32, bool) {
	tag, ok := d.readByte()
	if !ok {
		return 0, false
	}
	return d.readInt32Tag(tag)
}

func (d *Decoder) readStringTag(tag byte) (string, bool) {
	if tag <= 0x1F {
		n := int(tag)
		if d.pos+n > len(d.data) {
			return "", false
		}
		s := string(d.data[d.pos : d.pos+n])
		d.pos += n
		return s, true
	}
	if tag >= 0x30 && tag <= 0x33 {
		b1, ok := d.readByte()
		if !ok {
			return "", false
		}
		n := (int(tag-0x30) << 8) | int(b1)
		if d.pos+n > len(d.data) {
			return "", false
		}
		s := string(d.data[d.pos : d.pos+n])
		d.pos += n
		return s, true
	}
	if tag == 'R' || tag == 'S' {
		var tmp [4096]byte
		tlen := 0
		cur := tag
		for {
			n16, ok := d.readU16()
			if !ok {
				return "", false
			}
			n := int(n16)
			if d.pos+n > len(d.data) || tlen+n > len(tmp) {
				return "", false
			}
			copy(tmp[tlen:], d.data[d.pos:d.pos+n])
			d.pos += n
			tlen += n
			if cur == 'S' {
				return string(tmp[:tlen]), true
			}
			cur, ok = d.readByte()
			if !ok || (cur != 'R' && cur != 'S') {
				return "", false
			}
		}
	}
	return "", false
}

func (d *Decoder) ReadString() (string, bool) {
	tag, ok := d.readByte()
	if !ok {
		return "", false
	}
	return d.readStringTag(tag)
}

func (d *Decoder) readBytesTag(tag byte) ([]byte, bool) {
	if tag >= 0x20 && tag <= 0x2F {
		n := int(tag - 0x20)
		if d.pos+n > len(d.data) {
			return nil, false
		}
		out, ok := d.allocBytes(n)
		if !ok {
			return nil, false
		}
		copy(out, d.data[d.pos:d.pos+n])
		d.pos += n
		return out, true
	}
	if tag >= 0x34 && tag <= 0x37 {
		b1, ok := d.readByte()
		if !ok {
			return nil, false
		}
		n := (int(tag-0x34) << 8) | int(b1)
		if d.pos+n > len(d.data) {
			return nil, false
		}
		out, ok2 := d.allocBytes(n)
		if !ok2 {
			return nil, false
		}
		copy(out, d.data[d.pos:d.pos+n])
		d.pos += n
		return out, true
	}
	if tag == 'A' || tag == 'B' {
		start := d.byteTop
		cur := tag
		for {
			n16, ok := d.readU16()
			if !ok {
				return nil, false
			}
			n := int(n16)
			if d.pos+n > len(d.data) {
				return nil, false
			}
			seg, ok2 := d.allocBytes(n)
			if !ok2 {
				return nil, false
			}
			copy(seg, d.data[d.pos:d.pos+n])
			d.pos += n
			if cur == 'B' {
				return d.bytePool[start:d.byteTop], true
			}
			cur, ok = d.readByte()
			if !ok || (cur != 'A' && cur != 'B') {
				return nil, false
			}
		}
	}
	return nil, false
}

func (d *Decoder) ReadVal() (Val, bool) {
	for {
		tag, ok := d.readByte()
		if !ok {
			return Val{}, false
		}
		switch {
		case tag == 'N':
			return Val{Kind: KindNull}, true
		case tag == 'T':
			return Val{Kind: KindBool, B: true}, true
		case tag == 'F':
			return Val{Kind: KindBool, B: false}, true
		case (tag >= 0x80 && tag <= 0xCF) || (tag >= 0xD0 && tag <= 0xD7) || tag == 'I':
			v, ok2 := d.readInt32Tag(tag)
			return Val{Kind: KindInt32, I32: v}, ok2
		case tag >= 0xD8 && tag <= 0xEF:
			return Val{Kind: KindInt64, I64: int64(tag) - 0xE0}, true
		case tag >= 0xF0 && tag <= 0xFF:
			b1, ok2 := d.readByte()
			if !ok2 {
				return Val{}, false
			}
			return Val{Kind: KindInt64, I64: (int64(int8(tag-0xF8)) << 8) | int64(b1)}, true
		case tag >= 0x38 && tag <= 0x3F:
			b1, ok1 := d.readByte()
			b2, ok2 := d.readByte()
			if !ok1 || !ok2 {
				return Val{}, false
			}
			return Val{Kind: KindInt64, I64: (int64(int8(tag-0x3C)) << 16) | (int64(b1) << 8) | int64(b2)}, true
		case tag == 'Y':
			u, ok2 := d.readU32()
			return Val{Kind: KindInt64, I64: int64(int32(u))}, ok2
		case tag == 'L':
			u, ok2 := d.readU64()
			return Val{Kind: KindInt64, I64: int64(u)}, ok2
		case tag == 0x5B:
			return Val{Kind: KindDouble, F64: 0.0}, true
		case tag == 0x5C:
			return Val{Kind: KindDouble, F64: 1.0}, true
		case tag == 0x5D:
			b, ok2 := d.readByte()
			return Val{Kind: KindDouble, F64: float64(int8(b))}, ok2
		case tag == 0x5E:
			u, ok2 := d.readU16()
			return Val{Kind: KindDouble, F64: float64(int16(u))}, ok2
		case tag == 'D':
			u, ok2 := d.readU64()
			return Val{Kind: KindDouble, F64: math.Float64frombits(u)}, ok2
		case tag <= 0x1F || (tag >= 0x30 && tag <= 0x33) || tag == 'R' || tag == 'S':
			s, ok2 := d.readStringTag(tag)
			return Val{Kind: KindString, Str: s}, ok2
		case (tag >= 0x20 && tag <= 0x2F) || (tag >= 0x34 && tag <= 0x37) || tag == 'A' || tag == 'B':
			bs, ok2 := d.readBytesTag(tag)
			return Val{Kind: KindBytes, Raw: bs}, ok2
		case tag >= 0x78 && tag <= 0x7F:
			n := int(tag - 0x78)
			items, ok2 := d.allocVals(n)
			if !ok2 {
				return Val{}, false
			}
			for i := 0; i < n; i++ {
				it, ok3 := d.ReadVal()
				if !ok3 {
					return Val{}, false
				}
				items[i] = it
			}
			return Val{Kind: KindList, List: items}, true
		case tag == 0x58:
			var tmp [64]Val
			cnt := 0
			for d.pos < len(d.data) && d.data[d.pos] != 'Z' {
				it, ok2 := d.ReadVal()
				if !ok2 || cnt >= len(tmp) {
					return Val{}, false
				}
				tmp[cnt] = it
				cnt++
			}
			if d.pos >= len(d.data) || d.data[d.pos] != 'Z' {
				return Val{}, false
			}
			d.pos++
			items, ok3 := d.allocVals(cnt)
			if !ok3 {
				return Val{}, false
			}
			copy(items, tmp[:cnt])
			return Val{Kind: KindList, List: items}, true
		case tag == 'H':
			var tmp [64]MapEntry
			cnt := 0
			for d.pos < len(d.data) && d.data[d.pos] != 'Z' {
				k, ok1 := d.ReadVal()
				v, ok2 := d.ReadVal()
				if !ok1 || !ok2 || cnt >= len(tmp) {
					return Val{}, false
				}
				tmp[cnt] = MapEntry{Key: k, Val: v}
				cnt++
			}
			if d.pos >= len(d.data) || d.data[d.pos] != 'Z' {
				return Val{}, false
			}
			d.pos++
			entries, ok3 := d.allocMaps(cnt)
			if !ok3 {
				return Val{}, false
			}
			copy(entries, tmp[:cnt])
			return Val{Kind: KindMap, Map: entries}, true
		case tag == 'Q':
			ref, ok2 := d.ReadInt32()
			if !ok2 || int(ref) < 0 || int(ref) >= d.numObjs {
				return Val{}, false
			}
			return Val{Kind: KindObject, Obj: d.objs[ref]}, true
		case tag == 'C':
			tname, ok1 := d.ReadString()
			fcnt, ok2 := d.ReadInt32()
			if !ok1 || !ok2 || fcnt < 0 || fcnt > 64 {
				return Val{}, false
			}
			fields, ok3 := d.allocStrings(int(fcnt))
			if !ok3 {
				return Val{}, false
			}
			for i := 0; i < int(fcnt); i++ {
				fn, ok4 := d.ReadString()
				if !ok4 {
					return Val{}, false
				}
				fields[i] = fn
			}
			if d.numClass < maxTypeDefs {
				d.classes[d.numClass] = ClassDef{TypeName: tname, Fields: fields}
				d.numClass++
			}
			continue
		case (tag >= 0x60 && tag <= 0x6F) || tag == 'O':
			var tref int32
			if tag == 'O' {
				var ok2 bool
				tref, ok2 = d.ReadInt32()
				if !ok2 {
					return Val{}, false
				}
			} else {
				tref = int32(tag - 0x60)
			}
			if int(tref) < 0 || int(tref) >= d.numClass {
				return Val{}, false
			}
			if d.numObjs >= maxObjRefs {
				return Val{}, false
			}
			cls := d.classes[tref]
			slot := &d.arenaObj[d.numObjs]
			vals, ok3 := d.allocVals(len(cls.Fields))
			if !ok3 {
				return Val{}, false
			}
			*slot = ObjData{
				ClassName: cls.TypeName,
				Fields:    cls.Fields,
				Values:    vals,
				GraphID:   int32(d.numObjs),
			}
			d.objs[d.numObjs] = slot
			d.numObjs++
			for i := 0; i < len(cls.Fields); i++ {
				fv, ok2 := d.ReadVal()
				if !ok2 {
					return Val{}, false
				}
				slot.Values[i] = fv
			}
			return Val{Kind: KindObject, Obj: slot}, true
		default:
			return Val{}, false
		}
	}
}

func (d *Decoder) ReadRpcCall() (string, []Val, bool) {
	h, ok0 := d.readByte()
	v0, ok1 := d.readByte()
	v1, ok2 := d.readByte()
	c, ok3 := d.readByte()
	if !ok0 || !ok1 || !ok2 || !ok3 || h != 'H' || v0 != 0x02 || v1 != 0x00 || c != 'C' {
		return "", nil, false
	}
	method, ok4 := d.ReadString()
	argc, ok5 := d.ReadInt32()
	if !ok4 || !ok5 || argc < 0 || argc > 32 {
		return "", nil, false
	}
	args, ok6 := d.allocVals(int(argc))
	if !ok6 {
		return "", nil, false
	}
	for i := 0; i < int(argc); i++ {
		v, ok := d.ReadVal()
		if !ok {
			return "", nil, false
		}
		args[i] = v
	}
	return method, args, true
}
