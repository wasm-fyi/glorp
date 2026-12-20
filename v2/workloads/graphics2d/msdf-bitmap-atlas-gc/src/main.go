package main

import "math"

var (
	gInitialized bool
	gNumGlyphs   int
	gGlyphs      [16]GlyphShape
	gAtlas       [AtlasW * AtlasH * 3]byte
	gTileScratch [TileSize * TileSize * 3]float64
	gZoomAlpha   [ZoomSize * ZoomSize]byte
)

func ensureInit() {
	if gInitialized {
		return
	}
	gNumGlyphs = buildGlyphBank(&gGlyphs)
	gInitialized = true
}

func fnvBytes(h uint64, b []byte) uint64 {
	for i := 0; i < len(b); i++ {
		h ^= uint64(b[i])
		h *= 1099511628211
	}
	return h
}

//go:wasmexport benchmark
func benchmark() uint64 {
	ensureInit()

	h := uint64(14695981039346656037)
	angleThresh := math.Pi / 3.0 // 60 degrees

	for idx := 0; idx < gNumGlyphs; idx++ {
		EdgeColoringSimple(&gGlyphs[idx], angleThresh, uint64(0x9e3779b9)+uint64(idx*17))
		tx := idx % GridCols
		ty := idx / GridCols
		GenerateMSDFTile(&gGlyphs[idx], gAtlas[:], tx, ty, gTileScratch[:])
	}

	h = fnvBytes(h, gAtlas[:])

	// Reconstruct high-resolution zoomed alpha masks for representative sharp/curved glyphs
	samples := [4][2]int{{0, 0}, {1, 0}, {2, 1}, {3, 3}}
	for s := 0; s < len(samples); s++ {
		ReconstructZoomedGlyph(gAtlas[:], samples[s][0], samples[s][1], gZoomAlpha[:])
		h = fnvBytes(h, gZoomAlpha[:])
	}

	return h
}

func main() {}
