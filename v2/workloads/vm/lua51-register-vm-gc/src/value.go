package main

import (
	"encoding/binary"
	"math"
)

// Lua 5.1 tagged values, interned strings, function prototypes, and .luac binary chunk codec.

type ValTag uint8

const (
	TNil     ValTag = 0
	TBoolean ValTag = 1
	TNumber  ValTag = 3
	TString  ValTag = 4
	TTable   ValTag = 5
	TClosure ValTag = 6
)

type Value struct {
	tag ValTag
	num float64
	ref int32 // bool (0/1), string ID, table ID, or closure ID
}

func nilVal() Value           { return Value{tag: TNil} }
func boolVal(b bool) Value    { if b { return Value{tag: TBoolean, ref: 1} }; return Value{tag: TBoolean, ref: 0} }
func numVal(x float64) Value  { return Value{tag: TNumber, num: x} }
func strVal(id int32) Value   { return Value{tag: TString, ref: id} }
func tblVal(id int32) Value   { return Value{tag: TTable, ref: id} }
func closVal(id int32) Value  { return Value{tag: TClosure, ref: id} }

func isFalse(v Value) bool {
	return v.tag == TNil || (v.tag == TBoolean && v.ref == 0)
}

func rawEqual(a, b Value) bool {
	if a.tag != b.tag {
		return false
	}
	switch a.tag {
	case TNil:
		return true
	case TBoolean, TString, TTable, TClosure:
		return a.ref == b.ref
	case TNumber:
		return a.num == b.num
	default:
		return false
	}
}

func hashValue(vm *LuaVM, v Value) uint32 {
	switch v.tag {
	case TNil:
		return 0
	case TBoolean:
		return uint32(v.ref) + 1
	case TNumber:
		// Normalize -0.0 to +0.0 per Lua 5.1
		x := v.num
		if x == 0 {
			x = 0
		}
		bits := math.Float64bits(x)
		h := uint32(bits ^ (bits >> 32))
		h ^= h >> 16
		h *= 0x85ebca6b
		return h
	case TString:
		return vm.strings[v.ref].hash
	case TTable, TClosure:
		return uint32(v.ref)*2654435761 ^ uint32(v.tag)*0x9e3779b9
	default:
		return 0
	}
}

// Interned string pool
const (
	MAX_STRINGS    = 256
	MAX_STR_BYTES  = 8192
	MAX_PROTOS     = 64
	MAX_CODE_WORDS = 4096
	MAX_CONSTS     = 512
	MAX_SUBPROTOS  = 128
)

type LuaString struct {
	off  int32
	len  int32
	hash uint32
}

func (vm *LuaVM) internString(s string) int32 {
	h := uint32(2166136261)
	for i := 0; i < len(s); i++ {
		h ^= uint32(s[i])
		h *= 16777619
	}
	// Check existing interned strings
	for id := int32(1); id < vm.strCount; id++ {
		st := &vm.strings[id]
		if st.hash == h && int(st.len) == len(s) {
			eq := true
			for i := 0; i < len(s); i++ {
				if vm.strBytes[int(st.off)+i] != s[i] {
					eq = false
					break
				}
			}
			if eq {
				return id
			}
		}
	}
	if vm.strCount >= MAX_STRINGS || int(vm.strBytePos)+len(s) > MAX_STR_BYTES {
		return 0
	}
	id := vm.strCount
	vm.strCount++
	off := vm.strBytePos
	for i := 0; i < len(s); i++ {
		vm.strBytes[int(off)+i] = s[i]
	}
	vm.strBytePos += int32(len(s))
	vm.strings[id] = LuaString{off: off, len: int32(len(s)), hash: h}
	return id
}

func (vm *LuaVM) internBytes(b []byte) int32 {
	h := uint32(2166136261)
	for i := 0; i < len(b); i++ {
		h ^= uint32(b[i])
		h *= 16777619
	}
	for id := int32(1); id < vm.strCount; id++ {
		st := &vm.strings[id]
		if st.hash == h && int(st.len) == len(b) {
			eq := true
			for i := 0; i < len(b); i++ {
				if vm.strBytes[int(st.off)+i] != b[i] {
					eq = false
					break
				}
			}
			if eq {
				return id
			}
		}
	}
	if vm.strCount >= MAX_STRINGS || int(vm.strBytePos)+len(b) > MAX_STR_BYTES {
		return 0
	}
	id := vm.strCount
	vm.strCount++
	off := vm.strBytePos
	copy(vm.strBytes[off:], b)
	vm.strBytePos += int32(len(b))
	vm.strings[id] = LuaString{off: off, len: int32(len(b)), hash: h}
	return id
}

func (vm *LuaVM) concatStrings(a, b int32) int32 {
	sa := &vm.strings[a]
	sb := &vm.strings[b]
	var tmp [128]byte
	tot := int(sa.len + sb.len)
	if tot > len(tmp) {
		tot = len(tmp)
	}
	n1 := int(sa.len)
	if n1 > tot {
		n1 = tot
	}
	copy(tmp[0:n1], vm.strBytes[sa.off:sa.off+int32(n1)])
	rem := tot - n1
	if rem > 0 {
		copy(tmp[n1:tot], vm.strBytes[sb.off:sb.off+int32(rem)])
	}
	return vm.internBytes(tmp[:tot])
}

type Proto struct {
	codeStart   int32
	codeLen     int32
	constStart  int32
	constLen    int32
	protoStart  int32
	protoLen    int32
	numParams   uint8
	numUpvals   uint8
	isVararg    uint8
	maxStack    uint8
	builtinID   int8 // 0 = Lua bytecode, >0 = native builtin (setmetatable, etc.)
}

// Authentic Lua 5.1 binary chunk (.luac) dumper & undumper using encoding/binary!
// Header (12 bytes): "\x1bLua", version 0x51, format 0, endian 1, int=4, size_t=4, instr=4, number=8, integral=0.
var luacHeader = [12]byte{0x1b, 'L', 'u', 'a', 0x51, 0x00, 0x01, 0x04, 0x04, 0x04, 0x08, 0x00}

type ChunkWriter struct {
	buf [32768]byte
	pos int
	err bool
}

func (w *ChunkWriter) putU8(v byte) {
	if w.pos >= len(w.buf) {
		w.err = true
		return
	}
	w.buf[w.pos] = v
	w.pos++
}

func (w *ChunkWriter) putU32(v uint32) {
	if w.pos+4 > len(w.buf) {
		w.err = true
		return
	}
	binary.LittleEndian.PutUint32(w.buf[w.pos:w.pos+4], v)
	w.pos += 4
}

func (w *ChunkWriter) putF64(v float64) {
	if w.pos+8 > len(w.buf) {
		w.err = true
		return
	}
	binary.LittleEndian.PutUint64(w.buf[w.pos:w.pos+8], math.Float64bits(v))
	w.pos += 8
}

func (w *ChunkWriter) putString(vm *LuaVM, sid int32) {
	if sid == 0 {
		w.putU32(0)
		return
	}
	st := &vm.strings[sid]
	w.putU32(uint32(st.len) + 1)
	if w.pos+int(st.len)+1 > len(w.buf) {
		w.err = true
		return
	}
	copy(w.buf[w.pos:], vm.strBytes[st.off:st.off+st.len])
	w.pos += int(st.len)
	w.putU8(0) // Lua 5.1 NUL terminator
}

func (w *ChunkWriter) dumpProto(vm *LuaVM, pid int32) {
	p := &vm.protos[pid]
	w.putU32(0) // source name empty
	w.putU32(0) // linedefined
	w.putU32(0) // lastlinedefined
	w.putU8(p.numUpvals)
	w.putU8(p.numParams)
	w.putU8(p.isVararg)
	w.putU8(p.maxStack)

	// Code vector
	w.putU32(uint32(p.codeLen))
	for i := int32(0); i < p.codeLen; i++ {
		w.putU32(vm.codePool[p.codeStart+i])
	}

	// Constants vector
	w.putU32(uint32(p.constLen))
	for i := int32(0); i < p.constLen; i++ {
		c := vm.constPool[p.constStart+i]
		w.putU8(byte(c.tag))
		switch c.tag {
		case TBoolean:
			w.putU8(byte(c.ref))
		case TNumber:
			w.putF64(c.num)
		case TString:
			w.putString(vm, c.ref)
		}
	}

	// Nested sub-protos
	w.putU32(uint32(p.protoLen))
	for i := int32(0); i < p.protoLen; i++ {
		w.dumpProto(vm, vm.subProtoPool[p.protoStart+i])
	}

	// Empty debug info vectors (lineinfo, locvars, upvalues)
	w.putU32(0)
	w.putU32(0)
	w.putU32(0)
}

func dumpChunk(vm *LuaVM, pid int32, w *ChunkWriter) []byte {
	w.pos = 0
	w.err = false
	copy(w.buf[0:12], luacHeader[:])
	w.pos = 12
	w.dumpProto(vm, pid)
	return w.buf[:w.pos]
}

type ChunkReader struct {
	data []byte
	pos  int
	err  bool
}

func (r *ChunkReader) getU8() byte {
	if r.pos >= len(r.data) {
		r.err = true
		return 0
	}
	v := r.data[r.pos]
	r.pos++
	return v
}

func (r *ChunkReader) getU32() uint32 {
	if r.pos+4 > len(r.data) {
		r.err = true
		return 0
	}
	v := binary.LittleEndian.Uint32(r.data[r.pos : r.pos+4])
	r.pos += 4
	return v
}

func (r *ChunkReader) getF64() float64 {
	if r.pos+8 > len(r.data) {
		r.err = true
		return 0
	}
	bits := binary.LittleEndian.Uint64(r.data[r.pos : r.pos+8])
	r.pos += 8
	return math.Float64frombits(bits)
}

func (r *ChunkReader) getString(vm *LuaVM) int32 {
	sz := r.getU32()
	if r.err || sz == 0 {
		return 0
	}
	if r.pos+int(sz) > len(r.data) {
		r.err = true
		return 0
	}
	sid := vm.internBytes(r.data[r.pos : r.pos+int(sz)-1])
	r.pos += int(sz)
	return sid
}

func (r *ChunkReader) undumpProto(vm *LuaVM) int32 {
	if vm.protoCount >= MAX_PROTOS {
		r.err = true
		return -1
	}
	pid := vm.protoCount
	vm.protoCount++

	_ = r.getString(vm) // source
	_ = r.getU32()      // linedefined
	_ = r.getU32()      // lastlinedefined
	numUpvals := r.getU8()
	numParams := r.getU8()
	isVararg := r.getU8()
	maxStack := r.getU8()

	codeLen := int32(r.getU32())
	codeStart := vm.codePos
	if codeStart+codeLen > MAX_CODE_WORDS {
		r.err = true
		return -1
	}
	for i := int32(0); i < codeLen; i++ {
		vm.codePool[codeStart+i] = r.getU32()
	}
	vm.codePos += codeLen

	constLen := int32(r.getU32())
	constStart := vm.constPos
	if constStart+constLen > MAX_CONSTS {
		r.err = true
		return -1
	}
	for i := int32(0); i < constLen; i++ {
		tag := ValTag(r.getU8())
		switch tag {
		case TNil:
			vm.constPool[constStart+i] = nilVal()
		case TBoolean:
			vm.constPool[constStart+i] = boolVal(r.getU8() != 0)
		case TNumber:
			vm.constPool[constStart+i] = numVal(r.getF64())
		case TString:
			vm.constPool[constStart+i] = strVal(r.getString(vm))
		default:
			r.err = true
			return -1
		}
	}
	vm.constPos += constLen

	protoLen := int32(r.getU32())
	var subIDs [16]int32
	for i := int32(0); i < protoLen; i++ {
		subIDs[i] = r.undumpProto(vm)
	}
	protoStart := vm.subProtoPos
	if protoStart+protoLen > MAX_SUBPROTOS {
		r.err = true
		return -1
	}
	for i := int32(0); i < protoLen; i++ {
		vm.subProtoPool[protoStart+i] = subIDs[i]
	}
	vm.subProtoPos += protoLen

	// Skip debug info
	nLines := r.getU32()
	r.pos += int(nLines) * 4
	nLocs := r.getU32()
	for i := uint32(0); i < nLocs; i++ {
		_ = r.getString(vm)
		_ = r.getU32()
		_ = r.getU32()
	}
	nUpv := r.getU32()
	for i := uint32(0); i < nUpv; i++ {
		_ = r.getString(vm)
	}

	vm.protos[pid] = Proto{
		codeStart:  codeStart,
		codeLen:    codeLen,
		constStart: constStart,
		constLen:   constLen,
		protoStart: protoStart,
		protoLen:   protoLen,
		numParams:  numParams,
		numUpvals:  numUpvals,
		isVararg:   isVararg,
		maxStack:   maxStack,
	}
	return pid
}

func undumpChunk(vm *LuaVM, data []byte) (int32, bool) {
	if len(data) < 12 {
		return -1, false
	}
	for i := 0; i < 12; i++ {
		if data[i] != luacHeader[i] {
			return -1, false
		}
	}
	r := ChunkReader{data: data, pos: 12}
	pid := r.undumpProto(vm)
	return pid, !r.err && pid >= 0
}
