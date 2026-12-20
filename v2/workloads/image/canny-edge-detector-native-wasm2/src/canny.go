package main

const (
	ImgW = 128
	ImgH = 128
	ImgN = ImgW * ImgH

	DirHoriz = 0 // 0 deg (gradient along X -> compare left/right)
	DirDiag1 = 1 // 45 deg
	DirVert  = 2 // 90 deg (gradient along Y -> compare top/bottom)
	DirDiag2 = 3 // 135 deg
)

var gauss5x5 = [5][5]int32{
	{2, 4, 5, 4, 2},
	{4, 9, 12, 9, 4},
	{5, 12, 15, 12, 5},
	{4, 9, 12, 9, 4},
	{2, 4, 5, 4, 2},
}

type CannyWorkspace struct {
	src    [ImgN]uint8
	smooth [ImgN]uint8
	mag    [ImgN]int32
	dir    [ImgN]uint8
	nms    [ImgN]int32
	edges  [ImgN]uint8
	queue  [ImgN]int32
}

func clampCoord(v, limit int) int {
	if v < 0 {
		return 0
	}
	if v >= limit {
		return limit - 1
	}
	return v
}

func isqrt32(n int32) int32 {
	if n <= 0 {
		return 0
	}
	x := n
	y := (x + 1) >> 1
	for y < x {
		x = y
		y = (x + n/x) >> 1
	}
	return x
}

func quantizeDir(gx, gy int32) uint8 {
	ax := gx
	if ax < 0 {
		ax = -ax
	}
	ay := gy
	if ay < 0 {
		ay = -ay
	}
	if ax == 0 && ay == 0 {
		return DirHoriz
	}
	// tan(22.5 deg) ~= 414/1000, tan(67.5 deg) ~= 2414/1000
	if ay*1000 <= ax*414 {
		return DirHoriz
	}
	if ay*1000 >= ax*2414 {
		return DirVert
	}
	if (gx > 0 && gy > 0) || (gx < 0 && gy < 0) {
		return DirDiag1
	}
	return DirDiag2
}

func (ws *CannyWorkspace) Run(lowThresh, highThresh int32) uint32 {
	// Stage 1: 5x5 Gaussian smoothing (divisor = 159)
	for y := 0; y < ImgH; y++ {
		for x := 0; x < ImgW; x++ {
			var acc int32
			for ky := -2; ky <= 2; ky++ {
				sy := clampCoord(y+ky, ImgH)
				rowOff := sy * ImgW
				for kx := -2; kx <= 2; kx++ {
					sx := clampCoord(x+kx, ImgW)
					acc += int32(ws.src[rowOff+sx]) * gauss5x5[ky+2][kx+2]
				}
			}
			ws.smooth[y*ImgW+x] = uint8((acc + 79) / 159)
		}
	}

	// Stage 2: 3x3 Sobel gradient magnitude and 4-direction quantized orientation
	for y := 0; y < ImgH; y++ {
		ym := clampCoord(y-1, ImgH) * ImgW
		yc := y * ImgW
		yp := clampCoord(y+1, ImgH) * ImgW
		for x := 0; x < ImgW; x++ {
			xm := clampCoord(x-1, ImgW)
			xp := clampCoord(x+1, ImgW)

			tl := int32(ws.smooth[ym+xm])
			tc := int32(ws.smooth[ym+x])
			tr := int32(ws.smooth[ym+xp])
			ml := int32(ws.smooth[yc+xm])
			mr := int32(ws.smooth[yc+xp])
			bl := int32(ws.smooth[yp+xm])
			bc := int32(ws.smooth[yp+x])
			br := int32(ws.smooth[yp+xp])

			gx := (tr + 2*mr + br) - (tl + 2*ml + bl)
			gy := (bl + 2*bc + br) - (tl + 2*tc + tr)

			idx := yc + x
			ws.mag[idx] = isqrt32(gx*gx + gy*gy)
			ws.dir[idx] = quantizeDir(gx, gy)
		}
	}

	// Stage 3: 4-direction Non-Maximum Suppression (NMS)
	for i := 0; i < ImgN; i++ {
		ws.nms[i] = 0
		ws.edges[i] = 0
	}
	for y := 1; y < ImgH-1; y++ {
		row := y * ImgW
		for x := 1; x < ImgW-1; x++ {
			idx := row + x
			m := ws.mag[idx]
			if m == 0 {
				continue
			}
			var n1, n2 int32
			switch ws.dir[idx] {
			case DirHoriz:
				n1 = ws.mag[idx-1]
				n2 = ws.mag[idx+1]
			case DirDiag1:
				n1 = ws.mag[idx-ImgW-1]
				n2 = ws.mag[idx+ImgW+1]
			case DirVert:
				n1 = ws.mag[idx-ImgW]
				n2 = ws.mag[idx+ImgW]
			default:
				n1 = ws.mag[idx-ImgW+1]
				n2 = ws.mag[idx+ImgW-1]
			}
			if m >= n1 && m >= n2 {
				ws.nms[idx] = m
			}
		}
	}

	// Stage 4: Double threshold & BFS hysteresis edge linking
	qHead := 0
	qTail := 0
	for y := 1; y < ImgH-1; y++ {
		row := y * ImgW
		for x := 1; x < ImgW-1; x++ {
			idx := row + x
			m := ws.nms[idx]
			if m >= highThresh {
				ws.edges[idx] = 255 // Strong edge
				ws.queue[qTail] = int32(idx)
				qTail++
			} else if m >= lowThresh {
				ws.edges[idx] = 128 // Weak candidate
			}
		}
	}

	for qHead < qTail {
		cur := int(ws.queue[qHead])
		qHead++
		cx := cur % ImgW
		cy := cur / ImgW
		for dy := -1; dy <= 1; dy++ {
			ny := cy + dy
			if ny <= 0 || ny >= ImgH-1 {
				continue
			}
			for dx := -1; dx <= 1; dx++ {
				if dx == 0 && dy == 0 {
					continue
				}
				nx := cx + dx
				if nx <= 0 || nx >= ImgW-1 {
					continue
				}
				nidx := ny*ImgW + nx
				if ws.edges[nidx] == 128 {
					ws.edges[nidx] = 255
					ws.queue[qTail] = int32(nidx)
					qTail++
				}
			}
		}
	}

	// Clear remaining unlinked weak edges and count final strong edge pixels
	var edgeCount uint32
	for i := 0; i < ImgN; i++ {
		if ws.edges[i] == 255 {
			edgeCount++
		} else {
			ws.edges[i] = 0
		}
	}
	return edgeCount
}
