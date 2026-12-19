package main

import (
	"encoding/binary"
	"hash/crc32"
	_ "unsafe"
)

//go:linkname tinygoInit _initialize
func tinygoInit()

var (
	gInitDone bool
	gRowBytes [GridDim]byte
)

func fnv1a64(h, v uint64) uint64 {
	h ^= v
	h *= 1099511628211
	return h
}

//export benchmark
func benchmark() uint64 {
	if !gInitDone {
		tinygoInit()
		gInitDone = true
	}

	var hash uint64 = 14695981039346656037
	seeds := [4]uint64{
		0xA57EC20260000001,
		0xA57EC20260000002,
		0xA57EC20260000003,
		0xA57EC20260000004,
	}
	orders := [4]int{32, 48, 56, 64}

	for r := 0; r < 4; r++ {
		stats, ok := shuffleAztecDiamond(orders[r], seeds[r])
		if !ok {
			return 0xDEAD0000 | uint64(r)
		}

		var buf [32]byte
		binary.LittleEndian.PutUint32(buf[0:4], stats.NorthCount)
		binary.LittleEndian.PutUint32(buf[4:8], stats.SouthCount)
		binary.LittleEndian.PutUint32(buf[8:12], stats.WestCount)
		binary.LittleEndian.PutUint32(buf[12:16], stats.EastCount)
		binary.LittleEndian.PutUint32(buf[16:20], stats.DestroyedPairs)
		binary.LittleEndian.PutUint32(buf[20:24], stats.CreatedBlocks)
		binary.LittleEndian.PutUint32(buf[24:28], stats.TemperateCells)
		binary.LittleEndian.PutUint32(buf[28:32], uint32(stats.HeightVariance))

		crc := crc32.NewIEEE()
		_, _ = crc.Write(buf[:])
		lo := MaxOrder - orders[r]
		hi := MaxOrder + orders[r]
		for y := lo; y < hi; y++ {
			off := y * GridDim
			copy(gRowBytes[lo:hi], gGrid[off+lo:off+hi])
			_, _ = crc.Write(gRowBytes[lo:hi])
		}

		hash = fnv1a64(hash, uint64(crc.Sum32()))
		hash = fnv1a64(hash, stats.HeightVariance)
	}

	return hash
}

func main() {}
