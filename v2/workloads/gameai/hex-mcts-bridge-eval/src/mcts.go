package main

import (
	"math"
	"math/bits"
)

const MaxMCTSNodes = 16384

type MCTSNode struct {
	Move         uint8
	PlayerJust   uint8 // Player who made `Move` to reach this node
	Visits       uint32
	Wins         float64
	RaveVisits   uint32
	RaveWins     float64
	FirstChild   int32
	NextSibling  int32
	Parent       int32
	UntriedLo    uint64
	UntriedHi    uint64
	TerminalWin  uint8
}

type MCTSResult struct {
	BestMove     int
	BestVisits   uint32
	WinRateMilli uint32
	TotalNodes   int32
	BridgeSaves  uint32
}

var (
	gNodes     [MaxMCTSNodes]MCTSNode
	gNodeCount int32
	gWorkBoard HexBoard
	gEmptyList [HexCells]uint8
	gAmafStamp [HexCells]uint32
	gSimSeq    uint32
)

func nextRand64(rng *uint64) uint64 {
	*rng += 0x9E3779B97F4A7C15
	z := *rng
	z = (z ^ (z >> 30)) * 0xBF58476D1CE4E5B9
	z = (z ^ (z >> 27)) * 0x94D049BB133111EB
	return z ^ (z >> 31)
}

func otherPlayer(p uint8) uint8 {
	if p == PlayerRed {
		return PlayerBlu
	}
	return PlayerRed
}

func buildUntriedMask(b *HexBoard) (uint64, uint64) {
	var lo, hi uint64
	for i := 0; i < 64; i++ {
		if b.Cells[i] == CellEmpty {
			lo |= uint64(1) << uint(i)
		}
	}
	for i := 64; i < HexCells; i++ {
		if b.Cells[i] == CellEmpty {
			hi |= uint64(1) << uint(i-64)
		}
	}
	return lo, hi
}

func popRandomUntried(n *MCTSNode, rng *uint64) int {
	cLo := bits.OnesCount64(n.UntriedLo)
	cHi := bits.OnesCount64(n.UntriedHi)
	total := cLo + cHi
	if total == 0 {
		return -1
	}
	pick := int(nextRand64(rng) % uint64(total))
	if pick < cLo {
		m := n.UntriedLo
		for k := 0; k < pick; k++ {
			m &= m - 1
		}
		bit := bits.TrailingZeros64(m)
		n.UntriedLo &^= uint64(1) << uint(bit)
		return bit
	}
	pick -= cLo
	m := n.UntriedHi
	for k := 0; k < pick; k++ {
		m &= m - 1
	}
	bit := bits.TrailingZeros64(m)
	n.UntriedHi &^= uint64(1) << uint(bit)
	return 64 + bit
}

func clearBitInMask(lo, hi *uint64, sq int) {
	if sq < 64 {
		*lo &^= uint64(1) << uint(sq)
	} else {
		*hi &^= uint64(1) << uint(sq-64)
	}
}

func selectChildUCBRave(parentIdx int32) int32 {
	p := &gNodes[parentIdx]
	logP := math.Log(float64(p.Visits) + 1.0)
	bestIdx := int32(-1)
	bestScore := -1e9

	const cExplore = 0.55
	const raveBias = 0.0008

	for c := p.FirstChild; c >= 0; c = gNodes[c].NextSibling {
		cn := &gNodes[c]
		if cn.Visits == 0 {
			return c
		}
		vf := float64(cn.Visits)
		q := cn.Wins / vf
		score := q + cExplore*math.Sqrt(logP/vf)

		if cn.RaveVisits > 0 {
			rvf := float64(cn.RaveVisits)
			qRave := cn.RaveWins / rvf
			beta := rvf / (vf + rvf + raveBias*vf*rvf)
			score = (1.0-beta)*q + beta*qRave + cExplore*math.Sqrt(logP/vf)
		}
		if score > bestScore {
			bestScore = score
			bestIdx = c
		}
	}
	return bestIdx
}

func runMCTS(rootBoard *HexBoard, toMove uint8, simulations int, seed uint64) MCTSResult {
	var res MCTSResult
	rng := seed
	gNodeCount = 1
	gSimSeq = 0
	for i := 0; i < HexCells; i++ {
		gAmafStamp[i] = 0
	}

	uLo, uHi := buildUntriedMask(rootBoard)
	gNodes[0] = MCTSNode{
		Move:        255,
		PlayerJust:  otherPlayer(toMove),
		FirstChild:  -1,
		NextSibling: -1,
		Parent:      -1,
		UntriedLo:   uLo,
		UntriedHi:   uHi,
		TerminalWin: rootBoard.Winner(),
	}

	var path [HexCells + 2]int32
	var redMoves [HexCells]uint8
	var bluMoves [HexCells]uint8

	for sim := 0; sim < simulations; sim++ {
		gWorkBoard.CopyFrom(rootBoard)
		curIdx := int32(0)
		pathLen := 0
		path[pathLen] = 0
		pathLen++

		curPlayer := toMove
		lastMove := -1

		// 1. Selection
		for gNodes[curIdx].TerminalWin == CellEmpty &&
			gNodes[curIdx].UntriedLo == 0 &&
			gNodes[curIdx].UntriedHi == 0 &&
			gNodes[curIdx].FirstChild >= 0 {
			nextIdx := selectChildUCBRave(curIdx)
			if nextIdx < 0 {
				break
			}
			mv := int(gNodes[nextIdx].Move)
			gWorkBoard.Play(mv, curPlayer)
			lastMove = mv
			curPlayer = otherPlayer(curPlayer)
			curIdx = nextIdx
			path[pathLen] = curIdx
			pathLen++
		}

		// 2. Expansion
		if gNodes[curIdx].TerminalWin == CellEmpty &&
			(gNodes[curIdx].UntriedLo != 0 || gNodes[curIdx].UntriedHi != 0) &&
			gNodeCount < MaxMCTSNodes {
			mv := popRandomUntried(&gNodes[curIdx], &rng)
			if mv >= 0 {
				gWorkBoard.Play(mv, curPlayer)
				lastMove = mv
				childLo, childHi := buildUntriedMask(&gWorkBoard)
				clearBitInMask(&childLo, &childHi, mv)

				newIdx := gNodeCount
				gNodeCount++
				gNodes[newIdx] = MCTSNode{
					Move:        uint8(mv),
					PlayerJust:  curPlayer,
					FirstChild:  -1,
					NextSibling: gNodes[curIdx].FirstChild,
					Parent:      curIdx,
					UntriedLo:   childLo,
					UntriedHi:   childHi,
					TerminalWin: gWorkBoard.Winner(),
				}
				gNodes[curIdx].FirstChild = newIdx
				curIdx = newIdx
				path[pathLen] = curIdx
				pathLen++
				curPlayer = otherPlayer(curPlayer)
			}
		}

		// 3. Bridge-defense Playout
		redCnt := 0
		bluCnt := 0
		winner := gNodes[curIdx].TerminalWin
		if winner == CellEmpty {
			emptyLen := 0
			for sq := 0; sq < HexCells; sq++ {
				if gWorkBoard.Cells[sq] == CellEmpty {
					gEmptyList[emptyLen] = uint8(sq)
					emptyLen++
				}
			}

			for emptyLen > 0 {
				winner = gWorkBoard.Winner()
				if winner != CellEmpty {
					break
				}
				chosen := -1
				if lastMove >= 0 {
					saveSq := gWorkBoard.findBridgeSave(lastMove, curPlayer)
					if saveSq >= 0 {
						chosen = saveSq
						res.BridgeSaves++
						// Remove chosen from gEmptyList
						for k := 0; k < emptyLen; k++ {
							if int(gEmptyList[k]) == chosen {
								gEmptyList[k] = gEmptyList[emptyLen-1]
								emptyLen--
								break
							}
						}
					}
				}
				if chosen < 0 {
					idx := int(nextRand64(&rng) % uint64(emptyLen))
					chosen = int(gEmptyList[idx])
					gEmptyList[idx] = gEmptyList[emptyLen-1]
					emptyLen--
				}

				gWorkBoard.Play(chosen, curPlayer)
				if curPlayer == PlayerRed {
					redMoves[redCnt] = uint8(chosen)
					redCnt++
				} else {
					bluMoves[bluCnt] = uint8(chosen)
					bluCnt++
				}
				lastMove = chosen
				curPlayer = otherPlayer(curPlayer)
			}
			if winner == CellEmpty {
				winner = gWorkBoard.Winner()
			}
		}

		// Stamp playout moves for fast O(1) AMAF/RAVE lookup during backpropagation.
		gSimSeq++
		redStamp := gSimSeq
		for i := 0; i < redCnt; i++ {
			gAmafStamp[redMoves[i]] = redStamp
		}
		gSimSeq++
		bluStamp := gSimSeq
		for i := 0; i < bluCnt; i++ {
			gAmafStamp[bluMoves[i]] = bluStamp
		}

		// 4. Backpropagation (UCB1 + RAVE)
		for p := 0; p < pathLen; p++ {
			nid := path[p]
			nd := &gNodes[nid]
			nd.Visits++
			if nd.PlayerJust == winner {
				nd.Wins += 1.0
			}

			// Update RAVE statistics for sibling children whose move appeared in playout.
			nextToMove := otherPlayer(nd.PlayerJust)
			wantStamp := redStamp
			if nextToMove == PlayerBlu {
				wantStamp = bluStamp
			}
			winInc := 0.0
			if nextToMove == winner {
				winInc = 1.0
			}
			for ch := nd.FirstChild; ch >= 0; ch = gNodes[ch].NextSibling {
				cnd := &gNodes[ch]
				if gAmafStamp[cnd.Move] == wantStamp {
					cnd.RaveVisits++
					cnd.RaveWins += winInc
				}
			}
		}
	}

	bestMove := -1
	var bestVisits uint32
	var bestWins float64
	for ch := gNodes[0].FirstChild; ch >= 0; ch = gNodes[ch].NextSibling {
		cn := &gNodes[ch]
		if cn.Visits > bestVisits || (cn.Visits == bestVisits && cn.Wins > bestWins) {
			bestVisits = cn.Visits
			bestWins = cn.Wins
			bestMove = int(cn.Move)
		}
	}

	res.BestMove = bestMove
	res.BestVisits = bestVisits
	if bestVisits > 0 {
		res.WinRateMilli = uint32((bestWins * 1000.0) / float64(bestVisits))
	}
	res.TotalNodes = gNodeCount
	return res
}
