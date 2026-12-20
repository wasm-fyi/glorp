package main

// WasteMap manages reclaimed guillotine free rectangles trapped beneath skyline drops.
type WasteMap struct {
	Free   []FreeRect
	Merges int32
}

func (wm *WasteMap) Reset() {
	wm.Free = wm.Free[:0]
	wm.Merges = 0
}

func (wm *WasteMap) AddRect(r FreeRect) {
	if r.W <= 0 || r.H <= 0 {
		return
	}
	wm.Free = append(wm.Free, r)
}

// FindBestShortSideFit searches free rects for Best-Short-Side-Fit (BSSF),
// breaking ties with Best-Long-Side-Fit (BLSF).
func (wm *WasteMap) FindBestShortSideFit(rw, rh int32, allowRotate bool) (idx int, rotated bool, bestShort, bestLong int32) {
	idx = -1
	bestShort = 1 << 30
	bestLong = 1 << 30

	for i := 0; i < len(wm.Free); i++ {
		fr := wm.Free[i]
		if fr.W >= rw && fr.H >= rh {
			leftX := fr.W - rw
			leftY := fr.H - rh
			shortSide := leftX
			longSide := leftY
			if leftY < leftX {
				shortSide = leftY
				longSide = leftX
			}
			if shortSide < bestShort || (shortSide == bestShort && longSide < bestLong) {
				idx = i
				rotated = false
				bestShort = shortSide
				bestLong = longSide
			}
		}
		if allowRotate && rw != rh && fr.W >= rh && fr.H >= rw {
			leftX := fr.W - rh
			leftY := fr.H - rw
			shortSide := leftX
			longSide := leftY
			if leftY < leftX {
				shortSide = leftY
				longSide = leftX
			}
			if shortSide < bestShort || (shortSide == bestShort && longSide < bestLong) {
				idx = i
				rotated = true
				bestShort = shortSide
				bestLong = longSide
			}
		}
	}
	return
}

// PlaceAndSplit removes free rect at idx, places a box of size (pw, ph) at its bottom-left,
// applies Guillotine Split Shorter Leftover Axis (SAS), and merges adjacent free rects.
func (wm *WasteMap) PlaceAndSplit(idx int, pw, ph int32) (x, y int32) {
	fr := wm.Free[idx]
	// Swap-remove idx
	last := len(wm.Free) - 1
	wm.Free[idx] = wm.Free[last]
	wm.Free = wm.Free[:last]

	remW := fr.W - pw
	remH := fr.H - ph

	// Split along shorter leftover axis to maximize remaining contiguous area
	if remW < remH {
		// Horizontal split: right piece has height ph, top piece gets full width fr.W
		if remW > 0 {
			wm.AddRect(FreeRect{X: fr.X + pw, Y: fr.Y, W: remW, H: ph})
		}
		if remH > 0 {
			wm.AddRect(FreeRect{X: fr.X, Y: fr.Y + ph, W: fr.W, H: remH})
		}
	} else {
		// Vertical split: top piece has width pw, right piece gets full height fr.H
		if remW > 0 {
			wm.AddRect(FreeRect{X: fr.X + pw, Y: fr.Y, W: remW, H: fr.H})
		}
		if remH > 0 {
			wm.AddRect(FreeRect{X: fr.X, Y: fr.Y + ph, W: pw, H: remH})
		}
	}

	wm.MergeAdjacent()
	return fr.X, fr.Y
}

// MergeAdjacent coalesces pairs of free rectangles sharing a full edge.
func (wm *WasteMap) MergeAdjacent() {
	if len(wm.Free) < 2 {
		return
	}
	merged := true
	for merged {
		merged = false
		n := len(wm.Free)
		for i := 0; i < n && !merged; i++ {
			a := wm.Free[i]
			for j := i + 1; j < n; j++ {
				b := wm.Free[j]
				if a.W == b.W && a.X == b.X {
					if a.Y+a.H == b.Y {
						wm.Free[i] = FreeRect{X: a.X, Y: a.Y, W: a.W, H: a.H + b.H}
						wm.Free[j] = wm.Free[n-1]
						wm.Free = wm.Free[:n-1]
						wm.Merges++
						merged = true
						break
					}
					if b.Y+b.H == a.Y {
						wm.Free[i] = FreeRect{X: b.X, Y: b.Y, W: b.W, H: a.H + b.H}
						wm.Free[j] = wm.Free[n-1]
						wm.Free = wm.Free[:n-1]
						wm.Merges++
						merged = true
						break
					}
				} else if a.H == b.H && a.Y == b.Y {
					if a.X+a.W == b.X {
						wm.Free[i] = FreeRect{X: a.X, Y: a.Y, W: a.W + b.W, H: a.H}
						wm.Free[j] = wm.Free[n-1]
						wm.Free = wm.Free[:n-1]
						wm.Merges++
						merged = true
						break
					}
					if b.X+b.W == a.X {
						wm.Free[i] = FreeRect{X: b.X, Y: b.Y, W: a.W + b.W, H: b.H}
						wm.Free[j] = wm.Free[n-1]
						wm.Free = wm.Free[:n-1]
						wm.Merges++
						merged = true
						break
					}
				}
			}
		}
	}
}
