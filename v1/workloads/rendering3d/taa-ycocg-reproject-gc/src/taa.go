package main

import "math"

func clampF(x, lo, hi float32) float32 {
	if x < lo {
		return lo
	}
	if x > hi {
		return hi
	}
	return x
}

func clampI(x, lo, hi int) int {
	if x < lo {
		return lo
	}
	if x > hi {
		return hi
	}
	return x
}

func rgbToYCoCg(c [3]float32) [3]float32 {
	y := 0.25*c[0] + 0.50*c[1] + 0.25*c[2]
	co := 0.50*c[0] - 0.50*c[2]
	cg := -0.25*c[0] + 0.50*c[1] - 0.25*c[2]
	return [3]float32{y, co, cg}
}

func yCoCgToRgb(c [3]float32) [3]float32 {
	tmp := c[0] - c[2]
	r := tmp + c[1]
	g := c[0] + c[2]
	b := tmp - c[1]
	return [3]float32{
		clampF(r, 0.0, 2.0),
		clampF(g, 0.0, 2.0),
		clampF(b, 0.0, 2.0),
	}
}

func findClosestVelocity(gb *FrameGBuf, x, y int) (float32, float32) {
	bestD := float32(1e12)
	bx, by := x, y
	for dy := -1; dy <= 1; dy++ {
		sy := clampI(y+dy, 0, ImgH-1)
		for dx := -1; dx <= 1; dx++ {
			sx := clampI(x+dx, 0, ImgW-1)
			d := gb.Depth[sy*ImgW+sx]
			if d < bestD {
				bestD = d
				bx, by = sx, sy
			}
		}
	}
	v := gb.Vel[by*ImgW+bx]
	return v[0], v[1]
}

func sampleBilinearHist(hist *[NumPixels][3]float32, u, v float32) [3]float32 {
	cu := clampF(u, 0.0, 0.9999)
	cv := clampF(v, 0.0, 0.9999)
	fx := cu*float32(ImgW) - 0.5
	fy := cv*float32(ImgH) - 0.5
	x0 := int(math.Floor(float64(fx)))
	y0 := int(math.Floor(float64(fy)))
	tx := fx - float32(x0)
	ty := fy - float32(y0)

	ix0 := clampI(x0, 0, ImgW-1)
	ix1 := clampI(x0+1, 0, ImgW-1)
	iy0 := clampI(y0, 0, ImgH-1)
	iy1 := clampI(y0+1, 0, ImgH-1)

	c00 := hist[iy0*ImgW+ix0]
	c10 := hist[iy0*ImgW+ix1]
	c01 := hist[iy1*ImgW+ix0]
	c11 := hist[iy1*ImgW+ix1]

	var out [3]float32
	for k := 0; k < 3; k++ {
		a := c00[k] + (c10[k]-c00[k])*tx
		b := c01[k] + (c11[k]-c01[k])*tx
		out[k] = a + (b-a)*ty
	}
	return out
}

// 5-tap optimized Catmull-Rom bicubic history fetch (Karis / Jimenez TAA)
func sampleHistoryCatmullRom(hist *[NumPixels][3]float32, u, v float32) [3]float32 {
	posX := u * float32(ImgW)
	posY := v * float32(ImgH)
	tcX := float32(math.Floor(float64(posX-0.5))) + 0.5
	tcY := float32(math.Floor(float64(posY-0.5))) + 0.5
	fX := posX - tcX
	fY := posY - tcY
	f2X := fX * fX
	f2Y := fY * fY
	f3X := f2X * fX
	f3Y := f2Y * fY

	w0X := f2X - 0.5*(f3X+fX)
	w1X := 1.5*f3X - 2.5*f2X + 1.0
	w3X := 0.5*(f3X-f2X)
	w2X := 1.0 - w0X - w1X - w3X

	w0Y := f2Y - 0.5*(f3Y+fY)
	w1Y := 1.5*f3Y - 2.5*f2Y + 1.0
	w3Y := 0.5*(f3Y-f2Y)
	w2Y := 1.0 - w0Y - w1Y - w3Y

	w12X := w1X + w2X
	w12Y := w1Y + w2Y
	off12X := w2X / (w12X + 1e-6)
	off12Y := w2Y / (w12Y + 1e-6)

	invW := float32(1.0) / float32(ImgW)
	invH := float32(1.0) / float32(ImgH)

	tc0X := (tcX - 1.0) * invW
	tc3X := (tcX + 2.0) * invW
	tc12X := (tcX + off12X) * invW

	tc0Y := (tcY - 1.0) * invH
	tc3Y := (tcY + 2.0) * invH
	tc12Y := (tcY + off12Y) * invH

	s0 := sampleBilinearHist(hist, tc12X, tc0Y)
	s1 := sampleBilinearHist(hist, tc0X, tc12Y)
	s2 := sampleBilinearHist(hist, tc12X, tc12Y)
	s3 := sampleBilinearHist(hist, tc3X, tc12Y)
	s4 := sampleBilinearHist(hist, tc12X, tc3Y)

	wt0 := w12X * w0Y
	wt1 := w0X * w12Y
	wt2 := w12X * w12Y
	wt3 := w3X * w12Y
	wt4 := w12X * w3Y
	wSum := wt0 + wt1 + wt2 + wt3 + wt4

	var out [3]float32
	for k := 0; k < 3; k++ {
		val := (s0[k]*wt0 + s1[k]*wt1 + s2[k]*wt2 + s3[k]*wt3 + s4[k]*wt4) / (wSum + 1e-6)
		out[k] = clampF(val, 0.0, 2.0)
	}
	return out
}

func clipToAABB(hist, center, ext [3]float32) ([3]float32, bool) {
	// Clip ray from center -> hist against AABB [center - ext, center + ext] in YCoCg space
	clipped := false
	maxT := float32(1.0)
	for k := 0; k < 3; k++ {
		d := hist[k] - center[k]
		if math.Abs(float64(d)) > 1e-6 {
			t := ext[k] / float32(math.Abs(float64(d)))
			if t < maxT {
				maxT = t
				clipped = true
			}
		}
	}
	if !clipped {
		return hist, false
	}
	return [3]float32{
		center[0] + (hist[0]-center[0])*maxT,
		center[1] + (hist[1]-center[1])*maxT,
		center[2] + (hist[2]-center[2])*maxT,
	}, true
}

func resolveTAAFrame(
	frame int,
	gb *FrameGBuf,
	history *[NumPixels][3]float32,
	resolved *[NumPixels][3]float32,
) (uint32, float32) {
	if frame == 0 {
		copy(resolved[:], gb.Color[:])
		copy(history[:], gb.Color[:])
		return 0, 0.0
	}

	var clippedCount uint32
	var clipDeltaSum float32

	for y := 0; y < ImgH; y++ {
		v := (float32(y) + 0.5) / float32(ImgH)
		for x := 0; x < ImgW; x++ {
			u := (float32(x) + 0.5) / float32(ImgW)
			idx := y*ImgW + x

			vx, vy := findClosestVelocity(gb, x, y)
			prevU := u - vx
			prevV := v - vy

			currRGB := gb.Color[idx]
			if prevU <= 0.0 || prevU >= 1.0 || prevV <= 0.0 || prevV >= 1.0 {
				resolved[idx] = currRGB
				continue
			}

			// 3x3 neighborhood YCoCg moments (m1, m2) for variance AABB
			var m1, m2 [3]float32
			for dy := -1; dy <= 1; dy++ {
				sy := clampI(y+dy, 0, ImgH-1)
				for dx := -1; dx <= 1; dx++ {
					sx := clampI(x+dx, 0, ImgW-1)
					yc := rgbToYCoCg(gb.Color[sy*ImgW+sx])
					for k := 0; k < 3; k++ {
						m1[k] += yc[k]
						m2[k] += yc[k] * yc[k]
					}
				}
			}

			var mean, sigma [3]float32
			const gamma = float32(1.15)
			for k := 0; k < 3; k++ {
				mean[k] = m1[k] / 9.0
				v2 := m2[k]/9.0 - mean[k]*mean[k]
				if v2 < 0.0 {
					v2 = 0.0
				}
				sigma[k] = gamma * float32(math.Sqrt(float64(v2)))
			}

			histRGB := sampleHistoryCatmullRom(history, prevU, prevV)
			histYCoCg := rgbToYCoCg(histRGB)
			clippedYCoCg, wasClipped := clipToAABB(histYCoCg, mean, sigma)
			if wasClipped {
				clippedCount++
				clipDeltaSum += float32(math.Abs(float64(histYCoCg[0] - clippedYCoCg[0])))
			}
			clippedRGB := yCoCgToRgb(clippedYCoCg)

			// Karis luminance-weighted temporal blend + velocity disocclusion boost
			speed := float32(math.Sqrt(float64(vx*vx + vy*vy))) * float32(ImgW)
			alpha := clampF(0.08+0.12*clampF(speed*0.25, 0.0, 1.0), 0.08, 0.25)

			lumC := 0.2126*currRGB[0] + 0.7152*currRGB[1] + 0.0722*currRGB[2]
			lumH := 0.2126*clippedRGB[0] + 0.7152*clippedRGB[1] + 0.0722*clippedRGB[2]
			wC := alpha / (1.0 + lumC)
			wH := (1.0 - alpha) / (1.0 + lumH)
			invW := 1.0 / (wC + wH + 1e-6)

			resolved[idx] = [3]float32{
				(currRGB[0]*wC + clippedRGB[0]*wH) * invW,
				(currRGB[1]*wC + clippedRGB[1]*wH) * invW,
				(currRGB[2]*wC + clippedRGB[2]*wH) * invW,
			}
		}
	}

	copy(history[:], resolved[:])
	return clippedCount, clipDeltaSum
}
