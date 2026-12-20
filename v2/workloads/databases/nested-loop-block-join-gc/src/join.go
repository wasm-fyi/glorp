package main

import "math/bits"

func fnvMix64(h, v uint64) uint64 {
	h ^= v
	h *= 0x100000001b3
	h = bits.RotateLeft64(h, 13) ^ (h >> 27)
	return h
}

type BlockNestedLoopJoin struct {
	outerBuf [OuterBlockCap]Tuple
	innerBuf [PageTuples]Tuple
}

func (j *BlockNestedLoopJoin) Execute(outer, inner *Relation, pred *ThetaPred, blockPages int) JoinStats {
	if blockPages < 1 {
		blockPages = 1
	}
	if blockPages > OuterBlockPages {
		blockPages = OuterBlockPages
	}

	var stats JoinStats
	stats.PairHash = 0xcbf29ce484222325

	for ob := 0; ob < outer.NumPages; ob += blockPages {
		endPage := ob + blockPages
		if endPage > outer.NumPages {
			endPage = outer.NumPages
		}
		// Materialize block of outer pages into cache-resident outerBuf
		outerCount := 0
		for p := ob; p < endPage; p++ {
			for k := 0; k < PageTuples; k++ {
				j.outerBuf[outerCount] = outer.Pages[p][k]
				outerCount++
			}
			stats.PageLoads++
		}
		stats.BlockLoads++

		// Stream inner relation page-by-page against the resident outer block
		for ip := 0; ip < inner.NumPages; ip++ {
			for k := 0; k < PageTuples; k++ {
				j.innerBuf[k] = inner.Pages[ip][k]
			}
			stats.PageLoads++

			for oi := 0; oi < outerCount; oi++ {
				r := &j.outerBuf[oi]
				for ii := 0; ii < PageTuples; ii++ {
					s := &j.innerBuf[ii]
					if pred.Eval(r, s) {
						stats.MatchCount++
						stats.SumVal += int64(r.Val) + int64(s.Val)
						pair := (uint64(r.ID) << 32) | uint64(s.ID)
						stats.PairHash ^= fnvMix64(pair, uint64(uint32(r.Val^s.Val)))
					}
				}
			}
		}
	}

	return stats
}
