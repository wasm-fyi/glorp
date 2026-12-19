package main

import (
	"encoding/binary"
	"hash/crc32"
)

const (
	NumGenomes = 8
	GenomeLen  = 8000
)

var (
	gGenomes  [NumGenomes][GenomeLen]byte
	gSketches [NumGenomes]MashSketch
	gBuilder  MashBuilder
	gDigest   [16]byte
)

func splitmix64(x *uint64) uint64 {
	*x += 0x9e3779b97f4a7c15
	z := *x
	z = (z ^ (z >> 30)) * 0xbf58476d1ce4e5b9
	z = (z ^ (z >> 27)) * 0x94d049bb133111eb
	return z ^ (z >> 31)
}

func synthesizeGenomes() {
	bases := [4]byte{'A', 'C', 'G', 'T'}
	var cladeSeed [3]uint64
	cladeSeed[0] = 0x4D41534800000001
	cladeSeed[1] = 0x4D41534800000002
	cladeSeed[2] = 0x4D41534800000003

	for g := 0; g < NumGenomes; g++ {
		clade := g / 3
		if clade > 2 {
			clade = 2
		}
		rng := cladeSeed[clade]
		for i := 0; i < GenomeLen; i++ {
			gGenomes[g][i] = bases[splitmix64(&rng)&3]
		}
		// Apply strain-specific divergence (1% to 12%)
		mutRng := uint64(0x13579BDF2468ACE0) + uint64(g)*0x9e3779b97f4a7c15
		mutMod := uint64(18 + (g%3)*25)
		for i := 0; i < GenomeLen; i++ {
			if splitmix64(&mutRng)%mutMod == 0 {
				idx := splitmix64(&mutRng) & 3
				gGenomes[g][i] = bases[idx]
			}
		}
	}
}

//export benchmark
func benchmark() uint32 {
	synthesizeGenomes()

	for g := 0; g < NumGenomes; g++ {
		sketchGenome(gGenomes[g][:], &gBuilder, &gSketches[g])
	}

	crc := uint32(0)
	for g := 0; g < NumGenomes; g++ {
		for k := 0; k < 8 && k < gSketches[g].Count; k++ {
			binary.LittleEndian.PutUint64(gDigest[0:8], gSketches[g].Hashes[k])
			crc = crc32.Update(crc, crc32.IEEETable, gDigest[0:8])
		}
	}

	for i := 0; i < NumGenomes; i++ {
		for j := i + 1; j < NumGenomes; j++ {
			jacc, dist, shared, denom := compareMash(&gSketches[i], &gSketches[j])
			jq := uint32(jacc * 100000.0)
			dq := uint32(dist * 100000.0)
			binary.LittleEndian.PutUint32(gDigest[0:4], jq)
			binary.LittleEndian.PutUint32(gDigest[4:8], dq)
			binary.LittleEndian.PutUint32(gDigest[8:12], uint32(shared))
			binary.LittleEndian.PutUint32(gDigest[12:16], uint32(denom))
			crc = crc32.Update(crc, crc32.IEEETable, gDigest[:])
		}
	}
	return crc
}

func main() {}
