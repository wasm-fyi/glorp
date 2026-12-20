package main

import (
	"encoding/binary"
	"hash/fnv"
)

var (
	gPacker     SkylinePacker
	gBestPacker SkylinePacker
	gScratch    []SpriteRect
)

func splitmix64(state *uint64) uint64 {
	*state += 0x9e3779b97f4a7c15
	z := *state
	z = (z ^ (z >> 30)) * 0xbf58476d1ce4e5b9
	z = (z ^ (z >> 27)) * 0x94d049bb133111eb
	return z ^ (z >> 31)
}

func generateAtlasBatch(kind int, count int, seed uint64) []SpriteRect {
	gScratch = gScratch[:0]
	rng := seed
	for i := 0; i < count; i++ {
		r1 := splitmix64(&rng)
		r2 := splitmix64(&rng)
		var w, h int32
		switch kind {
		case 0: // UI icons & banners
			if i%7 == 0 {
				w = 64 + int32(r1%96)
				h = 16 + int32(r2%28)
			} else {
				w = 14 + int32(r1%42)
				h = 14 + int32(r2%42)
			}
		case 1: // Bitmap font glyphs (tall narrow rects)
			w = 8 + int32(r1%24)
			h = 18 + int32(r2%38)
		case 2: // Isometric tilemap & foliage sprites
			w = 24 + int32(r1%68)
			h = 20 + int32(r2%72)
		default: // VFX particle frames & decals
			w = 16 + int32(r1%52)
			h = 16 + int32(r2%52)
		}
		gScratch = append(gScratch, SpriteRect{ID: int32(i), W: w, H: h})
	}
	return gScratch
}

func verifyPacking(pls []Placement, expectedCount int, binW, binH int32) bool {
	if len(pls) != expectedCount {
		return false
	}
	for i := 0; i < len(pls); i++ {
		a := pls[i]
		if a.X < 0 || a.Y < 0 || a.W <= 0 || a.H <= 0 || a.X+a.W > binW || a.Y+a.H > binH {
			return false
		}
		for j := i + 1; j < len(pls); j++ {
			b := pls[j]
			if a.X < b.X+b.W && a.X+a.W > b.X && a.Y < b.Y+b.H && a.Y+a.H > b.Y {
				return false
			}
		}
	}
	return true
}

func packBestPOTAtlas(sprites []SpriteRect, allowRotate bool) (SkylinePacker, bool) {
	potDims := [][2]int32{
		{256, 256},
		{512, 256},
		{512, 512},
		{1024, 512},
		{1024, 1024},
		{2048, 1024},
	}
	orders := []SortOrder{
		SortAreaDesc,
		SortMaxSideDesc,
		SortHeightDesc,
		SortWidthDesc,
		SortPerimeterDesc,
	}

	var totalArea int64
	for i := range sprites {
		totalArea += int64(sprites[i].W) * int64(sprites[i].H)
	}

	for _, dim := range potDims {
		bw, bh := dim[0], dim[1]
		if int64(bw)*int64(bh) < totalArea {
			continue
		}
		found := false
		bestScore := int64(1 << 60)

		for _, ord := range orders {
			sortSprites(sprites, ord)
			for _, useWaste := range []bool{true, false} {
				gPacker.Init(bw, bh, useWaste)
				ok := true
				for i := range sprites {
					if !gPacker.Insert(sprites[i], allowRotate) {
						ok = false
						break
					}
				}
				if ok {
					// Score by highest Y contour + waste count
					var maxY int32
					for i := range gPacker.Placements {
						top := gPacker.Placements[i].Y + gPacker.Placements[i].H
						if top > maxY {
							maxY = top
						}
					}
					score := int64(maxY)*1000 + int64(len(gPacker.Waste.Free))
					if !found || score < bestScore {
						found = true
						bestScore = score
						gBestPacker.BinW = gPacker.BinW
						gBestPacker.BinH = gPacker.BinH
						gBestPacker.Stats = gPacker.Stats
						gBestPacker.Stats.WasteMerges = gPacker.Waste.Merges
						gBestPacker.Placements = append(gBestPacker.Placements[:0], gPacker.Placements...)
					}
				}
			}
		}
		if found {
			return gBestPacker, true
		}
	}
	return gBestPacker, false
}

//go:wasmexport benchmark
func benchmark() uint64 {
	h := fnv.New64a()
	var buf [8]byte

	batches := []struct {
		kind  int
		count int
		rot   bool
		seed  uint64
	}{
		{0, 180, true, 0xA71A5_0001},
		{1, 260, false, 0xA71A5_0002},
		{2, 140, true, 0xA71A5_0003},
		{3, 220, true, 0xA71A5_0004},
	}

	for bi, b := range batches {
		sprites := generateAtlasBatch(b.kind, b.count, b.seed)
		res, ok := packBestPOTAtlas(sprites, b.rot)
		if !ok || !verifyPacking(res.Placements, b.count, res.BinW, res.BinH) {
			return 0xDEAD000000000000 | uint64(bi+1)
		}

		binary.LittleEndian.PutUint32(buf[0:4], uint32(res.AtlasW()))
		binary.LittleEndian.PutUint32(buf[4:8], uint32(res.AtlasH()))
		h.Write(buf[:])
		binary.LittleEndian.PutUint64(buf[:], uint64(res.Stats.UsedArea))
		h.Write(buf[:])
		binary.LittleEndian.PutUint32(buf[0:4], uint32(res.Stats.SkylinePlacements))
		binary.LittleEndian.PutUint32(buf[4:8], uint32(res.Stats.WasteMapPlacements))
		h.Write(buf[:])
		binary.LittleEndian.PutUint32(buf[0:4], uint32(res.Stats.Rotations))
		binary.LittleEndian.PutUint32(buf[4:8], uint32(res.Stats.WasteMerges))
		h.Write(buf[:])

		for i := range res.Placements {
			p := res.Placements[i]
			rotBit := uint32(0)
			if p.Rotated {
				rotBit = 1
			}
			binary.LittleEndian.PutUint32(buf[0:4], uint32(p.ID<<16)|uint32(p.X<<1)|rotBit)
			binary.LittleEndian.PutUint32(buf[4:8], uint32(p.Y<<16)|uint32(p.W<<8)|uint32(p.H))
			h.Write(buf[:])
		}
	}

	return h.Sum64()
}

func (p SkylinePacker) AtlasW() int32 { return p.BinW }
func (p SkylinePacker) AtlasH() int32 { return p.BinH }

func main() {}
