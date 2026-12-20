package main

import (
	"encoding/binary"
)

var (
	gLaneEven HLLSketch
	gLaneOdd  HLLSketch
	gMerged   HLLSketch
)

func fnv64Bytes(h uint64, b []byte) uint64 {
	for i := 0; i < len(b); i++ {
		h ^= uint64(b[i])
		h *= 1099511628211
	}
	return h
}

func fnv64U64(h uint64, v uint64) uint64 {
	var buf [8]byte
	binary.LittleEndian.PutUint64(buf[:], v)
	return fnv64Bytes(h, buf[:])
}

//go:wasmexport benchmark
func benchmark() uint64 {
	gLaneEven.Reset()
	gLaneOdd.Reset()
	gMerged.Reset()

	h := uint64(14695981039346656037)

	// Two sequencing libraries with overlapping genomic coverage
	for lib := 0; lib < 2; lib++ {
		fastq := buildFastqReads(0x484C4C33314B4D01 + uint64(lib)*104729)
		st := ingestFastqKmers(fastq, &gLaneEven, &gLaneOdd)
		h = fnv64U64(h, uint64(st.ReadsParsed))
		h = fnv64U64(h, st.ValidKmers)
		h = fnv64U64(h, uint64(st.FilteredBase))
	}

	estEven, zerosEven := gLaneEven.Estimate()
	estOdd, zerosOdd := gLaneOdd.Estimate()

	gMerged.Merge(&gLaneEven)
	gMerged.Merge(&gLaneOdd)
	estTotal, zerosTotal := gMerged.Estimate()

	h = fnv64U64(h, estEven)
	h = fnv64U64(h, uint64(zerosEven))
	h = fnv64U64(h, estOdd)
	h = fnv64U64(h, uint64(zerosOdd))
	h = fnv64U64(h, estTotal)
	h = fnv64U64(h, uint64(zerosTotal))
	h = fnv64Bytes(h, gMerged.Packed[:])
	return h
}

func main() {}
