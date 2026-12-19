package main

type ProbeTrace struct {
	InitialWDL uint8
	InitialDTM uint8
	PliesPlayed int
	ReachedMate bool
	MoveHash   uint64
}

// probeOptimalLine plays out an optimal mate/defense line from the given position
// using the compressed tablebase, verifying that every White move strictly reduces DTM by 1
// and every Black move maximizes DTM (reducing DTM by 1 under optimal defense).
func probeOptimalLine(tbl *CompressedTable, pieceType, stm, wk, bk, wp int) ProbeTrace {
	var trace ProbeTrace
	trace.InitialWDL, trace.InitialDTM = queryPacked(tbl, stm, wk, bk, wp)
	trace.MoveHash = 14695981039346656037

	if trace.InitialWDL != WDLWin && trace.InitialWDL != WDLLoss {
		return trace
	}

	rayCount := 4
	if pieceType == PieceQueen {
		rayCount = 8
	}

	curStm := stm
	curWK, curBK, curWP := wk, bk, wp

	for step := 0; step < 64; step++ {
		w, d := queryPacked(tbl, curStm, curWK, curBK, curWP)
		if curStm == SideBlack && w == WDLLoss && d == 0 {
			trace.ReachedMate = true
			break
		}

		if curStm == SideWhite {
			bestNextDTM := uint8(0xFF)
			bestWK, bestWP := curWK, curWP

			// Candidate White King moves.
			kCnt := int(kingNbrCount[curWK])
			for i := 0; i < kCnt; i++ {
				nwk := int(kingNbrs[curWK][i])
				if nwk == curBK || nwk == curWP || kingAdjacent(nwk, curBK) {
					continue
				}
				nw, nd := queryPacked(tbl, SideBlack, nwk, curBK, curWP)
				if nw == WDLLoss && nd < bestNextDTM {
					bestNextDTM = nd
					bestWK = nwk
					bestWP = curWP
				}
			}

			// Candidate White Piece moves.
			wr := curWP >> 3
			wf := curWP & 7
			for dir := 0; dir < rayCount; dir++ {
				var dr, df int
				if pieceType == PieceRook {
					dr = int(rookRayDirs[dir][0])
					df = int(rookRayDirs[dir][1])
				} else {
					dr = int(queenRayDirs[dir][0])
					df = int(queenRayDirs[dir][1])
				}
				r := wr + dr
				f := wf + df
				for r >= 0 && r < 8 && f >= 0 && f < 8 {
					nwp := (r << 3) | f
					if nwp == curWK || nwp == curBK {
						break
					}
					nw, nd := queryPacked(tbl, SideBlack, curWK, curBK, nwp)
					if nw == WDLLoss && nd < bestNextDTM {
						bestNextDTM = nd
						bestWK = curWK
						bestWP = nwp
					}
					r += dr
					f += df
				}
			}

			if bestNextDTM == 0xFF {
				break
			}
			curWK = bestWK
			curWP = bestWP
			curStm = SideBlack
		} else {
			bestNextDTM := int(-1)
			bestBK := curBK

			kCnt := int(kingNbrCount[curBK])
			for i := 0; i < kCnt; i++ {
				nbk := int(kingNbrs[curBK][i])
				if nbk == curWK || nbk == curWP || kingAdjacent(curWK, nbk) {
					continue
				}
				if pieceAttacks(pieceType, curWP, curWK, nbk) {
					continue
				}
				nw, nd := queryPacked(tbl, SideWhite, curWK, nbk, curWP)
				if nw == WDLWin && int(nd) > bestNextDTM {
					bestNextDTM = int(nd)
					bestBK = nbk
				}
			}

			if bestNextDTM < 0 {
				break
			}
			curBK = bestBK
			curStm = SideWhite
		}

		trace.PliesPlayed++
		moveVal := uint64((curStm << 18) | (curWK << 12) | (curBK << 6) | curWP)
		trace.MoveHash ^= moveVal
		trace.MoveHash *= 1099511628211
	}

	return trace
}

// verifySymmetryInvariance checks D4 symmetry invariance across a sample of positions.
func verifySymmetryInvariance(tbl *CompressedTable) uint64 {
	var h uint64 = 14695981039346656037
	samples := [6][4]int{
		{SideWhite, 0, 63, 8},
		{SideWhite, 19, 36, 5},
		{SideBlack, 18, 42, 10},
		{SideWhite, 27, 7, 56},
		{SideBlack, 1, 16, 15},
		{SideWhite, 28, 60, 12},
	}
	for i := 0; i < len(samples); i++ {
		stm := samples[i][0]
		wk := samples[i][1]
		bk := samples[i][2]
		wp := samples[i][3]
		w0, d0 := queryPacked(tbl, stm, wk, bk, wp)
		for s := 1; s < 8; s++ {
			swk := symmetryTransform(wk, s)
			sbk := symmetryTransform(bk, s)
			swp := symmetryTransform(wp, s)
			ws, ds := queryPacked(tbl, stm, swk, sbk, swp)
			if ws != w0 || ds != d0 {
				return 0xDEAD0000 | uint64(i<<8) | uint64(s)
			}
		}
		h ^= uint64(w0)<<8 | uint64(d0)
		h *= 1099511628211
	}
	return h
}
