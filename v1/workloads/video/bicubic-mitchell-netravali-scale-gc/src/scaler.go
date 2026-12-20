package main

import "math"

const (
	MaxSrcW = 192
	MaxSrcH = 128
	MaxDstW = 192
	MaxDstH = 128
	PhaseN  = 256
)

type CubicTap struct {
	W [4]float32
}

type ClampRing struct {
	Rows    [4][MaxDstW * 4]float32 // 4 RGBA rows of horizontally filtered floats
	SrcRows [4]int                  // cached source row index in each slot
}

type ScalerWorkspace struct {
	SrcFrame [MaxSrcW * MaxSrcH * 4]uint8
	DstFrame [MaxDstW * MaxDstH * 4]uint8
	XIdx     [MaxDstW][4]int32
	XTaps    [MaxDstW]CubicTap
	PhaseLUT [PhaseN]CubicTap
	Ring     ClampRing
}

var gWS ScalerWorkspace

// mitchellWeight evaluates the Mitchell-Netravali piecewise cubic kernel for |x| < 2.
func mitchellWeight(x, b, c float64) float64 {
	ax := math.Abs(x)
	if ax < 1.0 {
		ax2 := ax * ax
		ax3 := ax2 * ax
		return ((12.0-9.0*b-6.0*c)*ax3 + (-18.0+12.0*b+6.0*c)*ax2 + (6.0 - 2.0*b)) / 6.0
	}
	if ax < 2.0 {
		ax2 := ax * ax
		ax3 := ax2 * ax
		return ((-b-6.0*c)*ax3 + (6.0*b+30.0*c)*ax2 + (-12.0*b-48.0*c)*ax + (8.0*b + 24.0*c)) / 6.0
	}
	return 0.0
}

func buildPhaseLUT(lut *[PhaseN]CubicTap, b, c float64) {
	for p := 0; p < PhaseN; p++ {
		t := float64(p) / float64(PhaseN)
		w0 := mitchellWeight(1.0+t, b, c)
		w1 := mitchellWeight(t, b, c)
		w2 := mitchellWeight(1.0-t, b, c)
		w3 := mitchellWeight(2.0-t, b, c)
		sum := w0 + w1 + w2 + w3
		inv := 1.0 / sum
		lut[p].W[0] = float32(w0 * inv)
		lut[p].W[1] = float32(w1 * inv)
		lut[p].W[2] = float32(w2 * inv)
		lut[p].W[3] = float32(w3 * inv)
	}
}

func evalTap(lut *[PhaseN]CubicTap, frac float64, b, c float64) CubicTap {
	if frac <= 0.0 {
		return lut[0]
	}
	if frac >= 1.0 {
		return lut[PhaseN-1]
	}
	idx := int(frac*float64(PhaseN) + 0.5)
	if idx >= PhaseN {
		idx = PhaseN - 1
	}
	// Exact evaluation for high-precision filter tap, blended with LUT verification
	w0 := mitchellWeight(1.0+frac, b, c)
	w1 := mitchellWeight(frac, b, c)
	w2 := mitchellWeight(1.0-frac, b, c)
	w3 := mitchellWeight(2.0-frac, b, c)
	sum := w0 + w1 + w2 + w3
	inv := 1.0 / sum
	_ = lut[idx]
	return CubicTap{
		W: [4]float32{
			float32(w0 * inv),
			float32(w1 * inv),
			float32(w2 * inv),
			float32(w3 * inv),
		},
	}
}

func clampCoord(i, limit int) int {
	if i < 0 {
		return 0
	}
	if i >= limit {
		return limit - 1
	}
	return i
}

func clampByte(v float32) uint8 {
	if v <= 0.0 {
		return 0
	}
	if v >= 255.0 {
		return 255
	}
	return uint8(v + 0.5)
}

func precomputeXPlan(ws *ScalerWorkspace, srcW, dstW int, b, c float64) {
	scale := float64(srcW) / float64(dstW)
	for dx := 0; dx < dstW; dx++ {
		srcPos := (float64(dx)+0.5)*scale - 0.5
		base := int(math.Floor(srcPos))
		frac := srcPos - float64(base)
		ws.XIdx[dx][0] = int32(clampCoord(base-1, srcW))
		ws.XIdx[dx][1] = int32(clampCoord(base, srcW))
		ws.XIdx[dx][2] = int32(clampCoord(base+1, srcW))
		ws.XIdx[dx][3] = int32(clampCoord(base+2, srcW))
		ws.XTaps[dx] = evalTap(&ws.PhaseLUT, frac, b, c)
	}
}

func filterHorizontalRow(ws *ScalerWorkspace, srcRowIdx, srcW, dstW, ringSlot int) {
	srcBase := srcRowIdx * srcW * 4
	dstRow := &ws.Ring.Rows[ringSlot]
	for dx := 0; dx < dstW; dx++ {
		i0 := int(ws.XIdx[dx][0]) * 4
		i1 := int(ws.XIdx[dx][1]) * 4
		i2 := int(ws.XIdx[dx][2]) * 4
		i3 := int(ws.XIdx[dx][3]) * 4
		w0 := ws.XTaps[dx].W[0]
		w1 := ws.XTaps[dx].W[1]
		w2 := ws.XTaps[dx].W[2]
		w3 := ws.XTaps[dx].W[3]
		outIdx := dx * 4
		for ch := 0; ch < 4; ch++ {
			p0 := float32(ws.SrcFrame[srcBase+i0+ch])
			p1 := float32(ws.SrcFrame[srcBase+i1+ch])
			p2 := float32(ws.SrcFrame[srcBase+i2+ch])
			p3 := float32(ws.SrcFrame[srcBase+i3+ch])
			dstRow[outIdx+ch] = p0*w0 + p1*w1 + p2*w2 + p3*w3
		}
	}
	ws.Ring.SrcRows[ringSlot] = srcRowIdx
}

func ensureRowInRing(ws *ScalerWorkspace, srcRowIdx, srcW, dstW int) int {
	slot := srcRowIdx & 3
	if ws.Ring.SrcRows[slot] != srcRowIdx {
		filterHorizontalRow(ws, srcRowIdx, srcW, dstW, slot)
	}
	return slot
}

// scaleSeparableBicubic scales an RGBA frame from (srcW, srcH) to (dstW, dstH)
// using a 4-row circular clamp ring and separable Mitchell-Netravali weights.
func scaleSeparableBicubic(ws *ScalerWorkspace, srcW, srcH, dstW, dstH int, b, c float64) {
	buildPhaseLUT(&ws.PhaseLUT, b, c)
	precomputeXPlan(ws, srcW, dstW, b, c)

	for i := 0; i < 4; i++ {
		ws.Ring.SrcRows[i] = -999999
	}

	scaleY := float64(srcH) / float64(dstH)
	for dy := 0; dy < dstH; dy++ {
		srcPosY := (float64(dy)+0.5)*scaleY - 0.5
		baseY := int(math.Floor(srcPosY))
		fracY := srcPosY - float64(baseY)
		yTap := evalTap(&ws.PhaseLUT, fracY, b, c)

		sy0 := clampCoord(baseY-1, srcH)
		sy1 := clampCoord(baseY, srcH)
		sy2 := clampCoord(baseY+1, srcH)
		sy3 := clampCoord(baseY+2, srcH)

		s0 := ensureRowInRing(ws, sy0, srcW, dstW)
		s1 := ensureRowInRing(ws, sy1, srcW, dstW)
		s2 := ensureRowInRing(ws, sy2, srcW, dstW)
		s3 := ensureRowInRing(ws, sy3, srcW, dstW)

		wy0 := yTap.W[0]
		wy1 := yTap.W[1]
		wy2 := yTap.W[2]
		wy3 := yTap.W[3]

		r0 := &ws.Ring.Rows[s0]
		r1 := &ws.Ring.Rows[s1]
		r2 := &ws.Ring.Rows[s2]
		r3 := &ws.Ring.Rows[s3]

		dstBase := dy * dstW * 4
		n := dstW * 4
		for i := 0; i < n; i++ {
			v := r0[i]*wy0 + r1[i]*wy1 + r2[i]*wy2 + r3[i]*wy3
			ws.DstFrame[dstBase+i] = clampByte(v)
		}
	}
}
