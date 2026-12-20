package main

var (
	gOuterPages [OuterTotalPages]Page
	gInnerPages [InnerTotalPages]Page
	gJoin       BlockNestedLoopJoin
)

func splitmix64(state *uint64) uint64 {
	*state += 0x9e3779b97f4a7c15
	z := *state
	z = (z ^ (z >> 30)) * 0xbf58476d1ce4e5b9
	z = (z ^ (z >> 27)) * 0x94d049bb133111eb
	return z ^ (z >> 31)
}

func fillRelation(pages []Page, numPages int, seed uint64, idBase uint32) {
	rng := seed
	id := idBase
	for p := 0; p < numPages; p++ {
		for k := 0; k < PageTuples; k++ {
			r1 := splitmix64(&rng)
			r2 := splitmix64(&rng)
			low := int32(r1 % 2000)
			span := int32(5 + (r1>>16)%80)
			pages[p][k] = Tuple{
				ID:   id,
				Key:  int32((r2 & 0x7FF) - 1024),
				Low:  low,
				High: low + span,
				Val:  int32((r2 >> 16) % 1000),
				Dept: uint16((r1 >> 32) % 12),
				Tag:  uint16((r2 >> 40) & 0xFF),
			}
			id++
		}
	}
}

//go:wasmexport benchmark
func benchmark() uint64 {
	fillRelation(gOuterPages[:], OuterTotalPages, 0x13579BDF2468ACE0, 1)
	fillRelation(gInnerPages[:], InnerTotalPages, 0xCAFEBABEDEADBEEF, 10001)

	outerRel := Relation{Pages: gOuterPages[:], NumPages: OuterTotalPages}
	innerRel := Relation{Pages: gInnerPages[:], NumPages: InnerTotalPages}

	preds := [3]ThetaPred{
		{Kind: PredIntervalOverlap},
		{Kind: PredBandJoin, BandWidth: 24, Mask: 0x03},
		{Kind: PredInequalityComposite, Threshold: 1450, Mask: 0x07},
	}

	digest := uint64(0xcbf29ce484222325)
	for i := 0; i < len(preds); i++ {
		s4 := gJoin.Execute(&outerRel, &innerRel, &preds[i], OuterBlockPages)
		if i == 0 {
			// Verify block-size invariance: 1-page block vs 4-page block yield identical join results
			s1 := gJoin.Execute(&outerRel, &innerRel, &preds[i], 1)
			if s4.MatchCount != s1.MatchCount || s4.SumVal != s1.SumVal || s4.PairHash != s1.PairHash {
				return 0xDEAD000100000000 | uint64(i)
			}
		}
		digest = fnvMix64(digest, s4.MatchCount)
		digest = fnvMix64(digest, uint64(s4.SumVal))
		digest = fnvMix64(digest, s4.PairHash)
		digest = fnvMix64(digest, s4.BlockLoads)
		digest = fnvMix64(digest, s4.PageLoads)
	}

	return digest
}

func main() {}
