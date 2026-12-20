package main

import (
	"encoding/binary"
	"hash/crc32"
)

// Static global CPU instance so benchmark() allocates zero heap memory and is 100% idempotent.
var gbaCPU ARM7CPU

func fnvMix64(h uint64, v uint64) uint64 {
	h ^= v
	h *= 0x100000001b3
	return h
}

//go:wasmexport benchmark
func benchmark() uint64 {
	gbaCPU.Reset()
	loadGBAProgram(&gbaCPU)

	// Execute until GBA program writes to RegHALT (safety cap 1,000,000 instructions)
	for step := 0; step < 1000000; step++ {
		gbaCPU.Step()
		if gbaCPU.Bus.HaltReq {
			gbaCPU.Halted = true
			break
		}
	}

	gbaCPU.SyncVisibleToBanks()

	// Fold all 37 physical registers + CPSR + 5 SPSRs + execution counters + EWRAM/IWRAM IEEE CRC32
	var h uint64 = 0xcbf29ce484222325
	for i := 0; i < 16; i++ {
		h = fnvMix64(h, uint64(gbaCPU.R[i]))
	}
	h = fnvMix64(h, uint64(gbaCPU.CPSR))
	for b := 0; b < 2; b++ {
		for j := 0; j < 5; j++ {
			h = fnvMix64(h, uint64(gbaCPU.BankR8to12[b][j]))
		}
	}
	for b := 0; b < 6; b++ {
		h = fnvMix64(h, uint64(gbaCPU.BankR13[b]))
		h = fnvMix64(h, uint64(gbaCPU.BankR14[b]))
		h = fnvMix64(h, uint64(gbaCPU.SPSR[b]))
	}

	h = fnvMix64(h, gbaCPU.InsnCount)
	h = fnvMix64(h, gbaCPU.ArmCount)
	h = fnvMix64(h, gbaCPU.ThmCount)
	h = fnvMix64(h, uint64(gbaCPU.IRQCount)<<32|uint64(gbaCPU.FIQCount))
	h = fnvMix64(h, uint64(gbaCPU.SWICount)<<32|uint64(gbaCPU.Bus.DMACount))

	// Checksum EWRAM transformed DSP output, Thumb decompressed output, and IWRAM using Go stdlib hash/crc32
	crcEWRAM := crc32.ChecksumIEEE(gbaCPU.Bus.EWRAM[0x10000:0x30000])
	crcIWRAM := crc32.ChecksumIEEE(gbaCPU.Bus.IWRAM[0:0x200])
	h = fnvMix64(h, (uint64(crcEWRAM)<<32)|uint64(crcIWRAM))

	// Verify canary values written to IWRAM[0x100..0x134]
	for off := 0x100; off < 0x134; off += 4 {
		w := binary.LittleEndian.Uint32(gbaCPU.Bus.IWRAM[off : off+4])
		h = fnvMix64(h, uint64(w))
	}

	return h
}

func main() {}
