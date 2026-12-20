package main

import (
	"encoding/binary"
	"slices"
)

type DimTuple struct {
	Key     uint32
	Payload uint32
}

type FactTuple struct {
	JoinKey uint32
	Qty     uint32
	Price   uint32
}

type JoinStats struct {
	Matches    uint32
	Misses     uint32
	RevenueSum uint64
	PayloadXor uint64
	MaxPSL     uint8
	Steals     uint32
}

const (
	katDimCount  = 128
	katFactCount = 256
)

var (
	gTable    RobinHood4Table
	gDim      [3600]DimTuple
	gFacts    [4096]FactTuple
	gKatDim   [katDimCount]DimTuple
	gKatFacts [katFactCount]FactTuple
)

func splitmix64(state *uint64) uint64 {
	*state += 0x9e3779b97f4a7c15
	z := *state
	z = (z ^ (z >> 30)) * 0xbf58476d1ce4e5b9
	z = (z ^ (z >> 27)) * 0x94d049bb133111eb
	return z ^ (z >> 31)
}

func fnv1a64Bytes(h uint64, data []byte) uint64 {
	for _, b := range data {
		h ^= uint64(b)
		h *= 1099511628211
	}
	return h
}

func verifyJoinKat() uint64 {
	gTable.Reset()

	rng := uint64(0x123456789abcdef0)
	for i := 0; i < katDimCount; i++ {
		k := uint32((i*29 + 7) ^ int(splitmix64(&rng)&0x3FF))
		k = (k << 8) | uint32(i) // guaranteed distinct
		p := uint32(100 + i*3)
		gKatDim[i] = DimTuple{Key: k, Payload: p}
		gTable.Upsert(k, p)
	}

	if gTable.Count != katDimCount {
		return 0xDEAD1001
	}

	var hashRevenue uint64
	var hashMatches uint32
	for i := 0; i < katFactCount; i++ {
		var k uint32
		if (i & 1) == 0 {
			k = gKatDim[(i*13)%katDimCount].Key
		} else {
			k = uint32(0x7F000000 + i*17)
		}
		gKatFacts[i] = FactTuple{
			JoinKey: k,
			Qty:     uint32(1 + (i & 7)),
			Price:   uint32(10 + (i % 19)),
		}
		if pay, ok := gTable.Lookup(k); ok {
			hashMatches++
			hashRevenue += uint64(pay) * uint64(gKatFacts[i].Qty) * uint64(gKatFacts[i].Price)
		}
	}

	// Reference sort-merge join verification (generic slices.SortFunc, zero heap alloc)
	dimSlice := gKatDim[:]
	factSlice := gKatFacts[:]
	slices.SortFunc(dimSlice, func(a, b DimTuple) int {
		if a.Key < b.Key {
			return -1
		}
		if a.Key > b.Key {
			return 1
		}
		return 0
	})
	slices.SortFunc(factSlice, func(a, b FactTuple) int {
		if a.JoinKey < b.JoinKey {
			return -1
		}
		if a.JoinKey > b.JoinKey {
			return 1
		}
		return 0
	})

	var mergeRevenue uint64
	var mergeMatches uint32
	di, fi := 0, 0
	for di < len(dimSlice) && fi < len(factSlice) {
		if dimSlice[di].Key < factSlice[fi].JoinKey {
			di++
		} else if factSlice[fi].JoinKey < dimSlice[di].Key {
			fi++
		} else {
			mergeMatches++
			mergeRevenue += uint64(dimSlice[di].Payload) * uint64(factSlice[fi].Qty) * uint64(factSlice[fi].Price)
			fi++
		}
	}

	if hashMatches != mergeMatches || hashRevenue != mergeRevenue {
		return 0xDEAD1002
	}
	return 0
}

func runHashJoinWorkload() uint64 {
	var scratch [8]byte

	rng := uint64(0x9e3779b97f4a7c15)
	var totalDigest uint64 = 14695981039346656037

	for round := uint32(0); round < 4; round++ {
		gTable.Reset()
		dimCount := 2800 + int(round)*160 // 68% to 80% load factor across 4096 slots

		// Build phase: skewed + strided 32-bit dimension keys
		for i := 0; i < dimCount; i++ {
			r := splitmix64(&rng)
			k := uint32((uint64(i)*2654435761) ^ (r & 0xFFFF0000)) | 1
			// Ensure unique low bits per index so cardinality is exact
			k = (k & ^uint32(0xFFF)) | uint32(i&0xFFF)
			pay := uint32((r >> 32) ^ uint64(i*31+7))
			gDim[i] = DimTuple{Key: k, Payload: pay}
			gTable.Upsert(k, pay)
		}

		// Upsert pass updating 25% of keys
		for i := 0; i < dimCount; i += 4 {
			gDim[i].Payload ^= 0x55AA33CC
			gTable.Upsert(gDim[i].Key, gDim[i].Payload)
		}

		// Generate fact probe stream (mix of Zipfian hot hits, uniform hits, and misses)
		for i := 0; i < len(gFacts); i++ {
			r := splitmix64(&rng)
			var jk uint32
			sel := i % 10
			if sel < 3 {
				// Hot keys (first 64 dimension keys)
				jk = gDim[int(r%64)].Key
			} else if sel < 7 {
				// Uniform hits
				jk = gDim[int(r%uint64(dimCount))].Key
			} else {
				// Non-matching keys (even low bit, never in gDim)
				jk = uint32(r<<1) & ^uint32(1)
			}
			gFacts[i] = FactTuple{
				JoinKey: jk,
				Qty:     uint32(1 + (r & 15)),
				Price:   uint32(5 + ((r >> 8) & 63)),
			}
		}

		// 4-way batched vectorized probe
		var st JoinStats
		for i := 0; i < len(gFacts); i += 4 {
			keys := [4]uint32{
				gFacts[i].JoinKey,
				gFacts[i+1].JoinKey,
				gFacts[i+2].JoinKey,
				gFacts[i+3].JoinKey,
			}
			vals, hitMask := gTable.ProbeBatch4(keys)
			for lane := 0; lane < 4; lane++ {
				if ((hitMask >> uint(lane)) & 1) != 0 {
					st.Matches++
					f := gFacts[i+lane]
					st.RevenueSum += uint64(vals[lane]) * uint64(f.Qty) * uint64(f.Price)
					st.PayloadXor ^= uint64(vals[lane]) << uint((lane*8)&31)
				} else {
					st.Misses++
				}
			}
		}
		st.MaxPSL = gTable.MaxPSL
		st.Steals = gTable.Steals

		// Mix round stats into FNV-1a using encoding/binary
		var vals [4]uint64
		vals[0] = st.RevenueSum
		vals[1] = st.PayloadXor
		vals[2] = uint64(st.Matches) | (uint64(st.Misses) << 32)
		vals[3] = uint64(st.Steals) | (uint64(st.MaxPSL) << 32) | (uint64(gTable.TagReject) << 40)
		for _, v := range vals {
			binary.LittleEndian.PutUint64(scratch[:], v)
			totalDigest = fnv1a64Bytes(totalDigest, scratch[:])
		}
	}

	return totalDigest
}
