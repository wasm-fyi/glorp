package main

var gWS CodecWorkspace
var gNameTable = [6][11]byte{
	{'d', 'i', 's', 'p', 'a', 't', 'c', 'h', '_', 'o', 'p'},
	{'a', 'l', 'l', 'o', 'c', '_', 'p', 'a', 'g', 'e', 's'},
	{'t', 'r', 'a', 'p', '_', 'g', 'u', 'a', 'r', 'd', 's'},
	{'c', 'r', 'c', '3', '2', '_', 'f', 'a', 's', 't', '0'},
	{'j', 'i', 't', '_', 'e', 'n', 't', 'e', 'r', 'x', '0'},
	{'g', 'c', '_', 's', 'w', 'e', 'e', 'p', 'e', 'r', '0'},
}
var gStrArena [4096]byte

func fnv1a64Bytes(h uint64, b []byte) uint64 {
	for i := 0; i < len(b); i++ {
		h ^= uint64(b[i])
		h *= 1099511628211
	}
	return h
}

func fnv1a64U32(h uint64, v uint32) uint64 {
	h ^= uint64(v & 0xff)
	h *= 1099511628211
	h ^= uint64((v >> 8) & 0xff)
	h *= 1099511628211
	h ^= uint64((v >> 16) & 0xff)
	h *= 1099511628211
	h ^= uint64((v >> 24) & 0xff)
	h *= 1099511628211
	return h
}

func buildSyntheticWasmWithNames(ws *CodecWorkspace, seed uint32, numFuncs int) []byte {
	mod := ws.ModBuf[:0]
	mod = append(mod, wasmMagic[:]...)

	// Type section (ID 1): 1 func () -> ()
	mod = append(mod, 1, 4, 1, 0x60, 0, 0)

	// Custom section "producers" (non-name) to test section walking skip
	prodBody := appendWasmNameBytes(ws.SubBuf[:0], producersLit[:])
	prodBody = append(prodBody, 1, 8, 'l', 'a', 'n', 'g', 'u', 'a', 'g', 'e')
	mod = append(mod, 0)
	mod = appendULEB32(mod, uint32(len(prodBody)))
	mod = append(mod, prodBody...)

	// Build unsorted function & local name entries in fixed arena
	arenaTop := 0
	funcCount := 0
	locMapCount := 0
	locPoolTop := 0

	for i := numFuncs - 1; i >= 0; i-- {
		fidx := uint32(i*3 + int(seed&3))
		base := gNameTable[(i+int(seed))%len(gNameTable)]
		start := arenaTop
		for k := 0; k < 11; k++ {
			gStrArena[arenaTop] = base[k]
			arenaTop++
		}
		gStrArena[arenaTop] = '_'
		arenaTop++
		gStrArena[arenaTop] = byte('a' + (i % 26))
		arenaTop++
		gStrArena[arenaTop] = byte('0' + (i % 10))
		arenaTop++

		ws.TmpFuncs[funcCount] = NameEntry{Idx: fidx, Name: gStrArena[start:arenaTop]}
		funcCount++

		if i%3 == 0 {
			lStart := locPoolTop
			for l := 3; l >= 0; l-- {
				lidx := uint32(l*2 + (i & 1))
				ls := arenaTop
				gStrArena[arenaTop] = 'l'
				gStrArena[arenaTop+1] = 'o'
				gStrArena[arenaTop+2] = 'c'
				gStrArena[arenaTop+3] = '_'
				gStrArena[arenaTop+4] = byte('w' + l)
				gStrArena[arenaTop+5] = byte('0' + (i % 10))
				arenaTop += 6
				ws.TmpLocPool[locPoolTop] = NameEntry{Idx: lidx, Name: gStrArena[ls:arenaTop]}
				locPoolTop++
			}
			ws.TmpLocMaps[locMapCount] = LocalNameMap{FuncIdx: fidx, Start: lStart, Count: 4}
			locMapCount++
		}
	}

	sub0 := appendWasmNameBytes(ws.Sub0Buf[:0], moduleNameLit[:])
	sub1 := encodeNameMapInto(ws.Sub1Buf[:0], ws.TmpFuncs[:funcCount])
	sub2 := appendULEB32(ws.Sub2Buf[:0], uint32(locMapCount))
	for i := 0; i < locMapCount; i++ {
		lm := ws.TmpLocMaps[i]
		sub2 = appendULEB32(sub2, lm.FuncIdx)
		sub2 = encodeNameMapInto(sub2, ws.TmpLocPool[lm.Start:lm.Start+lm.Count])
	}

	pay := ws.PayloadBuf[:0]
	pay = append(pay, 0)
	pay = appendULEB32(pay, uint32(len(sub0)))
	pay = append(pay, sub0...)
	pay = append(pay, 1)
	pay = appendULEB32(pay, uint32(len(sub1)))
	pay = append(pay, sub1...)
	pay = append(pay, 2)
	pay = appendULEB32(pay, uint32(len(sub2)))
	pay = append(pay, sub2...)
	// Unknown subsection 7 (data segments) to test skipping
	pay = append(pay, 7, 3, 0, 1, 2)

	secHdr := appendWasmNameBytes(ws.SecHdrBuf[:0], nameLit[:])
	mod = append(mod, 0)
	mod = appendULEB32(mod, uint32(len(secHdr)+len(pay)))
	mod = append(mod, secHdr...)
	mod = append(mod, pay...)
	return mod
}

func hashNameSection(h uint64, ws *CodecWorkspace) uint64 {
	ns := &ws.NS
	if ns.HasModuleName {
		h = fnv1a64Bytes(h, ns.ModuleName)
	}
	h = fnv1a64U32(h, uint32(ns.FuncCount))
	for i := 0; i < ns.FuncCount; i++ {
		h = fnv1a64U32(h, ws.FuncNames[i].Idx)
		h = fnv1a64Bytes(h, ws.FuncNames[i].Name)
	}
	h = fnv1a64U32(h, uint32(ns.LocalMapCount))
	for i := 0; i < ns.LocalMapCount; i++ {
		lm := ws.LocalMaps[i]
		h = fnv1a64U32(h, lm.FuncIdx)
		for j := 0; j < lm.Count; j++ {
			e := ws.LocalPool[lm.Start+j]
			h = fnv1a64U32(h, e.Idx)
			h = fnv1a64Bytes(h, e.Name)
		}
	}
	return h
}

//go:export benchmark
func benchmark() uint64 {
	h := uint64(14695981039346656037)

	for trial := uint32(0); trial < 12; trial++ {
		modBytes := buildSyntheticWasmWithNames(&gWS, trial, 24+int(trial*4))
		cnt, nonName, ok := extractModuleNameSection(&gWS, modBytes)
		if !ok || cnt != 1 || nonName != 2 {
			return 0xDEAD0001
		}
		if !gWS.NS.HasModuleName || gWS.NS.SkippedSubs != 1 {
			return 0xDEAD0002
		}

		canonicalizeNameSection(&gWS)
		reencodedSec := encodeNameSectionCustom(&gWS, gWS.ReencBuf[:0])

		// Wrap canonical section into a fresh Wasm module and verify idempotent canonical re-encoding
		canonMod := gWS.CanonBuf[:0]
		canonMod = append(canonMod, wasmMagic[:]...)
		canonMod = append(canonMod, reencodedSec...)

		cnt2, nonName2, ok2 := extractModuleNameSection(&gWS, canonMod)
		if !ok2 || cnt2 != 1 || nonName2 != 0 {
			return 0xDEAD0003
		}
		reencodedSec2 := encodeNameSectionCustom(&gWS, gWS.Reenc2Buf[:0])
		if !bytesEq(reencodedSec, reencodedSec2) {
			return 0xDEAD0004
		}

		// Verify strict ascending sorting of function indices
		for i := 1; i < gWS.NS.FuncCount; i++ {
			if gWS.FuncNames[i-1].Idx > gWS.FuncNames[i].Idx {
				return 0xDEAD0005
			}
		}

		h = hashNameSection(h, &gWS)
		h = fnv1a64U32(h, uint32(len(reencodedSec)))
	}

	return h
}

func main() {}
