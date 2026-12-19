package main

import (
	"sort"
)

func bytesEq(a, b []byte) bool {
	if len(a) != len(b) {
		return false
	}
	for i := 0; i < len(a); i++ {
		if a[i] != b[i] {
			return false
		}
	}
	return true
}

func bytesCmp(a, b []byte) int {
	n := len(a)
	if len(b) < n {
		n = len(b)
	}
	for i := 0; i < n; i++ {
		if a[i] < b[i] {
			return -1
		}
		if a[i] > b[i] {
			return 1
		}
	}
	if len(a) < len(b) {
		return -1
	}
	if len(a) > len(b) {
		return 1
	}
	return 0
}

const (
	MaxFuncNames  = 128
	MaxLocalMaps  = 64
	MaxLocalNames = 256
	MaxModBytes   = 8192
	MaxSecBytes   = 4096
)

type NameEntry struct {
	Idx  uint32
	Name []byte
}

type LocalNameMap struct {
	FuncIdx uint32
	Start   int
	Count   int
}

type NameSection struct {
	HasModuleName bool
	ModuleName    []byte
	FuncCount     int
	LocalMapCount int
	LocalEntryTop int
	SkippedSubs   uint32
}

type FuncNameSorter struct {
	Items *[MaxFuncNames]NameEntry
	Count int
}

func (s *FuncNameSorter) Len() int { return s.Count }
func (s *FuncNameSorter) Less(i, j int) bool {
	if s.Items[i].Idx != s.Items[j].Idx {
		return s.Items[i].Idx < s.Items[j].Idx
	}
	return bytesCmp(s.Items[i].Name, s.Items[j].Name) < 0
}
func (s *FuncNameSorter) Swap(i, j int) {
	s.Items[i], s.Items[j] = s.Items[j], s.Items[i]
}

type LocalFuncSorter struct {
	Items *[MaxLocalMaps]LocalNameMap
	Count int
}

func (s *LocalFuncSorter) Len() int           { return s.Count }
func (s *LocalFuncSorter) Less(i, j int) bool { return s.Items[i].FuncIdx < s.Items[j].FuncIdx }
func (s *LocalFuncSorter) Swap(i, j int)      { s.Items[i], s.Items[j] = s.Items[j], s.Items[i] }

type LocalEntrySorter struct {
	Items *[MaxLocalNames]NameEntry
	Start int
	Count int
}

func (s *LocalEntrySorter) Len() int { return s.Count }
func (s *LocalEntrySorter) Less(i, j int) bool {
	a := s.Items[s.Start+i]
	b := s.Items[s.Start+j]
	if a.Idx != b.Idx {
		return a.Idx < b.Idx
	}
	return bytesCmp(a.Name, b.Name) < 0
}
func (s *LocalEntrySorter) Swap(i, j int) {
	s.Items[s.Start+i], s.Items[s.Start+j] = s.Items[s.Start+j], s.Items[s.Start+i]
}

type CodecWorkspace struct {
	ModBuf           [MaxModBytes]byte
	CanonBuf         [MaxModBytes]byte
	ReencBuf         [MaxSecBytes]byte
	Reenc2Buf        [MaxSecBytes]byte
	SubBuf           [MaxSecBytes]byte
	PayloadBuf       [MaxSecBytes]byte
	Sub0Buf          [256]byte
	Sub1Buf          [MaxSecBytes]byte
	Sub2Buf          [MaxSecBytes]byte
	SecHdrBuf        [32]byte
	FuncNames        [MaxFuncNames]NameEntry
	LocalMaps        [MaxLocalMaps]LocalNameMap
	LocalPool        [MaxLocalNames]NameEntry
	TmpFuncs         [MaxFuncNames]NameEntry
	TmpLocMaps       [MaxLocalMaps]LocalNameMap
	TmpLocPool       [MaxLocalNames]NameEntry
	FuncSorter       FuncNameSorter
	LocalSorter      LocalFuncSorter
	LocalEntrySorter LocalEntrySorter
	NS               NameSection
}

var wasmMagic = [8]byte{0x00, 0x61, 0x73, 0x6d, 0x01, 0x00, 0x00, 0x00}
var nameLit = [4]byte{'n', 'a', 'm', 'e'}
var producersLit = [9]byte{'p', 'r', 'o', 'd', 'u', 'c', 'e', 'r', 's'}
var moduleNameLit = [23]byte{'g', 'l', 'o', 'r', 'p', '_', 'r', 'u', 'n', 't', 'i', 'm', 'e', '_', 'm', 'o', 'd', 'u', 'l', 'e', '_', 'v', '1'}

func parseNameMapInto(b []byte, pos int, end int, dst []NameEntry, maxOut int) (int, int, bool) {
	cnt, p, ok := readULEB32(b, pos)
	if !ok || p > end || int(cnt) > maxOut {
		return 0, pos, false
	}
	for i := 0; i < int(cnt); i++ {
		idx, p2, ok2 := readULEB32(b, p)
		if !ok2 {
			return 0, pos, false
		}
		nm, p3, ok3 := readWasmNameBytes(b, p2)
		if !ok3 || p3 > end {
			return 0, pos, false
		}
		dst[i] = NameEntry{Idx: idx, Name: nm}
		p = p3
	}
	return int(cnt), p, true
}

func parseNameSectionPayload(ws *CodecWorkspace, payload []byte) bool {
	ns := &ws.NS
	ns.HasModuleName = false
	ns.ModuleName = nil
	ns.FuncCount = 0
	ns.LocalMapCount = 0
	ns.LocalEntryTop = 0
	ns.SkippedSubs = 0

	pos := 0
	for pos < len(payload) {
		subID := payload[pos]
		pos++
		subLen, p, ok := readULEB32(payload, pos)
		if !ok || p+int(subLen) > len(payload) {
			return false
		}
		subEnd := p + int(subLen)
		switch subID {
		case 0:
			mn, p2, ok2 := readWasmNameBytes(payload, p)
			if !ok2 || p2 != subEnd {
				return false
			}
			ns.HasModuleName = true
			ns.ModuleName = mn
		case 1:
			cnt, p2, ok2 := parseNameMapInto(payload, p, subEnd, ws.FuncNames[:], MaxFuncNames)
			if !ok2 || p2 != subEnd {
				return false
			}
			ns.FuncCount = cnt
		case 2:
			cnt, p2, ok2 := readULEB32(payload, p)
			if !ok2 || p2 > subEnd || int(cnt) > MaxLocalMaps {
				return false
			}
			for i := uint32(0); i < cnt; i++ {
				fidx, p3, ok3 := readULEB32(payload, p2)
				if !ok3 {
					return false
				}
				rem := MaxLocalNames - ns.LocalEntryTop
				lcnt, p4, ok4 := parseNameMapInto(payload, p3, subEnd, ws.LocalPool[ns.LocalEntryTop:], rem)
				if !ok4 {
					return false
				}
				ws.LocalMaps[i] = LocalNameMap{
					FuncIdx: fidx,
					Start:   ns.LocalEntryTop,
					Count:   lcnt,
				}
				ns.LocalEntryTop += lcnt
				p2 = p4
			}
			if p2 != subEnd {
				return false
			}
			ns.LocalMapCount = int(cnt)
		default:
			ns.SkippedSubs++
		}
		pos = subEnd
	}
	return true
}

func canonicalizeNameSection(ws *CodecWorkspace) {
	ns := &ws.NS
	ws.FuncSorter.Items = &ws.FuncNames
	ws.FuncSorter.Count = ns.FuncCount
	sort.Sort(&ws.FuncSorter)

	ws.LocalSorter.Items = &ws.LocalMaps
	ws.LocalSorter.Count = ns.LocalMapCount
	sort.Sort(&ws.LocalSorter)

	ws.LocalEntrySorter.Items = &ws.LocalPool
	for i := 0; i < ns.LocalMapCount; i++ {
		lm := ws.LocalMaps[i]
		ws.LocalEntrySorter.Start = lm.Start
		ws.LocalEntrySorter.Count = lm.Count
		sort.Sort(&ws.LocalEntrySorter)
	}
}

func encodeNameMapInto(dst []byte, entries []NameEntry) []byte {
	dst = appendULEB32(dst, uint32(len(entries)))
	for i := range entries {
		dst = appendULEB32(dst, entries[i].Idx)
		dst = appendWasmNameBytes(dst, entries[i].Name)
	}
	return dst
}

func encodeNameSectionCustom(ws *CodecWorkspace, out []byte) []byte {
	ns := &ws.NS
	body := ws.PayloadBuf[:0]

	if ns.HasModuleName {
		sub := appendWasmNameBytes(ws.SubBuf[:0], ns.ModuleName)
		body = append(body, 0)
		body = appendULEB32(body, uint32(len(sub)))
		body = append(body, sub...)
	}
	if ns.FuncCount > 0 {
		sub := encodeNameMapInto(ws.SubBuf[:0], ws.FuncNames[:ns.FuncCount])
		body = append(body, 1)
		body = appendULEB32(body, uint32(len(sub)))
		body = append(body, sub...)
	}
	if ns.LocalMapCount > 0 {
		sub := appendULEB32(ws.SubBuf[:0], uint32(ns.LocalMapCount))
		for i := 0; i < ns.LocalMapCount; i++ {
			lm := ws.LocalMaps[i]
			sub = appendULEB32(sub, lm.FuncIdx)
			sub = encodeNameMapInto(sub, ws.LocalPool[lm.Start:lm.Start+lm.Count])
		}
		body = append(body, 2)
		body = appendULEB32(body, uint32(len(sub)))
		body = append(body, sub...)
	}

	hdr := appendWasmNameBytes(ws.SecHdrBuf[:0], nameLit[:])
	totalLen := len(hdr) + len(body)

	out = out[:0]
	out = append(out, 0)
	out = appendULEB32(out, uint32(totalLen))
	out = append(out, hdr...)
	out = append(out, body...)
	return out
}

func extractModuleNameSection(ws *CodecWorkspace, wasmBytes []byte) (int, uint32, bool) {
	if len(wasmBytes) < 8 || !bytesEq(wasmBytes[:8], wasmMagic[:]) {
		return 0, 0, false
	}
	var nameSecCount int
	var nonNameSections uint32
	pos := 8
	for pos < len(wasmBytes) {
		secID := wasmBytes[pos]
		pos++
		secLen, p, ok := readULEB32(wasmBytes, pos)
		if !ok || p+int(secLen) > len(wasmBytes) {
			return 0, 0, false
		}
		secEnd := p + int(secLen)
		if secID == 0 {
			secName, p2, ok2 := readWasmNameBytes(wasmBytes, p)
			if !ok2 || p2 > secEnd {
				return 0, 0, false
			}
			if bytesEq(secName, nameLit[:]) {
				if !parseNameSectionPayload(ws, wasmBytes[p2:secEnd]) {
					return 0, 0, false
				}
				nameSecCount++
			} else {
				nonNameSections++
			}
		} else {
			nonNameSections++
		}
		pos = secEnd
	}
	return nameSecCount, nonNameSections, true
}
