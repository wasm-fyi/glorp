package main

const (
	PieceRook  = 0
	PieceQueen = 1

	SideWhite = 0
	SideBlack = 1

	NumSquares = 64
	NumStates  = 2 * 64 * 64 * 64 // 524,288
)

var (
	kingAdjMask  [64]uint64
	kingNbrs     [64][8]uint8
	kingNbrCount [64]uint8
	rookRayDirs  = [4][2]int8{{1, 0}, {-1, 0}, {0, 1}, {0, -1}}
	queenRayDirs = [8][2]int8{{1, 0}, {-1, 0}, {0, 1}, {0, -1}, {1, 1}, {1, -1}, {-1, 1}, {-1, -1}}
)

func initChessTables() {
	for sq := 0; sq < 64; sq++ {
		r := sq >> 3
		f := sq & 7
		var mask uint64
		var cnt uint8
		for dr := -1; dr <= 1; dr++ {
			for df := -1; df <= 1; df++ {
				if dr == 0 && df == 0 {
					continue
				}
				nr := r + dr
				nf := f + df
				if nr >= 0 && nr < 8 && nf >= 0 && nf < 8 {
					nsq := uint8((nr << 3) | nf)
					mask |= uint64(1) << nsq
					kingNbrs[sq][cnt] = nsq
					cnt++
				}
			}
		}
		kingAdjMask[sq] = mask
		kingNbrCount[sq] = cnt
	}
}

func kingAdjacent(a, b int) bool {
	return (kingAdjMask[a] & (uint64(1) << uint(b))) != 0
}

// pieceAttacks returns true if White's piece (Rook or Queen) at wp attacks target sq,
// blocked by wk (White King).
func pieceAttacks(pieceType, wp, wk, target int) bool {
	wr := wp >> 3
	wf := wp & 7
	tr := target >> 3
	tf := target & 7

	dr := tr - wr
	df := tf - wf

	var stepR, stepF int
	if dr == 0 {
		if df == 0 {
			return false
		}
		if df > 0 {
			stepF = 1
		} else {
			stepF = -1
		}
	} else if df == 0 {
		if dr > 0 {
			stepR = 1
		} else {
			stepR = -1
		}
	} else {
		if pieceType == PieceRook {
			return false
		}
		absDr := dr
		if absDr < 0 {
			absDr = -absDr
		}
		absDf := df
		if absDf < 0 {
			absDf = -absDf
		}
		if absDr != absDf {
			return false
		}
		if dr > 0 {
			stepR = 1
		} else {
			stepR = -1
		}
		if df > 0 {
			stepF = 1
		} else {
			stepF = -1
		}
	}

	// Check if White King blocks the ray strictly between wp and target.
	kr := wk >> 3
	kf := wk & 7
	r := wr + stepR
	f := wf + stepF
	for r != tr || f != tf {
		if r == kr && f == kf {
			return false
		}
		r += stepR
		f += stepF
	}
	return true
}

// countBlackLegalMoves returns the number of legal Black King moves from (wk, bk, wp).
func countBlackLegalMoves(pieceType, wk, bk, wp int) int {
	cnt := int(kingNbrCount[bk])
	legal := 0
	for i := 0; i < cnt; i++ {
		nb := int(kingNbrs[bk][i])
		if nb == wk || kingAdjacent(wk, nb) {
			continue
		}
		if nb == wp {
			// Legal capture only if wp is not defended by wk.
			// Note: if wk defends wp, kingAdjacent(wk, wp) is true, already caught above!
			legal++
			continue
		}
		if !pieceAttacks(pieceType, wp, wk, nb) {
			legal++
		}
	}
	return legal
}

func encodeState(stm, wk, bk, wp int) uint32 {
	return uint32((stm << 18) | (wk << 12) | (bk << 6) | wp)
}

func decodeState(idx uint32) (stm, wk, bk, wp int) {
	stm = int((idx >> 18) & 1)
	wk = int((idx >> 12) & 63)
	bk = int((idx >> 6) & 63)
	wp = int(idx & 63)
	return
}

// symmetryTransform maps square sq under D4 dihedral symmetry s in 0..7.
func symmetryTransform(sq, s int) int {
	r := sq >> 3
	f := sq & 7
	if (s & 1) != 0 {
		f = 7 - f
	}
	if (s & 2) != 0 {
		r = 7 - r
	}
	if (s & 4) != 0 {
		r, f = f, r
	}
	return (r << 3) | f
}
