package main

const (
	prunTwistFlipSize  = MaxTwistClasses * NumFlip
	prunSliceTwistSize = MaxSliceClasses * NumTwist
	prunSliceFlipSize  = MaxSliceClasses * NumFlip
	prunCPSliceSize    = MaxCPClasses * NumSlicePerm
	prunUDEPSliceSize  = MaxUDEPClasses * NumSlicePerm
	bfsQueueCap        = 360000
)

var (
	// Phase 1 symmetry-reduced exact pairwise pruning tables.
	PrunTwistFlip  [prunTwistFlipSize]uint8
	PrunSliceTwist [prunSliceTwistSize]uint8
	PrunSliceFlip  [prunSliceFlipSize]uint8

	// Phase 2 symmetry-reduced exact pairwise pruning tables.
	PrunCPSlice   [prunCPSliceSize]uint8
	PrunUDEPSlice [prunUDEPSliceSize]uint8

	// Reusable BFS queue (zero heap allocations).
	bfsQueue [bfsQueueCap]uint32
)

func buildPrunTwistFlip() int {
	size := NumTwistClasses * NumFlip
	for i := 0; i < size; i++ {
		PrunTwistFlip[i] = 0xFF
	}
	startCls := TwistClass[0]
	startFlip := FlipConj[0][TwistClassInvSym[0]]
	startIdx := uint32(startCls)*NumFlip + uint32(startFlip)
	PrunTwistFlip[startIdx] = 0
	head, tail := 0, 0
	bfsQueue[tail] = startIdx
	tail++

	for head < tail {
		cur := bfsQueue[head]
		head++
		dist := PrunTwistFlip[cur]
		nextDist := dist + 1
		cls := cur / NumFlip
		flip := cur % NumFlip
		rawTwist := TwistRep[cls]

		for m := 0; m < NumMoves; m++ {
			nt := TwistMove[rawTwist][m]
			nf := FlipMove[flip][m]
			nCls := TwistClass[nt]
			invS := TwistClassInvSym[nt]
			nfConj := FlipConj[nf][invS]
			idx := uint32(nCls)*NumFlip + uint32(nfConj)
			if PrunTwistFlip[idx] == 0xFF {
				PrunTwistFlip[idx] = nextDist
				bfsQueue[tail] = idx
				tail++
				mask := TwistSelfSym[nCls]
				if mask > 1 {
					for s := 1; s < NumSyms; s++ {
						if (mask & (1 << uint(s))) != 0 {
							nfSym := FlipConj[nfConj][s]
							idxSym := uint32(nCls)*NumFlip + uint32(nfSym)
							if PrunTwistFlip[idxSym] == 0xFF {
								PrunTwistFlip[idxSym] = nextDist
								bfsQueue[tail] = idxSym
								tail++
							}
						}
					}
				}
			}
		}
	}
	return tail
}

func buildPrunSliceTwist() int {
	size := NumSliceClasses * NumTwist
	for i := 0; i < size; i++ {
		PrunSliceTwist[i] = 0xFF
	}
	startCls := SliceClass[0]
	startTwist := TwistConj[0][SliceClassInvSym[0]]
	startIdx := uint32(startCls)*NumTwist + uint32(startTwist)
	PrunSliceTwist[startIdx] = 0
	head, tail := 0, 0
	bfsQueue[tail] = startIdx
	tail++

	for head < tail {
		cur := bfsQueue[head]
		head++
		dist := PrunSliceTwist[cur]
		nextDist := dist + 1
		cls := cur / NumTwist
		twist := cur % NumTwist
		rawSlice := SliceRep[cls]

		for m := 0; m < NumMoves; m++ {
			ns := SliceMove[rawSlice][m]
			nt := TwistMove[twist][m]
			nCls := SliceClass[ns]
			invS := SliceClassInvSym[ns]
			ntConj := TwistConj[nt][invS]
			idx := uint32(nCls)*NumTwist + uint32(ntConj)
			if PrunSliceTwist[idx] == 0xFF {
				PrunSliceTwist[idx] = nextDist
				bfsQueue[tail] = idx
				tail++
				mask := SliceSelfSym[nCls]
				if mask > 1 {
					for s := 1; s < NumSyms; s++ {
						if (mask & (1 << uint(s))) != 0 {
							ntSym := TwistConj[ntConj][s]
							idxSym := uint32(nCls)*NumTwist + uint32(ntSym)
							if PrunSliceTwist[idxSym] == 0xFF {
								PrunSliceTwist[idxSym] = nextDist
								bfsQueue[tail] = idxSym
								tail++
							}
						}
					}
				}
			}
		}
	}
	return tail
}

func buildPrunSliceFlip() int {
	size := NumSliceClasses * NumFlip
	for i := 0; i < size; i++ {
		PrunSliceFlip[i] = 0xFF
	}
	startCls := SliceClass[0]
	startFlip := FlipConj[0][SliceClassInvSym[0]]
	startIdx := uint32(startCls)*NumFlip + uint32(startFlip)
	PrunSliceFlip[startIdx] = 0
	head, tail := 0, 0
	bfsQueue[tail] = startIdx
	tail++

	for head < tail {
		cur := bfsQueue[head]
		head++
		dist := PrunSliceFlip[cur]
		nextDist := dist + 1
		cls := cur / NumFlip
		flip := cur % NumFlip
		rawSlice := SliceRep[cls]

		for m := 0; m < NumMoves; m++ {
			ns := SliceMove[rawSlice][m]
			nf := FlipMove[flip][m]
			nCls := SliceClass[ns]
			invS := SliceClassInvSym[ns]
			nfConj := FlipConj[nf][invS]
			idx := uint32(nCls)*NumFlip + uint32(nfConj)
			if PrunSliceFlip[idx] == 0xFF {
				PrunSliceFlip[idx] = nextDist
				bfsQueue[tail] = idx
				tail++
				mask := SliceSelfSym[nCls]
				if mask > 1 {
					for s := 1; s < NumSyms; s++ {
						if (mask & (1 << uint(s))) != 0 {
							nfSym := FlipConj[nfConj][s]
							idxSym := uint32(nCls)*NumFlip + uint32(nfSym)
							if PrunSliceFlip[idxSym] == 0xFF {
								PrunSliceFlip[idxSym] = nextDist
								bfsQueue[tail] = idxSym
								tail++
							}
						}
					}
				}
			}
		}
	}
	return tail
}

func buildPrunCPSlice() int {
	size := NumCPClasses * NumSlicePerm
	for i := 0; i < size; i++ {
		PrunCPSlice[i] = 0xFF
	}
	startCls := CPClass[0]
	startSP := SlicePermConj[0][CPClassInvSym[0]]
	startIdx := uint32(startCls)*NumSlicePerm + uint32(startSP)
	PrunCPSlice[startIdx] = 0
	head, tail := 0, 0
	bfsQueue[tail] = startIdx
	tail++

	for head < tail {
		cur := bfsQueue[head]
		head++
		dist := PrunCPSlice[cur]
		nextDist := dist + 1
		cls := cur / NumSlicePerm
		sp := cur % NumSlicePerm
		rawCP := CPRep[cls]

		for gm := 0; gm < NumG1Moves; gm++ {
			ncp := CPMove[rawCP][gm]
			nsp := SlicePermMove[sp][gm]
			nCls := CPClass[ncp]
			invS := CPClassInvSym[ncp]
			nspConj := SlicePermConj[nsp][invS]
			idx := uint32(nCls)*NumSlicePerm + uint32(nspConj)
			if PrunCPSlice[idx] == 0xFF {
				PrunCPSlice[idx] = nextDist
				bfsQueue[tail] = idx
				tail++
				mask := CPSelfSym[nCls]
				if mask > 1 {
					for s := 1; s < NumSyms; s++ {
						if (mask & (1 << uint(s))) != 0 {
							nspSym := SlicePermConj[nspConj][s]
							idxSym := uint32(nCls)*NumSlicePerm + uint32(nspSym)
							if PrunCPSlice[idxSym] == 0xFF {
								PrunCPSlice[idxSym] = nextDist
								bfsQueue[tail] = idxSym
								tail++
							}
						}
					}
				}
			}
		}
	}
	return tail
}

func buildPrunUDEPSlice() int {
	size := NumUDEPClasses * NumSlicePerm
	for i := 0; i < size; i++ {
		PrunUDEPSlice[i] = 0xFF
	}
	startCls := UDEPClass[0]
	startSP := SlicePermConj[0][UDEPClassInvSym[0]]
	startIdx := uint32(startCls)*NumSlicePerm + uint32(startSP)
	PrunUDEPSlice[startIdx] = 0
	head, tail := 0, 0
	bfsQueue[tail] = startIdx
	tail++

	for head < tail {
		cur := bfsQueue[head]
		head++
		dist := PrunUDEPSlice[cur]
		nextDist := dist + 1
		cls := cur / NumSlicePerm
		sp := cur % NumSlicePerm
		rawEP := UDEPRep[cls]

		for gm := 0; gm < NumG1Moves; gm++ {
			nep := UDEPMove[rawEP][gm]
			nsp := SlicePermMove[sp][gm]
			nCls := UDEPClass[nep]
			invS := UDEPClassInvSym[nep]
			nspConj := SlicePermConj[nsp][invS]
			idx := uint32(nCls)*NumSlicePerm + uint32(nspConj)
			if PrunUDEPSlice[idx] == 0xFF {
				PrunUDEPSlice[idx] = nextDist
				bfsQueue[tail] = idx
				tail++
				mask := UDEPSelfSym[nCls]
				if mask > 1 {
					for s := 1; s < NumSyms; s++ {
						if (mask & (1 << uint(s))) != 0 {
							nspSym := SlicePermConj[nspConj][s]
							idxSym := uint32(nCls)*NumSlicePerm + uint32(nspSym)
							if PrunUDEPSlice[idxSym] == 0xFF {
								PrunUDEPSlice[idxSym] = nextDist
								bfsQueue[tail] = idxSym
								tail++
							}
						}
					}
				}
			}
		}
	}
	return tail
}

func initPruningTables() (int, int, int, int, int) {
	c1 := buildPrunTwistFlip()
	c2 := buildPrunSliceTwist()
	c3 := buildPrunSliceFlip()
	c4 := buildPrunCPSlice()
	c5 := buildPrunUDEPSlice()
	return c1, c2, c3, c4, c5
}

func phase1Heuristic(twist, flip, slice uint16) uint8 {
	tCls := TwistClass[twist]
	tInv := TwistClassInvSym[twist]
	h1 := PrunTwistFlip[uint32(tCls)*NumFlip+uint32(FlipConj[flip][tInv])]

	sCls := SliceClass[slice]
	sInv := SliceClassInvSym[slice]
	h2 := PrunSliceTwist[uint32(sCls)*NumTwist+uint32(TwistConj[twist][sInv])]
	h3 := PrunSliceFlip[uint32(sCls)*NumFlip+uint32(FlipConj[flip][sInv])]

	h := h1
	if h2 > h {
		h = h2
	}
	if h3 > h {
		h = h3
	}
	return h
}

func phase2Heuristic(cp, udep uint16, sp uint8) uint8 {
	cCls := CPClass[cp]
	cInv := CPClassInvSym[cp]
	h1 := PrunCPSlice[uint32(cCls)*NumSlicePerm+uint32(SlicePermConj[sp][cInv])]

	eCls := UDEPClass[udep]
	eInv := UDEPClassInvSym[udep]
	h2 := PrunUDEPSlice[uint32(eCls)*NumSlicePerm+uint32(SlicePermConj[sp][eInv])]

	if h2 > h1 {
		return h2
	}
	return h1
}
