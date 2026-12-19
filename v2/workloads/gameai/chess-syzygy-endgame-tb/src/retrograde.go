package main

const (
	WDLUnknown uint8 = 0 // Undecided during BFS; becomes Draw after BFS finishes
	WDLWin     uint8 = 1 // White to move wins (odd DTM)
	WDLLoss    uint8 = 2 // Black to move loses (even DTM)
	WDLInvalid uint8 = 3 // Illegal position
)

type RetroStats struct {
	ValidStates   uint32
	WhiteWinCount uint32
	BlackLossCount uint32
	DrawCount     uint32
	Checkmates    uint32
	Stalemates    uint32
	MaxDTM        uint8
	LongestIdx    uint32
}

var (
	gWDL      [NumStates]uint8
	gDTM      [NumStates]uint8
	gChildren [NumStates]uint8
	gQueue    [NumStates]uint32
)

func buildRetrogradeTable(pieceType int) RetroStats {
	// Reset arrays using bulk memory clear loops.
	for i := 0; i < NumStates; i++ {
		gWDL[i] = WDLUnknown
		gDTM[i] = 0xFF
		gChildren[i] = 0
	}

	var stats RetroStats
	var qHead, qTail uint32

	// Phase 1: Classify all 524,288 states, identify checkmates/stalemates/invalid states.
	for wk := 0; wk < 64; wk++ {
		for bk := 0; bk < 64; bk++ {
			if wk == bk || kingAdjacent(wk, bk) {
				for wp := 0; wp < 64; wp++ {
					gWDL[encodeState(SideWhite, wk, bk, wp)] = WDLInvalid
					gWDL[encodeState(SideBlack, wk, bk, wp)] = WDLInvalid
				}
				continue
			}
			for wp := 0; wp < 64; wp++ {
				if wp == wk || wp == bk {
					gWDL[encodeState(SideWhite, wk, bk, wp)] = WDLInvalid
					gWDL[encodeState(SideBlack, wk, bk, wp)] = WDLInvalid
					continue
				}

				inCheck := pieceAttacks(pieceType, wp, wk, bk)
				wIdx := encodeState(SideWhite, wk, bk, wp)
				bIdx := encodeState(SideBlack, wk, bk, wp)

				if inCheck {
					// White cannot be to move with Black King already in check.
					gWDL[wIdx] = WDLInvalid
				} else {
					stats.ValidStates++
				}

				stats.ValidStates++
				legalB := countBlackLegalMoves(pieceType, wk, bk, wp)
				if legalB == 0 {
					if inCheck {
						// Checkmate: Black loses in 0 plies.
						gWDL[bIdx] = WDLLoss
						gDTM[bIdx] = 0
						gQueue[qTail] = bIdx
						qTail++
						stats.Checkmates++
						stats.BlackLossCount++
					} else {
						// Stalemate: Draw (leave WDLUnknown -> Draw, children=0 so never decremented to 0).
						stats.Stalemates++
					}
				} else {
					gChildren[bIdx] = uint8(legalB)
				}
			}
		}
	}

	rayCount := 4
	if pieceType == PieceQueen {
		rayCount = 8
	}

	// Phase 2: Backward retrograde BFS.
	for qHead < qTail {
		curIdx := gQueue[qHead]
		qHead++

		stm, wk, bk, wp := decodeState(curIdx)
		curDTM := gDTM[curIdx]
		nextDTM := curDTM + 1

		if stm == SideBlack {
			// Cur is Black-to-move Lost in curDTM plies.
			// Predecessors are White-to-move states that can move to (wk, bk, wp).

			// 1. White King unmoves: pwk -> wk (with pwp == wp).
			kCnt := int(kingNbrCount[wk])
			for i := 0; i < kCnt; i++ {
				pwk := int(kingNbrs[wk][i])
				if pwk == bk || pwk == wp || kingAdjacent(pwk, bk) {
					continue
				}
				pIdx := encodeState(SideWhite, pwk, bk, wp)
				if gWDL[pIdx] == WDLUnknown {
					gWDL[pIdx] = WDLWin
					gDTM[pIdx] = nextDTM
					gQueue[qTail] = pIdx
					qTail++
					stats.WhiteWinCount++
					if nextDTM > stats.MaxDTM {
						stats.MaxDTM = nextDTM
						stats.LongestIdx = pIdx
					}
				}
			}

			// 2. White Piece unmoves: pwp -> wp (with pwk == wk).
			wr := wp >> 3
			wf := wp & 7
			for d := 0; d < rayCount; d++ {
				var dr, df int
				if pieceType == PieceRook {
					dr = int(rookRayDirs[d][0])
					df = int(rookRayDirs[d][1])
				} else {
					dr = int(queenRayDirs[d][0])
					df = int(queenRayDirs[d][1])
				}
				r := wr + dr
				f := wf + df
				for r >= 0 && r < 8 && f >= 0 && f < 8 {
					pwp := (r << 3) | f
					if pwp == wk || pwp == bk {
						break
					}
					pIdx := encodeState(SideWhite, wk, bk, pwp)
					if gWDL[pIdx] == WDLUnknown {
						gWDL[pIdx] = WDLWin
						gDTM[pIdx] = nextDTM
						gQueue[qTail] = pIdx
						qTail++
						stats.WhiteWinCount++
						if nextDTM > stats.MaxDTM {
							stats.MaxDTM = nextDTM
							stats.LongestIdx = pIdx
						}
					}
					r += dr
					f += df
				}
			}
		} else {
			// Cur is White-to-move Won in curDTM plies.
			// Predecessors are Black-to-move states that move pbk -> bk.
			kCnt := int(kingNbrCount[bk])
			for i := 0; i < kCnt; i++ {
				pbk := int(kingNbrs[bk][i])
				if pbk == wk || pbk == wp || kingAdjacent(wk, pbk) {
					continue
				}
				pIdx := encodeState(SideBlack, wk, pbk, wp)
				if gWDL[pIdx] == WDLUnknown {
					rem := gChildren[pIdx]
					if rem > 0 {
						rem--
						gChildren[pIdx] = rem
						if rem == 0 {
							gWDL[pIdx] = WDLLoss
							gDTM[pIdx] = nextDTM
							gQueue[qTail] = pIdx
							qTail++
							stats.BlackLossCount++
							if nextDTM > stats.MaxDTM {
								stats.MaxDTM = nextDTM
								stats.LongestIdx = pIdx
							}
						}
					}
				}
			}
		}
	}

	stats.DrawCount = stats.ValidStates - stats.WhiteWinCount - stats.BlackLossCount
	return stats
}
