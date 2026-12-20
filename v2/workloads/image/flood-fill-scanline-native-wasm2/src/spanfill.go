package main

const (
	MaxCanvasW    = 128
	MaxCanvasH    = 128
	MaxCanvasPix  = MaxCanvasW * MaxCanvasH
	SpanQueueCap  = 4096
	BitsetWords   = (MaxCanvasPix + 63) / 64
	BitMaskBytes  = (MaxCanvasPix + 7) / 8
)

type DistanceMetric uint8

const (
	MetricManhattan DistanceMetric = 0
	MetricEuclidean DistanceMetric = 1
)

type SpanSegment struct {
	Y  int32
	X1 int32
	X2 int32
	DY int32
}

type FloodCanvas struct {
	W             int
	H             int
	Pixels        [MaxCanvasPix * 4]uint8
	AlphaMask     [MaxCanvasPix]uint8
	BitMask       [BitMaskBytes]uint8
	Visited       [BitsetWords]uint64
	Queue         [SpanQueueCap]SpanSegment
	QHead         int
	QTail         int
	QCount        int
	MaxQueueDepth int
}

func (c *FloodCanvas) Init(w, h int) {
	c.W = w
	c.H = h
}

func (c *FloodCanvas) ClearWorkState() {
	words := (c.W*c.H + 63) / 64
	for i := 0; i < words; i++ {
		c.Visited[i] = 0
	}
	bbytes := (c.W*c.H + 7) / 8
	for i := 0; i < bbytes; i++ {
		c.BitMask[i] = 0
	}
	total := c.W * c.H
	for i := 0; i < total; i++ {
		c.AlphaMask[i] = 0
	}
	c.QHead = 0
	c.QTail = 0
	c.QCount = 0
	c.MaxQueueDepth = 0
}

func (c *FloodCanvas) SetPixel(x, y int, r, g, b, a uint8) {
	off := (y*c.W + x) * 4
	c.Pixels[off] = r
	c.Pixels[off+1] = g
	c.Pixels[off+2] = b
	c.Pixels[off+3] = a
}

func (c *FloodCanvas) isVisited(idx int) bool {
	return (c.Visited[idx>>6] & (uint64(1) << (uint(idx) & 63))) != 0
}

func (c *FloodCanvas) markVisited(idx int) {
	c.Visited[idx>>6] |= uint64(1) << (uint(idx) & 63)
	c.BitMask[idx>>3] |= uint8(1) << (uint(idx) & 7)
}

func (c *FloodCanvas) pushSpan(y, x1, x2, dy int) {
	if y < 0 || y >= c.H || x1 > x2 {
		return
	}
	if c.QCount >= SpanQueueCap {
		return
	}
	c.Queue[c.QTail] = SpanSegment{
		Y:  int32(y),
		X1: int32(x1),
		X2: int32(x2),
		DY: int32(dy),
	}
	c.QTail = (c.QTail + 1) & (SpanQueueCap - 1)
	c.QCount++
	if c.QCount > c.MaxQueueDepth {
		c.MaxQueueDepth = c.QCount
	}
}

func (c *FloodCanvas) popSpan() (SpanSegment, bool) {
	if c.QCount == 0 {
		return SpanSegment{}, false
	}
	seg := c.Queue[c.QHead]
	c.QHead = (c.QHead + 1) & (SpanQueueCap - 1)
	c.QCount--
	return seg, true
}

func abs32(v int32) int32 {
	if v < 0 {
		return -v
	}
	return v
}

// matchColor evaluates Manhattan or Euclidean color distance against seed RGB and returns alpha weight.
func (c *FloodCanvas) matchColor(x, y int, sr, sg, sb uint8, tol int32, tolSq int32, metric DistanceMetric) (bool, uint8) {
	idx := y*c.W + x
	if c.isVisited(idx) {
		return false, 0
	}
	off := idx * 4
	dr := int32(c.Pixels[off]) - int32(sr)
	dg := int32(c.Pixels[off+1]) - int32(sg)
	db := int32(c.Pixels[off+2]) - int32(sb)

	if metric == MetricManhattan {
		dist := abs32(dr) + abs32(dg) + abs32(db)
		if dist > tol {
			return false, 0
		}
		if tol == 0 {
			return true, 255
		}
		alpha := 255 - (dist*200)/tol
		if alpha < 55 {
			alpha = 55
		}
		return true, uint8(alpha)
	}

	distSq := dr*dr + dg*dg + db*db
	if distSq > tolSq {
		return false, 0
	}
	if tolSq == 0 {
		return true, 255
	}
	alpha := 255 - (distSq*200)/tolSq
	if alpha < 55 {
		alpha = 55
	}
	return true, uint8(alpha)
}

func (c *FloodCanvas) paintPixel(x, y int, fillR, fillG, fillB, fillA, maskVal uint8) {
	idx := y*c.W + x
	c.markVisited(idx)
	c.AlphaMask[idx] = maskVal
	off := idx * 4
	c.Pixels[off] = fillR
	c.Pixels[off+1] = fillG
	c.Pixels[off+2] = fillB
	c.Pixels[off+3] = fillA
}

// FloodFill performs non-recursive scanline-span flood fill using a circular span-segment queue.
func (c *FloodCanvas) FloodFill(seedX, seedY int, fillR, fillG, fillB, fillA uint8, tol int32, metric DistanceMetric) int {
	if seedX < 0 || seedX >= c.W || seedY < 0 || seedY >= c.H {
		return 0
	}
	c.ClearWorkState()

	seedOff := (seedY*c.W + seedX) * 4
	sr := c.Pixels[seedOff]
	sg := c.Pixels[seedOff+1]
	sb := c.Pixels[seedOff+2]
	tolSq := tol * tol

	// Find initial horizontal span around seed
	lx := seedX
	for lx > 0 {
		ok, _ := c.matchColor(lx-1, seedY, sr, sg, sb, tol, tolSq, metric)
		if !ok {
			break
		}
		lx--
	}
	rx := seedX
	for rx+1 < c.W {
		ok, _ := c.matchColor(rx+1, seedY, sr, sg, sb, tol, tolSq, metric)
		if !ok {
			break
		}
		rx++
	}
	for x := lx; x <= rx; x++ {
		_, m := c.matchColor(x, seedY, sr, sg, sb, tol, tolSq, metric)
		c.paintPixel(x, seedY, fillR, fillG, fillB, fillA, m)
	}
	filled := rx - lx + 1

	c.pushSpan(seedY+1, lx, rx, 1)
	c.pushSpan(seedY-1, lx, rx, -1)

	for {
		seg, ok := c.popSpan()
		if !ok {
			break
		}
		y := int(seg.Y)
		x1 := int(seg.X1)
		x2 := int(seg.X2)
		dy := int(seg.DY)

		x := x1
		// Check left overhang if x1 itself matches
		if ok0, m0 := c.matchColor(x, y, sr, sg, sb, tol, tolSq, metric); ok0 {
			c.paintPixel(x, y, fillR, fillG, fillB, fillA, m0)
			filled++
			lx = x
			for lx > 0 {
				okL, mL := c.matchColor(lx-1, y, sr, sg, sb, tol, tolSq, metric)
				if !okL {
					break
				}
				lx--
				c.paintPixel(lx, y, fillR, fillG, fillB, fillA, mL)
				filled++
			}
			if lx < x1 {
				c.pushSpan(y-dy, lx, x1-1, -dy)
			}
			rx = x
			for rx+1 < c.W {
				okR, mR := c.matchColor(rx+1, y, sr, sg, sb, tol, tolSq, metric)
				if !okR {
					break
				}
				rx++
				c.paintPixel(rx, y, fillR, fillG, fillB, fillA, mR)
				filled++
			}
			c.pushSpan(y+dy, lx, rx, dy)
			if rx > x2 {
				c.pushSpan(y-dy, x2+1, rx, -dy)
			}
			x = rx + 2
		}

		// Scan interior sub-spans within [x1..x2]
		for x <= x2 {
			for x <= x2 {
				okS, mS := c.matchColor(x, y, sr, sg, sb, tol, tolSq, metric)
				if okS {
					c.paintPixel(x, y, fillR, fillG, fillB, fillA, mS)
					filled++
					break
				}
				x++
			}
			if x > x2 {
				break
			}
			segL := x
			for x+1 < c.W {
				okR, mR := c.matchColor(x+1, y, sr, sg, sb, tol, tolSq, metric)
				if !okR {
					break
				}
				x++
				c.paintPixel(x, y, fillR, fillG, fillB, fillA, mR)
				filled++
			}
			segR := x
			c.pushSpan(y+dy, segL, segR, dy)
			if segR > x2 {
				c.pushSpan(y-dy, x2+1, segR, -dy)
			}
			x += 2
		}
	}

	return filled
}
