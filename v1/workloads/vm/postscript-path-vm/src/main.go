package main

import "math"

func fnv64(h uint64, v uint64) uint64 {
	h ^= v
	h *= 0x100000001b3
	return h
}

func quantize(f float64) uint64 {
	return uint64(int64(math.Floor(f*1000.0 + 0.5)))
}

//go:export benchmark
func benchmark() uint64 {
	checksum := uint64(0xcbf29ce484222325)

	for i := 0; i < 4; i++ {
		gVM.reset()
		s, e, ok := gVM.parseTokens(getProgram(i))
		if !ok {
			return 0xDEAD000200000001 + uint64(i)
		}
		if !gVM.execRange(s, e) {
			return 0xDEAD000200000010 + uint64(i)
		}
		if gVM.sp < 4 {
			return 0xDEAD000200000020 + uint64(i)
		}
		maxY, _ := gVM.popNum()
		maxX, _ := gVM.popNum()
		minY, _ := gVM.popNum()
		minX, _ := gVM.popNum()

		stats := computePathStats(gVM.path[:gVM.pathLen])
		checksum = fnv64(checksum, uint64(gVM.steps))
		checksum = fnv64(checksum, uint64(stats.segCount))
		checksum = fnv64(checksum, uint64(stats.flatPts))
		checksum = fnv64(checksum, quantize(minX))
		checksum = fnv64(checksum, quantize(minY))
		checksum = fnv64(checksum, quantize(maxX))
		checksum = fnv64(checksum, quantize(maxY))
		checksum = fnv64(checksum, quantize(stats.arcLen))
		checksum = fnv64(checksum, quantize(stats.signedA2))
	}

	return checksum
}

func main() {}
