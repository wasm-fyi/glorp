package main

// TabuColWorkspace holds reusable state for TabuCol + Kempe-chain reduction
// to avoid per-invocation heap growth under -gc=leaking.
type TabuColWorkspace struct {
	Color         [MaxV]int
	BestColor     [MaxV]int
	ConflictTable [MaxV][MaxColors]int16
	TabuUntil     [MaxV][MaxColors]int32
	Queue         [MaxV]int16
	InChain       [MaxV]bool
	ChainList     [MaxV]int16
	CandMoveV     [MaxV]int16
	CandMoveC     [MaxV]int16
}

func (ws *TabuColWorkspace) initConflicts(g *Graph, k int) int {
	for v := 0; v < g.N; v++ {
		for c := 0; c < k; c++ {
			ws.ConflictTable[v][c] = 0
			ws.TabuUntil[v][c] = 0
		}
	}
	total := 0
	for u := 0; u < g.N; u++ {
		cu := ws.Color[u]
		deg := int(g.Deg[u])
		for idx := 0; idx < deg; idx++ {
			v := int(g.Adj[u][idx])
			cv := ws.Color[v]
			ws.ConflictTable[u][cv]++
			if u < v && cu == cv {
				total++
			}
		}
	}
	return total
}

func (ws *TabuColWorkspace) applyColorChange(g *Graph, v, oldC, newC int, total *int) {
	*total += int(ws.ConflictTable[v][newC]) - int(ws.ConflictTable[v][oldC])
	ws.Color[v] = newC
	deg := int(g.Deg[v])
	for idx := 0; idx < deg; idx++ {
		u := int(g.Adj[v][idx])
		ws.ConflictTable[u][oldC]--
		ws.ConflictTable[u][newC]++
	}
}

// kempeChainSwap explores the (c1, c2) Kempe component containing startV and flips c1 <-> c2
// if it reduces conflicts or escapes stagnation.
func (ws *TabuColWorkspace) kempeChainSwap(g *Graph, startV, c2 int, total *int) {
	c1 := ws.Color[startV]
	if c1 == c2 {
		return
	}
	for i := 0; i < g.N; i++ {
		ws.InChain[i] = false
	}
	head, tail := 0, 0
	ws.Queue[tail] = int16(startV)
	tail++
	ws.InChain[startV] = true
	chainLen := 0

	for head < tail {
		u := int(ws.Queue[head])
		head++
		ws.ChainList[chainLen] = int16(u)
		chainLen++
		deg := int(g.Deg[u])
		for idx := 0; idx < deg; idx++ {
			w := int(g.Adj[u][idx])
			if !ws.InChain[w] && (ws.Color[w] == c1 || ws.Color[w] == c2) {
				ws.InChain[w] = true
				ws.Queue[tail] = int16(w)
				tail++
			}
		}
	}

	for i := 0; i < chainLen; i++ {
		u := int(ws.ChainList[i])
		oldC := ws.Color[u]
		newC := c2
		if oldC == c2 {
			newC = c1
		}
		ws.applyColorChange(g, u, oldC, newC, total)
	}
}

// RunTabuCol attempts to eliminate all conflicts for a fixed k-coloring using
// 1-move TabuCol combined with periodic Kempe-chain swaps.
func (ws *TabuColWorkspace) RunTabuCol(g *Graph, k int, maxIter int, seed uint64) bool {
	if k <= 0 || k > MaxColors {
		return false
	}
	total := ws.initConflicts(g, k)
	if total == 0 {
		for i := 0; i < g.N; i++ {
			ws.BestColor[i] = ws.Color[i]
		}
		return true
	}

	bestTotal := total
	for i := 0; i < g.N; i++ {
		ws.BestColor[i] = ws.Color[i]
	}

	rng := seed
	nextRand := func() uint64 {
		rng = rng*6364136223846793005 + 1442695040888963407
		return rng >> 32
	}

	stagnate := 0
	for iter := 1; iter <= maxIter; iter++ {
		if total == 0 {
			for i := 0; i < g.N; i++ {
				ws.BestColor[i] = ws.Color[i]
			}
			return true
		}

		bestNonTabuDelta := 1 << 29
		bestNonTabuCount := 0
		bestTabuDelta := 1 << 29
		bestTabuV, bestTabuC := -1, -1

		numConflicting := 0
		for v := 0; v < g.N; v++ {
			cv := ws.Color[v]
			if ws.ConflictTable[v][cv] == 0 {
				continue
			}
			numConflicting++
			curConf := int(ws.ConflictTable[v][cv])
			for c := 0; c < k; c++ {
				if c == cv {
					continue
				}
				delta := int(ws.ConflictTable[v][c]) - curConf
				if int(ws.TabuUntil[v][c]) >= iter {
					if delta < bestTabuDelta {
						bestTabuDelta = delta
						bestTabuV = v
						bestTabuC = c
					}
				} else {
					if delta < bestNonTabuDelta {
						bestNonTabuDelta = delta
						ws.CandMoveV[0] = int16(v)
						ws.CandMoveC[0] = int16(c)
						bestNonTabuCount = 1
					} else if delta == bestNonTabuDelta && bestNonTabuCount < MaxV {
						ws.CandMoveV[bestNonTabuCount] = int16(v)
						ws.CandMoveC[bestNonTabuCount] = int16(c)
						bestNonTabuCount++
					}
				}
			}
		}

		// Aspiration criterion: accept tabu move if it beats global bestTotal
		if bestTabuV >= 0 && (total+bestTabuDelta < bestTotal) && (bestNonTabuCount == 0 || bestTabuDelta <= bestNonTabuDelta) {
			oldC := ws.Color[bestTabuV]
			ws.applyColorChange(g, bestTabuV, oldC, bestTabuC, &total)
			tenure := int32(7 + (total*3)/5 + int(nextRand()%8))
			ws.TabuUntil[bestTabuV][oldC] = int32(iter) + tenure
		} else if bestNonTabuCount > 0 {
			pick := int(nextRand() % uint64(bestNonTabuCount))
			mv := int(ws.CandMoveV[pick])
			mc := int(ws.CandMoveC[pick])
			oldC := ws.Color[mv]
			ws.applyColorChange(g, mv, oldC, mc, &total)
			tenure := int32(6 + (total*3)/5 + int(nextRand()%10))
			ws.TabuUntil[mv][oldC] = int32(iter) + tenure
		} else if bestTabuV >= 0 {
			oldC := ws.Color[bestTabuV]
			ws.applyColorChange(g, bestTabuV, oldC, bestTabuC, &total)
			ws.TabuUntil[bestTabuV][oldC] = int32(iter) + 7
		}

		if total < bestTotal {
			bestTotal = total
			for i := 0; i < g.N; i++ {
				ws.BestColor[i] = ws.Color[i]
			}
			stagnate = 0
		} else {
			stagnate++
		}

		// Kempe-chain perturbation when stuck in a local conflict basin
		if stagnate >= 16 && total > 0 && k >= 2 {
			// Pick a conflicting vertex deterministically
			var confVerts [MaxV]int16
			nc := 0
			for v := 0; v < g.N; v++ {
				if ws.ConflictTable[v][ws.Color[v]] > 0 {
					confVerts[nc] = int16(v)
					nc++
				}
			}
			if nc > 0 {
				sv := int(confVerts[int(nextRand()%uint64(nc))])
				c1 := ws.Color[sv]
				c2 := (c1 + 1 + int(nextRand()%uint64(k-1))) % k
				ws.kempeChainSwap(g, sv, c2, &total)
				if total < bestTotal {
					bestTotal = total
					for i := 0; i < g.N; i++ {
						ws.BestColor[i] = ws.Color[i]
					}
				}
			}
			stagnate = 0
		}
	}

	return bestTotal == 0
}

// MinimizeColorsTabuCol iteratively squeezes a valid initial coloring using TabuCol + Kempe chains.
func (ws *TabuColWorkspace) MinimizeColorsTabuCol(g *Graph, initColors []int, initK int, maxIterPerK int, seed uint64) int {
	bestK := initK
	var validBest [MaxV]int
	for i := 0; i < g.N; i++ {
		validBest[i] = initColors[i]
		ws.BestColor[i] = initColors[i]
		ws.Color[i] = initColors[i]
	}

	for targetK := initK - 1; targetK >= 1; targetK-- {
		// Initialize from previous valid bestK-coloring by remapping color targetK
		// greedily to the color in [0, targetK-1] causing fewest immediate conflicts.
		for v := 0; v < g.N; v++ {
			ws.Color[v] = validBest[v]
		}
		for v := 0; v < g.N; v++ {
			if ws.Color[v] >= targetK {
				bestC := 0
				bestCnt := 1 << 29
				for c := 0; c < targetK; c++ {
					cnt := 0
					deg := int(g.Deg[v])
					for idx := 0; idx < deg; idx++ {
						u := int(g.Adj[v][idx])
						if ws.Color[u] == c {
							cnt++
						}
					}
					if cnt < bestCnt {
						bestCnt = cnt
						bestC = c
					}
				}
				ws.Color[v] = bestC
			}
		}

		if ws.RunTabuCol(g, targetK, maxIterPerK, seed^(uint64(targetK)*2654435761)) {
			bestK = targetK
			for i := 0; i < g.N; i++ {
				validBest[i] = ws.BestColor[i]
			}
		} else {
			break
		}
	}
	for i := 0; i < g.N; i++ {
		ws.BestColor[i] = validBest[i]
	}
	return bestK
}
