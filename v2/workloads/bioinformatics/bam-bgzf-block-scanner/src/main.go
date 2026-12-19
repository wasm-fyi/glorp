package main

import _ "unsafe"

//go:linkname tinygoInit _initialize
func tinygoInit()

var (
	gInitialized bool
	gCodec       BgzfCodec
	gRawBamBuf   [160 * 1024]byte
	gBgzfBuf     [160 * 1024]byte
	gUnpackedBuf [160 * 1024]byte
	gStats       BamScanStats
)

//export benchmark
func benchmark() uint64 {
	if !gInitialized {
		tinygoInit()
		gInitialized = true
	}
	rawLen := SynthesizeBamStream(gRawBamBuf[:])
	bgzfLen, err := gCodec.EncodeStream(gRawBamBuf[:rawLen], gBgzfBuf[:])
	if err != nil {
		return 0xDEAD0001
	}

	unpackedLen, blockCount, err := gCodec.DecodeStream(gBgzfBuf[:bgzfLen], gUnpackedBuf[:])
	if err != nil || unpackedLen != rawLen {
		return 0xDEAD0002
	}

	if err := ScanBamBuffer(gUnpackedBuf[:unpackedLen], &gStats); err != nil {
		return 0xDEAD0003
	}

	h := gStats.Checksum
	h = fnv64(h, gStats.MdHash)
	h = fnv64(h, uint64(blockCount))
	h = fnv64(h, uint64(gStats.NumReads))
	h = fnv64(h, uint64(gStats.MappedReads))
	h = fnv64(h, gStats.TotalBases)
	h = fnv64(h, gStats.SumMapQ)
	h = fnv64(h, uint64(gStats.SumNM))
	h = fnv64(h, uint64(gStats.SumAS))
	for i := 0; i < 16; i++ {
		h = fnv64(h, uint64(gStats.BaseCounts[i]))
	}
	for i := 0; i < 9; i++ {
		h = fnv64(h, uint64(gStats.CigarOpCounts[i]))
	}
	return h
}

func main() {}
