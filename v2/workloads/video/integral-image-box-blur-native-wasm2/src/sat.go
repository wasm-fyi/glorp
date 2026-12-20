package main

const (
	ImgW      = 128
	ImgH      = 128
	ImgPixels = ImgW * ImgH
	SatStride = ImgW + 1
	SatSize   = SatStride * (ImgH + 1)
)

type IntegralTables struct {
	sum32 [SatSize]uint32
	sq64  [SatSize]uint64
}

func (t *IntegralTables) Build(src []uint8, w, h int, withSquared bool) {
	stride := w + 1
	for i := 0; i < stride; i++ {
		t.sum32[i] = 0
		if withSquared {
			t.sq64[i] = 0
		}
	}

	for y := 0; y < h; y++ {
		rowSrc := y * w
		prevSat := y * stride
		currSat := (y + 1) * stride
		t.sum32[currSat] = 0
		var rowAcc uint32
		var rowSqAcc uint64
		if withSquared {
			t.sq64[currSat] = 0
		}
		for x := 0; x < w; x++ {
			v := uint32(src[rowSrc+x])
			rowAcc += v
			t.sum32[currSat+x+1] = t.sum32[prevSat+x+1] + rowAcc
			if withSquared {
				v64 := uint64(v)
				rowSqAcc += v64 * v64
				t.sq64[currSat+x+1] = t.sq64[prevSat+x+1] + rowSqAcc
			}
		}
	}
}

func clampCoord(v, lo, hi int) int {
	if v < lo {
		return lo
	}
	if v > hi {
		return hi
	}
	return v
}

func (t *IntegralTables) QueryRect(x0, y0, x1, y1, stride int) (uint32, uint32) {
	// Exclusive upper-right bounds (x1, y1) in [1..w], [1..h]
	area := uint32((x1 - x0) * (y1 - y0))
	s := t.sum32[y1*stride+x1] + t.sum32[y0*stride+x0] - t.sum32[y0*stride+x1] - t.sum32[y1*stride+x0]
	return s, area
}

func (t *IntegralTables) BoxBlur(src, dst []uint8, w, h, radius int) {
	t.Build(src, w, h, false)
	stride := w + 1
	for y := 0; y < h; y++ {
		y0 := clampCoord(y-radius, 0, h)
		y1 := clampCoord(y+radius+1, 0, h)
		for x := 0; x < w; x++ {
			x0 := clampCoord(x-radius, 0, w)
			x1 := clampCoord(x+radius+1, 0, w)
			sum, area := t.QueryRect(x0, y0, x1, y1, stride)
			dst[y*w+x] = uint8((sum + (area >> 1)) / area)
		}
	}
}

// Two-pass box blur approximates a triangular tent filter in O(1) per pixel.
func (t *IntegralTables) TentBlur(src, tmp, dst []uint8, w, h, radius int) {
	t.BoxBlur(src, tmp, w, h, radius)
	t.BoxBlur(tmp, dst, w, h, radius)
}

// Compute O(1)-per-pixel local variance E[X^2] - E[X]^2 scaled by 256 (Q8) using 32-bit and 64-bit SATs.
func (t *IntegralTables) LocalVarianceQ8(src []uint8, outVar []uint32, w, h, radius int) {
	t.Build(src, w, h, true)
	stride := w + 1
	for y := 0; y < h; y++ {
		y0 := clampCoord(y-radius, 0, h)
		y1 := clampCoord(y+radius+1, 0, h)
		for x := 0; x < w; x++ {
			x0 := clampCoord(x-radius, 0, w)
			x1 := clampCoord(x+radius+1, 0, w)
			area := uint64((x1 - x0) * (y1 - y0))
			s1 := uint64(t.sum32[y1*stride+x1] + t.sum32[y0*stride+x0] - t.sum32[y0*stride+x1] - t.sum32[y1*stride+x0])
			s2 := t.sq64[y1*stride+x1] + t.sq64[y0*stride+x0] - t.sq64[y0*stride+x1] - t.sq64[y1*stride+x0]
			// Var = (area * sum(x^2) - (sum(x))^2) / area^2
			num := area*s2 - s1*s1
			denom := area * area
			outVar[y*w+x] = uint32((num * 256) / denom)
		}
	}
}
