package main

import (
	"crypto/sha256"
	"encoding/binary"
	"sort"
)

type Value struct {
	Kind    TypeKind
	U64     uint64
	Bool    bool
	Addr    uint64
	Fields  []Value
	ModID   uint16
	StructID uint16
	RefSlot *Value
}

func (v Value) Clone() Value {
	out := v
	if len(v.Fields) > 0 {
		out.Fields = make([]Value, len(v.Fields))
		for i, f := range v.Fields {
			out.Fields[i] = f.Clone()
		}
	}
	return out
}

type GlobalKey struct {
	Addr     uint64
	ModuleID uint16
	StructID uint16
}

type GlobalEntry struct {
	Val         Value
	ImmBorrowed uint32
	MutBorrowed bool
}

type GlobalStorage struct {
	Entries map[GlobalKey]*GlobalEntry
}

func NewGlobalStorage() *GlobalStorage {
	return &GlobalStorage{
		Entries: make(map[GlobalKey]*GlobalEntry),
	}
}

func (gs *GlobalStorage) Exists(addr uint64, modID, structID uint16) bool {
	_, ok := gs.Entries[GlobalKey{Addr: addr, ModuleID: modID, StructID: structID}]
	return ok
}

func (gs *GlobalStorage) MoveTo(addr uint64, modID, structID uint16, v Value) bool {
	k := GlobalKey{Addr: addr, ModuleID: modID, StructID: structID}
	if _, exists := gs.Entries[k]; exists {
		return false
	}
	gs.Entries[k] = &GlobalEntry{Val: v}
	return true
}

func (gs *GlobalStorage) MoveFrom(addr uint64, modID, structID uint16) (Value, bool) {
	k := GlobalKey{Addr: addr, ModuleID: modID, StructID: structID}
	e, ok := gs.Entries[k]
	if !ok || e.ImmBorrowed > 0 || e.MutBorrowed {
		return Value{}, false
	}
	val := e.Val
	delete(gs.Entries, k)
	return val, true
}

func (gs *GlobalStorage) Borrow(addr uint64, modID, structID uint16, mut bool) (*Value, bool) {
	k := GlobalKey{Addr: addr, ModuleID: modID, StructID: structID}
	e, ok := gs.Entries[k]
	if !ok {
		return nil, false
	}
	if mut {
		if e.ImmBorrowed > 0 || e.MutBorrowed {
			return nil, false
		}
		e.MutBorrowed = true
	} else {
		if e.MutBorrowed {
			return nil, false
		}
		e.ImmBorrowed++
	}
	return &e.Val, true
}

func (gs *GlobalStorage) ReleaseAllBorrows() {
	for _, e := range gs.Entries {
		e.ImmBorrowed = 0
		e.MutBorrowed = false
	}
}

func writeValueCanonical(buf []byte, v Value) []byte {
	buf = append(buf, byte(v.Kind))
	switch v.Kind {
	case KindU64:
		var b [8]byte
		binary.LittleEndian.PutUint64(b[:], v.U64)
		buf = append(buf, b[:]...)
	case KindBool:
		if v.Bool {
			buf = append(buf, 1)
		} else {
			buf = append(buf, 0)
		}
	case KindAddress, KindSigner:
		var b [8]byte
		binary.LittleEndian.PutUint64(b[:], v.Addr)
		buf = append(buf, b[:]...)
	case KindStruct:
		var hdr [6]byte
		binary.LittleEndian.PutUint16(hdr[0:2], v.ModID)
		binary.LittleEndian.PutUint16(hdr[2:4], v.StructID)
		binary.LittleEndian.PutUint16(hdr[4:6], uint16(len(v.Fields)))
		buf = append(buf, hdr[:]...)
		for _, f := range v.Fields {
			buf = writeValueCanonical(buf, f)
		}
	}
	return buf
}

func (gs *GlobalStorage) StateRootHash() [32]byte {
	keys := make([]GlobalKey, 0, len(gs.Entries))
	for k := range gs.Entries {
		keys = append(keys, k)
	}
	sort.Slice(keys, func(i, j int) bool {
		if keys[i].Addr != keys[j].Addr {
			return keys[i].Addr < keys[j].Addr
		}
		if keys[i].ModuleID != keys[j].ModuleID {
			return keys[i].ModuleID < keys[j].ModuleID
		}
		return keys[i].StructID < keys[j].StructID
	})

	buf := make([]byte, 0, 512)
	for _, k := range keys {
		var kb [12]byte
		binary.LittleEndian.PutUint64(kb[0:8], k.Addr)
		binary.LittleEndian.PutUint16(kb[8:10], k.ModuleID)
		binary.LittleEndian.PutUint16(kb[10:12], k.StructID)
		buf = append(buf, kb[:]...)
		buf = writeValueCanonical(buf, gs.Entries[k].Val)
	}
	return sha256.Sum256(buf)
}
