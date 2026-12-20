package main

// Compute H.264 Boundary Strength (bS in 0..4) for every 4x4 vertical & horizontal edge
func computeBoundaryStrengths(f *YUVFrame) {
	for mby := 0; mby < MBRows; mby++ {
		for mbx := 0; mbx < MBCols; mbx++ {
			mb := &f.MBs[mby*MBCols+mbx]
			for edge := 0; edge < 4; edge++ {
				for blk := 0; blk < 4; blk++ {
					// Vertical edge: between (edge-1, blk) and (edge, blk)
					if edge == 0 {
						if mbx == 0 {
							mb.BSEdgeV[0][blk] = 0
						} else {
							leftMB := &f.MBs[mby*MBCols+(mbx-1)]
							if mb.IsIntra || leftMB.IsIntra {
								mb.BSEdgeV[0][blk] = 4
							} else {
								curIdx := blk*4 + 0
								nbrIdx := blk*4 + 3
								curCoded := (mb.CBFMask & (1 << uint(curIdx))) != 0
								nbrCoded := (leftMB.CBFMask & (1 << uint(nbrIdx))) != 0
								if curCoded || nbrCoded {
									mb.BSEdgeV[0][blk] = 2
								} else if mb.RefIdx[curIdx] != leftMB.RefIdx[nbrIdx] ||
									iabs(int32(mb.MVx[curIdx])-int32(leftMB.MVx[nbrIdx])) >= 4 ||
									iabs(int32(mb.MVy[curIdx])-int32(leftMB.MVy[nbrIdx])) >= 4 {
									mb.BSEdgeV[0][blk] = 1
								} else {
									mb.BSEdgeV[0][blk] = 0
								}
							}
						}
					} else {
						if mb.IsIntra {
							mb.BSEdgeV[edge][blk] = 3
						} else {
							curIdx := blk*4 + edge
							nbrIdx := blk*4 + (edge - 1)
							curCoded := (mb.CBFMask & (1 << uint(curIdx))) != 0
							nbrCoded := (mb.CBFMask & (1 << uint(nbrIdx))) != 0
							if curCoded || nbrCoded {
								mb.BSEdgeV[edge][blk] = 2
							} else if mb.RefIdx[curIdx] != mb.RefIdx[nbrIdx] ||
								iabs(int32(mb.MVx[curIdx])-int32(mb.MVx[nbrIdx])) >= 4 ||
								iabs(int32(mb.MVy[curIdx])-int32(mb.MVy[nbrIdx])) >= 4 {
								mb.BSEdgeV[edge][blk] = 1
							} else {
								mb.BSEdgeV[edge][blk] = 0
							}
						}
					}

					// Horizontal edge: between (blk, edge-1) and (blk, edge)
					if edge == 0 {
						if mby == 0 {
							mb.BSEdgeH[0][blk] = 0
						} else {
							topMB := &f.MBs[(mby-1)*MBCols+mbx]
							if mb.IsIntra || topMB.IsIntra {
								mb.BSEdgeH[0][blk] = 4
							} else {
								curIdx := blk
								nbrIdx := 12 + blk
								curCoded := (mb.CBFMask & (1 << uint(curIdx))) != 0
								nbrCoded := (topMB.CBFMask & (1 << uint(nbrIdx))) != 0
								if curCoded || nbrCoded {
									mb.BSEdgeH[0][blk] = 2
								} else if mb.RefIdx[curIdx] != topMB.RefIdx[nbrIdx] ||
									iabs(int32(mb.MVx[curIdx])-int32(topMB.MVx[nbrIdx])) >= 4 ||
									iabs(int32(mb.MVy[curIdx])-int32(topMB.MVy[nbrIdx])) >= 4 {
									mb.BSEdgeH[0][blk] = 1
								} else {
									mb.BSEdgeH[0][blk] = 0
								}
							}
						}
					} else {
						if mb.IsIntra {
							mb.BSEdgeH[edge][blk] = 3
						} else {
							curIdx := edge*4 + blk
							nbrIdx := (edge-1)*4 + blk
							curCoded := (mb.CBFMask & (1 << uint(curIdx))) != 0
							nbrCoded := (mb.CBFMask & (1 << uint(nbrIdx))) != 0
							if curCoded || nbrCoded {
								mb.BSEdgeH[edge][blk] = 2
							} else if mb.RefIdx[curIdx] != mb.RefIdx[nbrIdx] ||
								iabs(int32(mb.MVx[curIdx])-int32(mb.MVx[nbrIdx])) >= 4 ||
								iabs(int32(mb.MVy[curIdx])-int32(mb.MVy[nbrIdx])) >= 4 {
								mb.BSEdgeH[edge][blk] = 1
							} else {
								mb.BSEdgeH[edge][blk] = 0
							}
						}
					}
				}
			}
		}
	}
}

func filterLumaSampleLine(
	plane []uint8,
	q0Idx int,
	step int,
	bS uint8,
	alpha, beta, tc0 int32,
) {
	p0 := int32(plane[q0Idx-step])
	p1 := int32(plane[q0Idx-2*step])
	p2 := int32(plane[q0Idx-3*step])
	q0 := int32(plane[q0Idx])
	q1 := int32(plane[q0Idx+step])
	q2 := int32(plane[q0Idx+2*step])

	if iabs(p0-q0) >= alpha || iabs(p1-p0) >= beta || iabs(q1-q0) >= beta {
		return
	}

	ap := iabs(p2-p0) < beta
	aq := iabs(q2-q0) < beta

	if bS == 4 {
		strongThresh := (alpha >> 2) + 2
		if ap && iabs(p0-q0) < strongThresh {
			p3 := int32(plane[q0Idx-4*step])
			plane[q0Idx-step] = uint8((p2 + 2*p1 + 2*p0 + 2*q0 + q1 + 4) >> 3)
			plane[q0Idx-2*step] = uint8((p2 + p1 + p0 + q0 + 2) >> 2)
			plane[q0Idx-3*step] = uint8((2*p3 + 3*p2 + p1 + p0 + q0 + 4) >> 3)
		} else {
			plane[q0Idx-step] = uint8((2*p1 + p0 + q1 + 2) >> 2)
		}

		if aq && iabs(p0-q0) < strongThresh {
			q3 := int32(plane[q0Idx+3*step])
			plane[q0Idx] = uint8((p1 + 2*p0 + 2*q0 + 2*q1 + q2 + 4) >> 3)
			plane[q0Idx+step] = uint8((p0 + q0 + q1 + q2 + 2) >> 2)
			plane[q0Idx+2*step] = uint8((p0 + q0 + q1 + 3*q2 + 2*q3 + 4) >> 3)
		} else {
			plane[q0Idx] = uint8((2*q1 + q0 + p1 + 2) >> 2)
		}
		return
	}

	// Normal deblocking (bS = 1, 2, 3)
	tc := tc0
	if ap {
		tc++
	}
	if aq {
		tc++
	}
	delta := clip3(-tc, tc, (((q0-p0)<<2)+(p1-q1)+4)>>3)
	plane[q0Idx-step] = uint8(clip3(0, 255, p0+delta))
	plane[q0Idx] = uint8(clip3(0, 255, q0-delta))

	if ap {
		dp1 := clip3(-tc0, tc0, (p2+((p0+q0+1)>>1)-2*p1)>>1)
		plane[q0Idx-2*step] = uint8(p1 + dp1)
	}
	if aq {
		dq1 := clip3(-tc0, tc0, (q2+((p0+q0+1)>>1)-2*q1)>>1)
		plane[q0Idx+step] = uint8(q1 + dq1)
	}
}

func filterChromaSampleLine(
	plane []uint8,
	q0Idx int,
	step int,
	bS uint8,
	alpha, beta, tc0 int32,
) {
	p0 := int32(plane[q0Idx-step])
	p1 := int32(plane[q0Idx-2*step])
	q0 := int32(plane[q0Idx])
	q1 := int32(plane[q0Idx+step])

	if iabs(p0-q0) >= alpha || iabs(p1-p0) >= beta || iabs(q1-q0) >= beta {
		return
	}

	if bS == 4 {
		plane[q0Idx-step] = uint8((2*p1 + p0 + q1 + 2) >> 2)
		plane[q0Idx] = uint8((2*q1 + q0 + p1 + 2) >> 2)
	} else {
		tc := tc0 + 1
		delta := clip3(-tc, tc, (((q0-p0)<<2)+(p1-q1)+4)>>3)
		plane[q0Idx-step] = uint8(clip3(0, 255, p0+delta))
		plane[q0Idx] = uint8(clip3(0, 255, q0-delta))
	}
}

func deblockFrame(f *YUVFrame, offsetA, offsetB int32) {
	computeBoundaryStrengths(f)

	for mby := 0; mby < MBRows; mby++ {
		for mbx := 0; mbx < MBCols; mbx++ {
			mb := &f.MBs[mby*MBCols+mbx]
			qpCur := int32(mb.QP)

			// 1. Vertical edges (left-to-right: edge = 0..3)
			for edge := 0; edge < 4; edge++ {
				if mbx == 0 && edge == 0 {
					continue
				}
				qpNbr := qpCur
				if edge == 0 {
					qpNbr = int32(f.MBs[mby*MBCols+(mbx-1)].QP)
				}
				qpAvg := (qpCur + qpNbr + 1) >> 1
				idxA := clip3(0, 51, qpAvg+offsetA)
				idxB := clip3(0, 51, qpAvg+offsetB)
				alpha := int32(h264AlphaLUT[idxA])
				beta := int32(h264BetaLUT[idxB])

				x := mbx*16 + edge*4
				for blk := 0; blk < 4; blk++ {
					bS := mb.BSEdgeV[edge][blk]
					if bS == 0 {
						continue
					}
					tc0 := int32(0)
					if bS < 4 {
						tc0 = int32(h264TC0LUT[idxA][bS-1])
					}
					y0 := mby*16 + blk*4
					for dy := 0; dy < 4; dy++ {
						filterLumaSampleLine(f.Y[:], (y0+dy)*FrameW+x, 1, bS, alpha, beta, tc0)
					}
					// Chroma vertical edges align with even luma edges (edge 0 and 2)
					if (edge & 1) == 0 {
						qpC := (int32(h264ChromaQPLUT[clip3(0, 51, qpCur)]) +
							int32(h264ChromaQPLUT[clip3(0, 51, qpNbr)]) + 1) >> 1
						cIdxA := clip3(0, 51, qpC+offsetA)
						cIdxB := clip3(0, 51, qpC+offsetB)
						cAlpha := int32(h264AlphaLUT[cIdxA])
						cBeta := int32(h264BetaLUT[cIdxB])
						cTc0 := int32(0)
						if bS < 4 {
							cTc0 = int32(h264TC0LUT[cIdxA][bS-1])
						}
						cx := x >> 1
						cy0 := (y0 >> 1)
						for dy := 0; dy < 2; dy++ {
							idx := (cy0+dy)*ChromaW + cx
							filterChromaSampleLine(f.Cb[:], idx, 1, bS, cAlpha, cBeta, cTc0)
							filterChromaSampleLine(f.Cr[:], idx, 1, bS, cAlpha, cBeta, cTc0)
						}
					}
				}
			}

			// 2. Horizontal edges (top-to-bottom: edge = 0..3)
			for edge := 0; edge < 4; edge++ {
				if mby == 0 && edge == 0 {
					continue
				}
				qpNbr := qpCur
				if edge == 0 {
					qpNbr = int32(f.MBs[(mby-1)*MBCols+mbx].QP)
				}
				qpAvg := (qpCur + qpNbr + 1) >> 1
				idxA := clip3(0, 51, qpAvg+offsetA)
				idxB := clip3(0, 51, qpAvg+offsetB)
				alpha := int32(h264AlphaLUT[idxA])
				beta := int32(h264BetaLUT[idxB])

				y := mby*16 + edge*4
				for blk := 0; blk < 4; blk++ {
					bS := mb.BSEdgeH[edge][blk]
					if bS == 0 {
						continue
					}
					tc0 := int32(0)
					if bS < 4 {
						tc0 = int32(h264TC0LUT[idxA][bS-1])
					}
					x0 := mbx*16 + blk*4
					for dx := 0; dx < 4; dx++ {
						filterLumaSampleLine(f.Y[:], y*FrameW+(x0+dx), FrameW, bS, alpha, beta, tc0)
					}
					if (edge & 1) == 0 {
						qpC := (int32(h264ChromaQPLUT[clip3(0, 51, qpCur)]) +
							int32(h264ChromaQPLUT[clip3(0, 51, qpNbr)]) + 1) >> 1
						cIdxA := clip3(0, 51, qpC+offsetA)
						cIdxB := clip3(0, 51, qpC+offsetB)
						cAlpha := int32(h264AlphaLUT[cIdxA])
						cBeta := int32(h264BetaLUT[cIdxB])
						cTc0 := int32(0)
						if bS < 4 {
							cTc0 = int32(h264TC0LUT[cIdxA][bS-1])
						}
						cy := y >> 1
						cx0 := x0 >> 1
						for dx := 0; dx < 2; dx++ {
							idx := cy*ChromaW + (cx0 + dx)
							filterChromaSampleLine(f.Cb[:], idx, ChromaW, bS, cAlpha, cBeta, cTc0)
							filterChromaSampleLine(f.Cr[:], idx, ChromaW, bS, cAlpha, cBeta, cTc0)
						}
					}
				}
			}
		}
	}
}
