package main

import "sort"

type SkylinePacker struct {
	BinW       int32
	BinH       int32
	UseWaste   bool
	Skyline    []SkylineNode
	Waste      WasteMap
	Placements []Placement
	Stats      PackerStats
}

func (p *SkylinePacker) Init(w, h int32, useWaste bool) {
	p.BinW = w
	p.BinH = h
	p.UseWaste = useWaste
	p.Skyline = append(p.Skyline[:0], SkylineNode{X: 0, Y: 0, Width: w})
	p.Waste.Reset()
	p.Placements = p.Placements[:0]
	p.Stats = PackerStats{
		AtlasW:          w,
		AtlasH:          h,
		MaxSkylineNodes: 1,
	}
}

func (p *SkylinePacker) rectangleFits(idx int, w, h int32) (y int32, ok bool) {
	x := p.Skyline[idx].X
	if x+w > p.BinW {
		return 0, false
	}
	widthLeft := w
	i := idx
	y = p.Skyline[idx].Y
	for widthLeft > 0 {
		if i >= len(p.Skyline) {
			return 0, false
		}
		if p.Skyline[i].Y > y {
			y = p.Skyline[i].Y
		}
		if y+h > p.BinH {
			return 0, false
		}
		widthLeft -= p.Skyline[i].Width
		i++
	}
	return y, true
}

func (p *SkylinePacker) computeWastedArea(idx int, w, y int32) int32 {
	var wasted int32
	rectLeft := p.Skyline[idx].X
	rectRight := rectLeft + w
	for i := idx; i < len(p.Skyline) && p.Skyline[i].X < rectRight; i++ {
		segLeft := p.Skyline[i].X
		segRight := segLeft + p.Skyline[i].Width
		if segLeft < rectLeft {
			segLeft = rectLeft
		}
		if segRight > rectRight {
			segRight = rectRight
		}
		wasted += (segRight - segLeft) * (y - p.Skyline[i].Y)
	}
	return wasted
}

func (p *SkylinePacker) addWasteRectangles(idx int, w, y int32) {
	rectLeft := p.Skyline[idx].X
	rectRight := rectLeft + w
	for i := idx; i < len(p.Skyline) && p.Skyline[i].X < rectRight; i++ {
		segLeft := p.Skyline[i].X
		segRight := segLeft + p.Skyline[i].Width
		if segLeft < rectLeft {
			segLeft = rectLeft
		}
		if segRight > rectRight {
			segRight = rectRight
		}
		wh := y - p.Skyline[i].Y
		if segRight > segLeft && wh > 0 {
			p.Waste.AddRect(FreeRect{
				X: segLeft,
				Y: p.Skyline[i].Y,
				W: segRight - segLeft,
				H: wh,
			})
		}
	}
	p.Waste.MergeAdjacent()
}

func (p *SkylinePacker) addSkylineLevel(idx int, x, y, w, h int32) {
	if p.UseWaste {
		p.addWasteRectangles(idx, w, y)
	}

	newNode := SkylineNode{X: x, Y: y + h, Width: w}
	// Insert newNode at idx
	p.Skyline = append(p.Skyline, SkylineNode{})
	copy(p.Skyline[idx+1:], p.Skyline[idx:])
	p.Skyline[idx] = newNode

	// Shrink or erase overlapped skyline segments after idx
	for i := idx + 1; i < len(p.Skyline); {
		prevEnd := p.Skyline[i-1].X + p.Skyline[i-1].Width
		if p.Skyline[i].X < prevEnd {
			shrink := prevEnd - p.Skyline[i].X
			if p.Skyline[i].Width <= shrink {
				// Remove segment i
				copy(p.Skyline[i:], p.Skyline[i+1:])
				p.Skyline = p.Skyline[:len(p.Skyline)-1]
				continue
			} else {
				p.Skyline[i].X += shrink
				p.Skyline[i].Width -= shrink
				break
			}
		} else {
			break
		}
	}

	// Merge adjacent segments with identical height
	for i := 0; i+1 < len(p.Skyline); {
		if p.Skyline[i].Y == p.Skyline[i+1].Y {
			p.Skyline[i].Width += p.Skyline[i+1].Width
			copy(p.Skyline[i+1:], p.Skyline[i+2:])
			p.Skyline = p.Skyline[:len(p.Skyline)-1]
		} else {
			i++
		}
	}

	if int32(len(p.Skyline)) > p.Stats.MaxSkylineNodes {
		p.Stats.MaxSkylineNodes = int32(len(p.Skyline))
	}
}

func (p *SkylinePacker) Insert(rect SpriteRect, allowRotate bool) bool {
	// 1. Try WasteMap BSSF reclamation first
	if p.UseWaste && len(p.Waste.Free) > 0 {
		wIdx, rot, _, _ := p.Waste.FindBestShortSideFit(rect.W, rect.H, allowRotate)
		if wIdx >= 0 {
			pw, ph := rect.W, rect.H
			if rot {
				pw, ph = rect.H, rect.W
				p.Stats.Rotations++
			}
			px, py := p.Waste.PlaceAndSplit(wIdx, pw, ph)
			p.Placements = append(p.Placements, Placement{
				ID:      rect.ID,
				X:       px,
				Y:       py,
				W:       pw,
				H:       ph,
				Rotated: rot,
			})
			p.Stats.UsedArea += int64(pw) * int64(ph)
			p.Stats.WasteMapPlacements++
			return true
		}
	}

	// 2. Skyline Best-Fit (minimize top Y = y + h, tie-break by minimal wasted area)
	bestTop := int32(1 << 30)
	bestWasted := int32(1 << 30)
	bestIdx := -1
	bestX := int32(0)
	bestY := int32(0)
	bestW := int32(0)
	bestH := int32(0)
	bestRot := false

	for i := 0; i < len(p.Skyline); i++ {
		if y, ok := p.rectangleFits(i, rect.W, rect.H); ok {
			top := y + rect.H
			wasted := p.computeWastedArea(i, rect.W, y)
			if top < bestTop || (top == bestTop && wasted < bestWasted) {
				bestTop = top
				bestWasted = wasted
				bestIdx = i
				bestX = p.Skyline[i].X
				bestY = y
				bestW = rect.W
				bestH = rect.H
				bestRot = false
			}
		}
		if allowRotate && rect.W != rect.H {
			if y, ok := p.rectangleFits(i, rect.H, rect.W); ok {
				top := y + rect.W
				wasted := p.computeWastedArea(i, rect.H, y)
				if top < bestTop || (top == bestTop && wasted < bestWasted) {
					bestTop = top
					bestWasted = wasted
					bestIdx = i
					bestX = p.Skyline[i].X
					bestY = y
					bestW = rect.H
					bestH = rect.W
					bestRot = true
				}
			}
		}
	}

	if bestIdx < 0 {
		return false
	}

	p.addSkylineLevel(bestIdx, bestX, bestY, bestW, bestH)
	p.Placements = append(p.Placements, Placement{
		ID:      rect.ID,
		X:       bestX,
		Y:       bestY,
		W:       bestW,
		H:       bestH,
		Rotated: bestRot,
	})
	p.Stats.UsedArea += int64(bestW) * int64(bestH)
	p.Stats.SkylinePlacements++
	if bestRot {
		p.Stats.Rotations++
	}
	return true
}

func sortSprites(rects []SpriteRect, order SortOrder) {
	sort.Slice(rects, func(i, j int) bool {
		a, b := rects[i], rects[j]
		switch order {
		case SortAreaDesc:
			aa := int64(a.W) * int64(a.H)
			ab := int64(b.W) * int64(b.H)
			if aa != ab {
				return aa > ab
			}
		case SortMaxSideDesc:
			ma := a.W
			if a.H > ma {
				ma = a.H
			}
			mb := b.W
			if b.H > mb {
				mb = b.H
			}
			if ma != mb {
				return ma > mb
			}
		case SortHeightDesc:
			if a.H != b.H {
				return a.H > b.H
			}
			if a.W != b.W {
				return a.W > b.W
			}
		case SortWidthDesc:
			if a.W != b.W {
				return a.W > b.W
			}
			if a.H != b.H {
				return a.H > b.H
			}
		case SortPerimeterDesc:
			pa := a.W + a.H
			pb := b.W + b.H
			if pa != pb {
				return pa > pb
			}
		}
		return a.ID < b.ID
	})
}
