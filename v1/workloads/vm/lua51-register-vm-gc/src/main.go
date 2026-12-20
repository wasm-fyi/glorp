package main

import "math"

var gVM LuaVM
var gChunkWriter ChunkWriter

func mix64(h, x uint64) uint64 {
	h ^= x
	h *= 0x100000001b3
	h ^= h >> 33
	h *= 0xff51afd7ed558ccd
	h ^= h >> 33
	return h
}

func mixBytes(h uint64, b []byte) uint64 {
	for i := 0; i < len(b); i++ {
		h ^= uint64(b[i])
		h *= 0x100000001b3
	}
	return h
}

func runViaLuac(vm *LuaVM, pid int32, acc *uint64) (float64, bool) {
	// Dump prototype to genuine Lua 5.1 .luac binary chunk, hash it, undump it, and execute!
	chunk := dumpChunk(vm, pid, &gChunkWriter)
	if gChunkWriter.err {
		return 0, false
	}
	*acc = mixBytes(*acc, chunk)
	loadedPID, ok := undumpChunk(vm, chunk)
	if !ok {
		return 0, false
	}
	val, ok2 := vm.executeChunk(loadedPID)
	if !ok2 || val.tag != TNumber {
		return 0, false
	}
	return val.num, true
}

//go:wasmexport benchmark
func benchmark() uint64 {
	gVM.reset()
	acc := uint64(0xcbf29ce484222325)

	// Program 1: Shared Lexical Upvalues (OP_CLOSURE + OP_GETUPVAL + OP_SETUPVAL + OP_CLOSE)
	p1 := buildUpvalueProgram(&gVM)
	r1, ok1 := runViaLuac(&gVM, p1, &acc)
	if !ok1 {
		return 0xDEAD0001
	}
	// Exact mathematical check for Program 1:
	// For each r=1..40: start=7*r; after i=1..5 (+3+6+9+12+15=+45) -> *2+3 -> +18+21+24+27+30 (+120)
	// => end(r) = (7*r + 45)*2 + 3 + 120 = 14*r + 213.
	// Sum_{r=1..40}(14*r + 213) = 14*820 + 40*213 = 11480 + 8520 = 20000!
	if r1 != 20000.0 {
		return 0xDEAD0002 ^ math.Float64bits(r1)
	}
	acc = mix64(acc, math.Float64bits(r1))

	// Program 2: Metatable OOP Vector3 + Prototype __index + __add/__mul/__unm/__call + GC write barriers
	p2 := buildMetatableProgram(&gVM)
	r2, ok2 := runViaLuac(&gVM, p2, &acc)
	if !ok2 {
		return 0xDEAD0003
	}
	acc = mix64(acc, math.Float64bits(r2))

	// Program 3: Recursive Quicksort (OP_CALL + OP_TAILCALL + tableRehash + #t)
	p3 := buildSortAndTableProgram(&gVM)
	r3, ok3 := runViaLuac(&gVM, p3, &acc)
	if !ok3 {
		return 0xDEAD0004
	}
	acc = mix64(acc, math.Float64bits(r3))

	// Verify real VM invariants: metamethods, upvalue closing, table rehashes, and incremental tri-color GC!
	if gVM.upvalsClosed < 40 {
		return 0xDEAD0005
	}
	if gVM.metamethods < 400 {
		return 0xDEAD0006
	}
	if gVM.tableRehashes < 20 {
		return 0xDEAD0007
	}
	if gVM.gcSteps < 10 {
		return 0xDEAD0008
	}

	// Run final full GC cycle and verify dead tables/closures/upvalues are collected!
	gVM.gcFullCycle()
	if gVM.totalFreed == 0 || gVM.gcCycles == 0 {
		return 0xDEAD0009
	}

	acc = mix64(acc, gVM.instrCount)
	acc = mix64(acc, gVM.metamethods)
	acc = mix64(acc, gVM.upvalsClosed)
	acc = mix64(acc, gVM.tableRehashes)
	acc = mix64(acc, gVM.gcSteps)
	acc = mix64(acc, gVM.gcCycles)
	acc = mix64(acc, gVM.gcBarriers)
	acc = mix64(acc, gVM.totalAllocs)
	acc = mix64(acc, gVM.totalFreed)
	return acc
}

func main() {}
