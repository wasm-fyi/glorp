package main

const (
	GridW  = 128
	GridH  = 128
	Stride = GridW + 1 // 1-indexed [1..128]
	MatLen = (GridH + 1) * Stride
)

// Fenwick2D is a flat 2D Binary Indexed Tree supporting O(log W * log H) point updates & rect sums.
type Fenwick2D struct {
	Tree [MatLen]int64
}

func (f *Fenwick2D) Reset() {
	for i := 0; i < MatLen; i++ {
		f.Tree[i] = 0
	}
}

// BuildFromGrid constructs the 2D Fenwick tree in O(W * H) time.
func (f *Fenwick2D) BuildFromGrid(grid *[GridH][GridW]int64) {
	f.Reset()
	for y := 1; y <= GridH; y++ {
		rowOff := y * Stride
		for x := 1; x <= GridW; x++ {
			f.Tree[rowOff+x] = grid[y-1][x-1]
		}
	}
	for y := 1; y <= GridH; y++ {
		rowOff := y * Stride
		for x := 1; x <= GridW; x++ {
			nx := x + (x & -x)
			if nx <= GridW {
				f.Tree[rowOff+nx] += f.Tree[rowOff+x]
			}
		}
	}
	for y := 1; y <= GridH; y++ {
		ny := y + (y & -y)
		if ny <= GridH {
			srcOff := y * Stride
			dstOff := ny * Stride
			for x := 1; x <= GridW; x++ {
				f.Tree[dstOff+x] += f.Tree[srcOff+x]
			}
		}
	}
}

func (f *Fenwick2D) PointAdd(x0, y0 int, delta int64) {
	for y := y0 + 1; y <= GridH; y += y & -y {
		rowOff := y * Stride
		for x := x0 + 1; x <= GridW; x += x & -x {
			f.Tree[rowOff+x] += delta
		}
	}
}

func (f *Fenwick2D) PrefixSum(x0, y0 int) int64 {
	if x0 < 0 || y0 < 0 {
		return 0
	}
	var sum int64
	for y := y0 + 1; y > 0; y -= y & -y {
		rowOff := y * Stride
		for x := x0 + 1; x > 0; x -= x & -x {
			sum += f.Tree[rowOff+x]
		}
	}
	return sum
}

func (f *Fenwick2D) RectSum(x1, y1, x2, y2 int) int64 {
	return f.PrefixSum(x2, y2) - f.PrefixSum(x1-1, y2) - f.PrefixSum(x2, y1-1) + f.PrefixSum(x1-1, y1-1)
}

// RangeFenwick2D uses 4 flat 2D BITs to support 2D Imos rectangle range-add and range-sum.
type RangeFenwick2D struct {
	B00 Fenwick2D
	B10 Fenwick2D
	B01 Fenwick2D
	B11 Fenwick2D
}

func (rf *RangeFenwick2D) Reset() {
	rf.B00.Reset()
	rf.B10.Reset()
	rf.B01.Reset()
	rf.B11.Reset()
}

func (rf *RangeFenwick2D) imosCorner(x0, y0 int, delta int64) {
	if x0 >= GridW || y0 >= GridH {
		return
	}
	x := int64(x0)
	y := int64(y0)
	rf.B00.PointAdd(x0, y0, delta)
	rf.B10.PointAdd(x0, y0, delta*x)
	rf.B01.PointAdd(x0, y0, delta*y)
	rf.B11.PointAdd(x0, y0, delta*x*y)
}

func (rf *RangeFenwick2D) RangeAdd(x1, y1, x2, y2 int, delta int64) {
	rf.imosCorner(x1, y1, delta)
	rf.imosCorner(x2+1, y1, -delta)
	rf.imosCorner(x1, y2+1, -delta)
	rf.imosCorner(x2+1, y2+1, delta)
}

func (rf *RangeFenwick2D) PrefixSum(x0, y0 int) int64 {
	if x0 < 0 || y0 < 0 {
		return 0
	}
	x1 := int64(x0 + 1)
	y1 := int64(y0 + 1)
	s00 := rf.B00.PrefixSum(x0, y0)
	s10 := rf.B10.PrefixSum(x0, y0)
	s01 := rf.B01.PrefixSum(x0, y0)
	s11 := rf.B11.PrefixSum(x0, y0)
	return x1*y1*s00 - y1*s10 - x1*s01 + s11
}

func (rf *RangeFenwick2D) RectSum(x1, y1, x2, y2 int) int64 {
	return rf.PrefixSum(x2, y2) - rf.PrefixSum(x1-1, y2) - rf.PrefixSum(x2, y1-1) + rf.PrefixSum(x1-1, y1-1)
}
