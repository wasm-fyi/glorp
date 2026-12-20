package main

var (
	gInitialized bool
	gBin         MaxRectsBin
	gFreeBuf     [1024]Rect
	gUsedBuf     [512]Rect
	gCorpus      [320]SpriteSpec
	gScratch     [320]SpriteSpec
	gOverflow    [320]SpriteSpec
	gNextPage    [320]SpriteSpec
)

func ensureInit() {
	if gInitialized {
		return
	}
	gBin.FreeRects = gFreeBuf[:0]
	gBin.UsedRects = gUsedBuf[:0]
	gInitialized = true
}

func fnvU32(h uint64, v uint32) uint64 {
	h ^= uint64(v & 0xff)
	h *= 1099511628211
	h ^= uint64((v >> 8) & 0xff)
	h *= 1099511628211
	h ^= uint64((v >> 16) & 0xff)
	h *= 1099511628211
	h ^= uint64((v >> 24) & 0xff)
	h *= 1099511628211
	return h
}

func hashBin(h uint64, b *MaxRectsBin) uint64 {
	if b.VerifyNoOverlaps() {
		h = fnvU32(h, 1)
	} else {
		h = fnvU32(h, 0)
	}
	h = fnvU32(h, uint32(len(b.UsedRects)))
	h = fnvU32(h, uint32(len(b.FreeRects)))
	h = fnvU32(h, uint32(b.UsedArea))
	for i := 0; i < len(b.UsedRects); i++ {
		r := b.UsedRects[i]
		h = fnvU32(h, uint32(r.ID))
		h = fnvU32(h, uint32(r.X))
		h = fnvU32(h, uint32(r.Y))
		h = fnvU32(h, uint32(r.W))
		h = fnvU32(h, uint32(r.H))
		if r.Rotated {
			h = fnvU32(h, 1)
		} else {
			h = fnvU32(h, 0)
		}
	}
	return h
}

//go:wasmexport benchmark
func benchmark() uint64 {
	ensureInit()
	h := uint64(14695981039346656037)

	corpus := generateSpriteCorpus(gCorpus[:0], len(gCorpus), 0x9e3779b97f4a7c15)

	// Pass 1: Online Best-Short-Side-Fit multi-page atlas packing (512x512, 1px pad, no rotate)
	overflow := append(gOverflow[:0], corpus...)
	nextPage := gNextPage[:0]
	pages := uint32(0)
	for len(overflow) > 0 && pages < 8 {
		gBin.Reset(512, 512, 1, false)
		nextPage = nextPage[:0]
		for i := 0; i < len(overflow); i++ {
			sp := overflow[i]
			if _, ok := gBin.Insert(sp.W, sp.H, sp.ID, BestShortSideFit); !ok {
				nextPage = append(nextPage, sp)
			}
		}
		h = hashBin(h, &gBin)
		overflow, nextPage = nextPage, overflow
		pages++
	}
	h = fnvU32(h, pages)

	// Pass 2: Global-best BSSF offline batch packing (512x512, 2px pad, rotation allowed)
	gBin.Reset(512, 512, 2, true)
	placedGlobal := gBin.InsertBatchGlobal(corpus[:180], gScratch[:0], BestShortSideFit)
	h = fnvU32(h, uint32(placedGlobal))
	h = hashBin(h, &gBin)

	// Pass 3: Sorted-descending comparative heuristics on 512x512 with rotation
	heuristics := [4]Heuristic{BestShortSideFit, BestLongSideFit, BestAreaFit, ContactPointRule}
	for i := 0; i < len(heuristics); i++ {
		gBin.Reset(512, 512, 1, true)
		placed := gBin.InsertSorted(corpus, gScratch[:0], heuristics[i])
		h = fnvU32(h, uint32(placed))
		h = hashBin(h, &gBin)
	}

	return h
}

func main() {}
