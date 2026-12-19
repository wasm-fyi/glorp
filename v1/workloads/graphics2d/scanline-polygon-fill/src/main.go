package main

var (
	gCanvas [CanvasW * CanvasH]byte
	gFiller ScanlineFiller
	gOuter  [256]Point
	gHole   [64]Point
)

func clearCanvas(c []byte) {
	for i := range c {
		c[i] = 0
	}
}

func fnv1aU64(h uint64, v uint64) uint64 {
	for s := uint(0); s < 64; s += 8 {
		h ^= (v >> s) & 0xff
		h *= 1099511628211
	}
	return h
}

func fnv1aBytes(h uint64, b []byte) uint64 {
	for i := 0; i < len(b); i++ {
		h ^= uint64(b[i])
		h *= 1099511628211
	}
	return h
}

//go:export benchmark
func benchmark() uint64 {
	h := uint64(14695981039346656037)

	// 1. Verify Even-Odd vs Non-Zero winding rule on a self-intersecting 5-pointed pentagram
	nStar := buildStarPolygon(gOuter[:], 128.0, 128.0, 100.0, 5, 2)

	clearCanvas(gCanvas[:])
	gFiller.Reset(CanvasW, CanvasH)
	gFiller.AddContour(gOuter[:nStar], true)
	eoPixels := gFiller.Rasterize(gCanvas[:], RuleEvenOdd, 100)
	if gCanvas[128*CanvasW+128] != 0 {
		return 0xDEAD0001
	}
	h = fnv1aU64(h, uint64(eoPixels))
	h = fnv1aBytes(h, gCanvas[:])

	clearCanvas(gCanvas[:])
	gFiller.Reset(CanvasW, CanvasH)
	gFiller.AddContour(gOuter[:nStar], true)
	nzPixels := gFiller.Rasterize(gCanvas[:], RuleNonZero, 200)
	if gCanvas[128*CanvasW+128] != 200 {
		return 0xDEAD0002
	}
	if nzPixels <= eoPixels {
		return 0xDEAD0003
	}
	h = fnv1aU64(h, uint64(nzPixels))
	h = fnv1aBytes(h, gCanvas[:])

	// 2. Concave gear with opposite-winding hole
	nGear, nHole := buildGearContours(gOuter[:], gHole[:], 128.0, 128.0, 112.0, 86.0, 34.0, 14)
	for ruleIdx := 0; ruleIdx < 2; ruleIdx++ {
		clearCanvas(gCanvas[:])
		gFiller.Reset(CanvasW, CanvasH)
		gFiller.AddContour(gOuter[:nGear], true)
		gFiller.AddContour(gHole[:nHole], true)
		cnt := gFiller.Rasterize(gCanvas[:], FillRule(ruleIdx), byte(80+ruleIdx*40))
		if gCanvas[128*CanvasW+128] != 0 {
			return 0xDEAD0004
		}
		h = fnv1aU64(h, uint64(cnt))
		h = fnv1aBytes(h, gCanvas[:])
	}

	// 3. Spiral ribbon + concave sawtooths + heptagrams layered onto shared framebuffer
	clearCanvas(gCanvas[:])

	nSpiral := buildSpiralRibbon(gOuter[:], 128.0, 128.0, 18.0, 110.0, 48)
	gFiller.Reset(CanvasW, CanvasH)
	gFiller.AddContour(gOuter[:nSpiral], true)
	c1 := gFiller.Rasterize(gCanvas[:], RuleNonZero, 220)
	h = fnv1aU64(h, uint64(c1))

	nSaw := buildConcaveSawtooth(gOuter[:], 16.0, 18.0, 224.0, 90.0, 11)
	gFiller.Reset(CanvasW, CanvasH)
	gFiller.AddContour(gOuter[:nSaw], true)
	c2 := gFiller.Rasterize(gCanvas[:], RuleEvenOdd, 140)
	h = fnv1aU64(h, uint64(c2))

	nHept := buildStarPolygon(gOuter[:], 72.0, 188.0, 56.0, 7, 3)
	gFiller.Reset(CanvasW, CanvasH)
	gFiller.AddContour(gOuter[:nHept], true)
	c3 := gFiller.Rasterize(gCanvas[:], RuleNonZero, 175)
	h = fnv1aU64(h, uint64(c3))

	nHept2 := buildStarPolygon(gOuter[:], 188.0, 188.0, 52.0, 7, 2)
	gFiller.Reset(CanvasW, CanvasH)
	gFiller.AddContour(gOuter[:nHept2], true)
	c4 := gFiller.Rasterize(gCanvas[:], RuleEvenOdd, 95)
	h = fnv1aU64(h, uint64(c4))

	h = fnv1aBytes(h, gCanvas[:])
	return h
}
