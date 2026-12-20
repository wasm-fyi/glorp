package main

import (
	"image"
	"sort"
)

const (
	imgW = 128
	imgH = 128
	numPx = imgW * imgH

	labelUnvisited int32 = 0
	labelQueued    int32 = -1
	labelWshed     int32 = -2
	maxBasins            = 128
)

var (
	gRawBuf   [numPx]uint8
	gGradBuf  [numPx]uint8
	gLabelBuf [numPx]int32
	gSeedFlag [numPx]uint8

	// 256-bucket hierarchical FIFO queue using static intrusive linked-list + ring
	// Each pixel can be queued at most once in Meyer flooding, so next[numPx] suffices!
	gBucketHead [256]int32
	gBucketTail [256]int32
	gQueueNext  [numPx]int32

	// Scratch queue for regional-minima / connected-component marker extraction
	gBFSQueue [numPx]int32

	gStats [maxBasins]basinStat
)

type basinStat struct {
	id        int32
	area      uint32
	sumI      uint64
	minX      int32
	minY      int32
	maxX      int32
	maxY      int32
	perimeter uint32
}

type byAreaDesc []basinStat

func (a byAreaDesc) Len() int { return len(a) }
func (a byAreaDesc) Less(i, j int) bool {
	if a[i].area != a[j].area {
		return a[i].area > a[j].area
	}
	return a[i].id < a[j].id
}
func (a byAreaDesc) Swap(i, j int) { a[i], a[j] = a[j], a[i] }

func fnv1a64(h, v uint64) uint64 {
	for i := 0; i < 8; i++ {
		h ^= v & 0xff
		h *= 1099511628211
		v >>= 8
	}
	return h
}

func synthesizeCellMicroscopy(img *image.Gray) {
	// Generate synthetic multi-cell / Voronoi-like biological microscopy image
	// with overlapping dark nuclei/cells separated by bright membrane ridges.
	type cellCenter struct {
		cx, cy, r2 int32
		depth      uint8
	}
	var cells [24]cellCenter
	rng := uint32(0x2468ACE1)
	for i := 0; i < len(cells); i++ {
		gx := int32(i%6)*20 + 14
		gy := int32(i/6)*30 + 18
		rng ^= rng << 13
		rng ^= rng >> 17
		rng ^= rng << 5
		jx := int32(rng&7) - 3
		jy := int32((rng>>4)&7) - 3
		rad := int32(10 + ((rng >> 8) & 7))
		cells[i] = cellCenter{
			cx:    gx + jx,
			cy:    gy + jy,
			r2:    rad * rad,
			depth: uint8(150 + ((rng >> 12) & 63)),
		}
	}

	for y := 0; y < imgH; y++ {
		for x := 0; x < imgW; x++ {
			rng ^= rng << 13
			rng ^= rng >> 17
			rng ^= rng << 5
			// Bright background/ridge baseline
			val := int32(220)
			for i := 0; i < len(cells); i++ {
				dx := int32(x) - cells[i].cx
				dy := int32(y) - cells[i].cy
				d2 := dx*dx + dy*dy
				if d2 < cells[i].r2 {
					// Parabolic dark basin inside cell interior
					cand := 24 + (d2*int32(cells[i].depth))/cells[i].r2
					if cand < val {
						val = cand
					}
				}
			}
			// Add gentle sinusoidal illumination gradient + sensor noise
			illum := ((x*3 + y*5) >> 4) & 15
			noise := int32(rng&7) - 3
			v := val + int32(illum) + noise
			if v < 0 {
				v = 0
			} else if v > 255 {
				v = 255
			}
			img.Pix[y*img.Stride+x] = uint8(v)
		}
	}
}

func computeSobelGradient(src *image.Gray, grad *image.Gray) {
	// 3x3 Sobel gradient magnitude mapped to [0, 255]
	for y := 0; y < imgH; y++ {
		ym := y - 1
		if ym < 0 {
			ym = 0
		}
		yp := y + 1
		if yp >= imgH {
			yp = imgH - 1
		}
		for x := 0; x < imgW; x++ {
			xm := x - 1
			if xm < 0 {
				xm = 0
			}
			xp := x + 1
			if xp >= imgW {
				xp = imgW - 1
			}

			tl := int32(src.Pix[ym*imgW+xm])
			tc := int32(src.Pix[ym*imgW+x])
			tr := int32(src.Pix[ym*imgW+xp])
			ml := int32(src.Pix[y*imgW+xm])
			mr := int32(src.Pix[y*imgW+xp])
			bl := int32(src.Pix[yp*imgW+xm])
			bc := int32(src.Pix[yp*imgW+x])
			br := int32(src.Pix[yp*imgW+xp])

			gx := (tr + 2*mr + br) - (tl + 2*ml + bl)
			gy := (bl + 2*bc + br) - (tl + 2*tc + tr)
			if gx < 0 {
				gx = -gx
			}
			if gy < 0 {
				gy = -gy
			}
			// Fast octagonal magnitude approximation: max + min/2
			var mag int32
			if gx > gy {
				mag = gx + (gy >> 1)
			} else {
				mag = gy + (gx >> 1)
			}
			// Scale down by 2 to fit [0, 255] nicely while preserving ridge contrast
			mag >>= 1
			if mag > 255 {
				mag = 255
			}
			grad.Pix[y*imgW+x] = uint8(mag)
		}
	}
}

func resetQueue() {
	for i := 0; i < 256; i++ {
		gBucketHead[i] = -1
		gBucketTail[i] = -1
	}
	for i := 0; i < numPx; i++ {
		gLabelBuf[i] = labelUnvisited
		gSeedFlag[i] = 0
		gQueueNext[i] = -1
	}
}

func pushBucket(level uint8, idx int32) {
	gQueueNext[idx] = -1
	tail := gBucketTail[level]
	if tail == -1 {
		gBucketHead[level] = idx
		gBucketTail[level] = idx
	} else {
		gQueueNext[tail] = idx
		gBucketTail[level] = idx
	}
}

func popBucket(level uint8) int32 {
	head := gBucketHead[level]
	if head == -1 {
		return -1
	}
	next := gQueueNext[head]
	gBucketHead[level] = next
	if next == -1 {
		gBucketTail[level] = -1
	}
	gQueueNext[head] = -1
	return head
}

func extractBasinMarkers(src *image.Gray, grad *image.Gray) int32 {
	// Extract low-gradient dark interior basins as watershed markers via BFS connected components.
	var numLabels int32
	for i := 0; i < numPx; i++ {
		if gLabelBuf[i] != labelUnvisited {
			continue
		}
		if src.Pix[i] > 110 || grad.Pix[i] > 28 {
			continue
		}
		if numLabels >= maxBasins {
			break
		}
		numLabels++
		curLabel := numLabels
		head, tail := 0, 0
		gBFSQueue[tail] = int32(i)
		tail++
		gLabelBuf[i] = curLabel
		gSeedFlag[i] = 1

		for head < tail {
			p := gBFSQueue[head]
			head++
			px := int(p) % imgW
			py := int(p) / imgW
			for dy := -1; dy <= 1; dy++ {
				ny := py + dy
				if ny < 0 || ny >= imgH {
					continue
				}
				for dx := -1; dx <= 1; dx++ {
					if dx == 0 && dy == 0 {
						continue
					}
					nx := px + dx
					if nx < 0 || nx >= imgW {
						continue
					}
					q := int32(ny*imgW + nx)
					if gLabelBuf[q] == labelUnvisited && src.Pix[q] <= 115 && grad.Pix[q] <= 32 {
						gLabelBuf[q] = curLabel
						gSeedFlag[q] = 1
						gBFSQueue[tail] = q
						tail++
					}
				}
			}
		}
	}
	return numLabels
}

func runMeyerWatershed(grad *image.Gray) (wshedCount uint32, labeledCount uint32) {
	// Seed hierarchical priority queue with boundary neighbors of initial markers
	for p := int32(0); p < numPx; p++ {
		if gLabelBuf[p] <= 0 {
			continue
		}
		px := int(p) % imgW
		py := int(p) / imgW
		for dy := -1; dy <= 1; dy++ {
			ny := py + dy
			if ny < 0 || ny >= imgH {
				continue
			}
			for dx := -1; dx <= 1; dx++ {
				if dx == 0 && dy == 0 {
					continue
				}
				nx := px + dx
				if nx < 0 || nx >= imgW {
					continue
				}
				q := int32(ny*imgW + nx)
				if gLabelBuf[q] == labelUnvisited {
					gLabelBuf[q] = labelQueued
					pushBucket(grad.Pix[q], q)
				}
			}
		}
	}

	// Meyer hierarchical flooding from level 0..255
	curLevel := 0
	for curLevel < 256 {
		p := popBucket(uint8(curLevel))
		if p == -1 {
			curLevel++
			continue
		}

		px := int(p) % imgW
		py := int(p) / imgW

		// Inspect 8-connected neighbors for distinct catchment labels
		var foundLabel int32
		conflict := false
		for dy := -1; dy <= 1; dy++ {
			ny := py + dy
			if ny < 0 || ny >= imgH {
				continue
			}
			for dx := -1; dx <= 1; dx++ {
				if dx == 0 && dy == 0 {
					continue
				}
				nx := px + dx
				if nx < 0 || nx >= imgW {
					continue
				}
				q := ny*imgW + nx
				ql := gLabelBuf[q]
				if ql > 0 {
					if foundLabel == 0 {
						foundLabel = ql
					} else if ql != foundLabel {
						conflict = true
					}
				}
			}
		}

		if conflict {
			gLabelBuf[p] = labelWshed
			wshedCount++
			continue
		}

		if foundLabel > 0 {
			gLabelBuf[p] = foundLabel
			labeledCount++
			// Enqueue unvisited neighbors at max(curLevel, grad[q])
			for dy := -1; dy <= 1; dy++ {
				ny := py + dy
				if ny < 0 || ny >= imgH {
					continue
				}
				for dx := -1; dx <= 1; dx++ {
					if dx == 0 && dy == 0 {
						continue
					}
					nx := px + dx
					if nx < 0 || nx >= imgW {
						continue
					}
					q := int32(ny*imgW + nx)
					if gLabelBuf[q] == labelUnvisited {
						gLabelBuf[q] = labelQueued
						lvl := int(grad.Pix[q])
						if lvl < curLevel {
							lvl = curLevel
						}
						pushBucket(uint8(lvl), q)
					}
				}
			}
		}
	}
	return wshedCount, labeledCount
}

//go:wasmexport benchmark
func benchmark() uint64 {
	rawImg := image.Gray{Pix: gRawBuf[:], Stride: imgW, Rect: image.Rect(0, 0, imgW, imgH)}
	gradImg := image.Gray{Pix: gGradBuf[:], Stride: imgW, Rect: image.Rect(0, 0, imgW, imgH)}

	synthesizeCellMicroscopy(&rawImg)
	computeSobelGradient(&rawImg, &gradImg)
	resetQueue()

	numBasins := extractBasinMarkers(&rawImg, &gradImg)
	wshedCount, floodedCount := runMeyerWatershed(&gradImg)

	// Accumulate per-basin area, intensity, bounding box, and boundary perimeter
	for i := int32(0); i < numBasins; i++ {
		gStats[i] = basinStat{
			id:   i + 1,
			minX: imgW,
			minY: imgH,
		}
	}

	for y := 0; y < imgH; y++ {
		for x := 0; x < imgW; x++ {
			idx := y*imgW + x
			lbl := gLabelBuf[idx]
			if lbl > 0 && lbl <= numBasins {
				st := &gStats[lbl-1]
				st.area++
				st.sumI += uint64(rawImg.Pix[idx])
				if int32(x) < st.minX {
					st.minX = int32(x)
				}
				if int32(y) < st.minY {
					st.minY = int32(y)
				}
				if int32(x) > st.maxX {
					st.maxX = int32(x)
				}
				if int32(y) > st.maxY {
					st.maxY = int32(y)
				}
				// Check 4-neighbor boundary
				if x == 0 || y == 0 || x == imgW-1 || y == imgH-1 ||
					gLabelBuf[idx-1] != lbl || gLabelBuf[idx+1] != lbl ||
					gLabelBuf[idx-imgW] != lbl || gLabelBuf[idx+imgW] != lbl {
					st.perimeter++
				}
			}
		}
	}

	sort.Sort(byAreaDesc(gStats[:numBasins]))

	hash := uint64(14695981039346656037)
	hash = fnv1a64(hash, uint64(numBasins))
	hash = fnv1a64(hash, uint64(wshedCount))
	hash = fnv1a64(hash, uint64(floodedCount))

	for i := int32(0); i < numBasins; i++ {
		st := gStats[i]
		hash = fnv1a64(hash, uint64(st.id))
		hash = fnv1a64(hash, uint64(st.area))
		hash = fnv1a64(hash, st.sumI)
		hash = fnv1a64(hash, uint64(st.perimeter))
		hash = fnv1a64(hash, uint64((st.maxX-st.minX)<<16|(st.maxY-st.minY)))
	}

	// Fold full label map in 64-bit chunks
	for i := 0; i < numPx; i += 2 {
		v := (uint64(uint32(gLabelBuf[i])) << 32) | uint64(uint32(gLabelBuf[i+1]))
		hash = fnv1a64(hash, v)
	}

	return hash
}

func main() {}
