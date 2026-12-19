package main

import "sort"

type Heuristic uint8

const (
	BestShortSideFit Heuristic = iota
	BestLongSideFit
	BestAreaFit
	BottomLeftRule
	ContactPointRule
)

type Rect struct {
	X       int32
	Y       int32
	W       int32
	H       int32
	ID      int32
	Rotated bool
}

type SpriteSpec struct {
	ID int32
	W  int32
	H  int32
}

type MaxRectsBin struct {
	Width       int32
	Height      int32
	Padding     int32
	AllowRotate bool
	FreeRects   []Rect
	UsedRects   []Rect
	UsedArea    int64
}

func NewMaxRectsBin(freeCap, usedCap int) *MaxRectsBin {
	return &MaxRectsBin{
		FreeRects: make([]Rect, 0, freeCap),
		UsedRects: make([]Rect, 0, usedCap),
	}
}

func (b *MaxRectsBin) Reset(w, h, pad int32, allowRotate bool) {
	b.Width = w
	b.Height = h
	b.Padding = pad
	b.AllowRotate = allowRotate
	b.FreeRects = b.FreeRects[:0]
	b.UsedRects = b.UsedRects[:0]
	b.UsedArea = 0
	b.FreeRects = append(b.FreeRects, Rect{X: 0, Y: 0, W: w, H: h})
}

func abs32(v int32) int32 {
	if v < 0 {
		return -v
	}
	return v
}

func min32(a, b int32) int32 {
	if a < b {
		return a
	}
	return b
}

func max32(a, b int32) int32 {
	if a > b {
		return a
	}
	return b
}

func isContainedIn(a, b Rect) bool {
	return a.X >= b.X && a.Y >= b.Y &&
		a.X+a.W <= b.X+b.W && a.Y+a.H <= b.Y+b.H
}

func commonIntervalLength(i1Start, i1End, i2Start, i2End int32) int32 {
	if i1End < i2Start || i2End < i1Start {
		return 0
	}
	return min32(i1End, i2End) - max32(i1Start, i2Start)
}

func (b *MaxRectsBin) contactPointScore(x, y, w, h int32) int32 {
	var score int32
	if x == 0 || x+w == b.Width {
		score += h
	}
	if y == 0 || y+h == b.Height {
		score += w
	}
	for i := 0; i < len(b.UsedRects); i++ {
		u := b.UsedRects[i]
		if u.X == x+w || u.X+u.W == x {
			score += commonIntervalLength(u.Y, u.Y+u.H, y, y+h)
		}
		if u.Y == y+h || u.Y+u.H == y {
			score += commonIntervalLength(u.X, u.X+u.W, x, x+w)
		}
	}
	return score
}

func (b *MaxRectsBin) scoreRect(w, h int32, method Heuristic) (Rect, int32, int32, bool) {
	const inf int32 = 0x7fffffff
	bestNode := Rect{}
	bestScore1 := inf
	bestScore2 := inf
	found := false

	pw := w + b.Padding
	ph := h + b.Padding

	for i := 0; i < len(b.FreeRects); i++ {
		fr := b.FreeRects[i]

		// Try upright orientation
		if fr.W >= pw && fr.H >= ph {
			s1, s2 := b.evalFit(fr, pw, ph, method)
			if s1 < bestScore1 || (s1 == bestScore1 && s2 < bestScore2) {
				bestNode = Rect{X: fr.X, Y: fr.Y, W: pw, H: ph, Rotated: false}
				bestScore1 = s1
				bestScore2 = s2
				found = true
			}
		}

		// Try 90-degree rotated orientation
		if b.AllowRotate && pw != ph && fr.W >= ph && fr.H >= pw {
			s1, s2 := b.evalFit(fr, ph, pw, method)
			if s1 < bestScore1 || (s1 == bestScore1 && s2 < bestScore2) {
				bestNode = Rect{X: fr.X, Y: fr.Y, W: ph, H: pw, Rotated: true}
				bestScore1 = s1
				bestScore2 = s2
				found = true
			}
		}
	}

	return bestNode, bestScore1, bestScore2, found
}

func (b *MaxRectsBin) evalFit(fr Rect, w, h int32, method Heuristic) (int32, int32) {
	switch method {
	case BestShortSideFit:
		leftoverH := abs32(fr.W - w)
		leftoverV := abs32(fr.H - h)
		return min32(leftoverH, leftoverV), max32(leftoverH, leftoverV)
	case BestLongSideFit:
		leftoverH := abs32(fr.W - w)
		leftoverV := abs32(fr.H - h)
		return max32(leftoverH, leftoverV), min32(leftoverH, leftoverV)
	case BestAreaFit:
		areaFit := fr.W*fr.H - w*h
		shortSide := min32(abs32(fr.W-w), abs32(fr.H-h))
		return areaFit, shortSide
	case BottomLeftRule:
		return fr.Y + h, fr.X
	case ContactPointRule:
		return -b.contactPointScore(fr.X, fr.Y, w, h), 0
	}
	return 0, 0
}

func (b *MaxRectsBin) splitFreeNode(freeNode, usedNode Rect) bool {
	if usedNode.X >= freeNode.X+freeNode.W || usedNode.X+usedNode.W <= freeNode.X ||
		usedNode.Y >= freeNode.Y+freeNode.H || usedNode.Y+usedNode.H <= freeNode.Y {
		return false
	}

	if usedNode.X < freeNode.X+freeNode.W && usedNode.X+usedNode.W > freeNode.X {
		// New node above usedNode
		if usedNode.Y > freeNode.Y && usedNode.Y < freeNode.Y+freeNode.H {
			n := freeNode
			n.H = usedNode.Y - n.Y
			b.FreeRects = append(b.FreeRects, n)
		}
		// New node below usedNode
		if usedNode.Y+usedNode.H < freeNode.Y+freeNode.H {
			n := freeNode
			n.Y = usedNode.Y + usedNode.H
			n.H = freeNode.Y + freeNode.H - (usedNode.Y + usedNode.H)
			b.FreeRects = append(b.FreeRects, n)
		}
	}

	if usedNode.Y < freeNode.Y+freeNode.H && usedNode.Y+usedNode.H > freeNode.Y {
		// New node left of usedNode
		if usedNode.X > freeNode.X && usedNode.X < freeNode.X+freeNode.W {
			n := freeNode
			n.W = usedNode.X - n.X
			b.FreeRects = append(b.FreeRects, n)
		}
		// New node right of usedNode
		if usedNode.X+usedNode.W < freeNode.X+freeNode.W {
			n := freeNode
			n.X = usedNode.X + usedNode.W
			n.W = freeNode.X + freeNode.W - (usedNode.X + usedNode.W)
			b.FreeRects = append(b.FreeRects, n)
		}
	}

	return true
}

func (b *MaxRectsBin) pruneFreeList() {
	n := len(b.FreeRects)
	for i := 0; i < n; i++ {
		for j := i + 1; j < n; j++ {
			if isContainedIn(b.FreeRects[i], b.FreeRects[j]) {
				b.FreeRects[i] = b.FreeRects[n-1]
				n--
				i--
				break
			}
			if isContainedIn(b.FreeRects[j], b.FreeRects[i]) {
				b.FreeRects[j] = b.FreeRects[n-1]
				n--
				j--
			}
		}
	}
	b.FreeRects = b.FreeRects[:n]
}

func (b *MaxRectsBin) placeRect(node Rect) {
	numToProcess := len(b.FreeRects)
	for i := 0; i < numToProcess; i++ {
		if b.splitFreeNode(b.FreeRects[i], node) {
			b.FreeRects[i] = b.FreeRects[numToProcess-1]
			b.FreeRects[numToProcess-1] = b.FreeRects[len(b.FreeRects)-1]
			b.FreeRects = b.FreeRects[:len(b.FreeRects)-1]
			numToProcess--
			i--
		}
	}
	b.pruneFreeList()
	b.UsedRects = append(b.UsedRects, node)
	b.UsedArea += int64(node.W) * int64(node.H)
}

func (b *MaxRectsBin) Insert(w, h, id int32, method Heuristic) (Rect, bool) {
	node, _, _, ok := b.scoreRect(w, h, method)
	if !ok {
		return Rect{}, false
	}
	node.ID = id
	b.placeRect(node)
	return node, true
}

func (b *MaxRectsBin) InsertBatchGlobal(items []SpriteSpec, remaining []SpriteSpec, method Heuristic) int {
	rem := remaining[:0]
	rem = append(rem, items...)

	placed := 0
	for len(rem) > 0 {
		bestIdx := -1
		bestNode := Rect{}
		bestS1 := int32(0x7fffffff)
		bestS2 := int32(0x7fffffff)

		for i := 0; i < len(rem); i++ {
			node, s1, s2, ok := b.scoreRect(rem[i].W, rem[i].H, method)
			if !ok {
				continue
			}
			if s1 < bestS1 || (s1 == bestS1 && s2 < bestS2) {
				bestS1 = s1
				bestS2 = s2
				bestNode = node
				bestNode.ID = rem[i].ID
				bestIdx = i
			}
		}

		if bestIdx < 0 {
			break
		}
		b.placeRect(bestNode)
		placed++
		rem[bestIdx] = rem[len(rem)-1]
		rem = rem[:len(rem)-1]
	}
	return placed
}

type bySpriteArea []SpriteSpec

func (s bySpriteArea) Len() int { return len(s) }
func (s bySpriteArea) Swap(i, j int) {
	s[i], s[j] = s[j], s[i]
}
func (s bySpriteArea) Less(i, j int) bool {
	ai := s[i].W * s[i].H
	aj := s[j].W * s[j].H
	if ai != aj {
		return ai > aj
	}
	li := max32(s[i].W, s[i].H)
	lj := max32(s[j].W, s[j].H)
	if li != lj {
		return li > lj
	}
	return s[i].ID < s[j].ID
}

func (b *MaxRectsBin) InsertSorted(items []SpriteSpec, scratch []SpriteSpec, method Heuristic) int {
	sorted := scratch[:0]
	sorted = append(sorted, items...)
	sort.Sort(bySpriteArea(sorted))

	placed := 0
	for i := 0; i < len(sorted); i++ {
		if _, ok := b.Insert(sorted[i].W, sorted[i].H, sorted[i].ID, method); ok {
			placed++
		}
	}
	return placed
}

func (b *MaxRectsBin) VerifyNoOverlaps() bool {
	n := len(b.UsedRects)
	for i := 0; i < n; i++ {
		a := b.UsedRects[i]
		if a.X < 0 || a.Y < 0 || a.X+a.W > b.Width || a.Y+a.H > b.Height {
			return false
		}
		for j := i + 1; j < n; j++ {
			c := b.UsedRects[j]
			if a.X < c.X+c.W && a.X+a.W > c.X && a.Y < c.Y+c.H && a.Y+a.H > c.Y {
				return false
			}
		}
	}
	return true
}
