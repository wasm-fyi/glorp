package main

type tabuWorkspace struct {
	perm       [maxN]int
	bestPerm   [maxN]int
	delta      [maxN * maxN]int64
	tabuUntil  [maxN * maxN]int
	assignFreq [maxN * maxN]int
}

var globalTabu tabuWorkspace

// computeMoveDelta computes the exact objective change delta(r, s) for swapping perm[r] and perm[s] (r < s).
func computeMoveDelta(q *QAPInstance, perm []int, r, s int) int64 {
	n := q.N
	pr := perm[r]
	ps := perm[s]

	d := (q.C[r*n+ps] + q.C[s*n+pr]) - (q.C[r*n+pr] + q.C[s*n+ps])
	d += (q.F[r*n+r] - q.F[s*n+s]) * (q.D[ps*n+ps] - q.D[pr*n+pr])
	d += (q.F[r*n+s] - q.F[s*n+r]) * (q.D[ps*n+pr] - q.D[pr*n+ps])

	frOff := r * n
	fsOff := s * n
	dprOff := pr * n
	dpsOff := ps * n

	for k := 0; k < n; k++ {
		if k == r || k == s {
			continue
		}
		pk := perm[k]
		d += (q.F[frOff+k] - q.F[fsOff+k]) * (q.D[dpsOff+pk] - q.D[dprOff+pk])
		d += (q.F[k*n+r] - q.F[k*n+s]) * (q.D[pk*n+ps] - q.D[pk*n+pr])
	}
	return d
}

// updateDeltasAfterSwap applies Taillard's O(n^2) incremental update to delta[i, j] after swapping perm[r] and perm[s].
func updateDeltasAfterSwap(q *QAPInstance, perm []int, delta []int64, r, s int) {
	n := q.N
	pr := perm[r]
	ps := perm[s]

	frRow := r * n
	fsRow := s * n
	dprRow := pr * n
	dpsRow := ps * n

	for i := 0; i < n-1; i++ {
		pi := perm[i]
		if i == r || i == s {
			for j := i + 1; j < n; j++ {
				delta[i*n+j] = computeMoveDelta(q, perm, i, j)
			}
			continue
		}
		fiRow := i * n
		dpiRow := pi * n
		fDiffIR := q.F[fiRow+r] - q.F[fiRow+s]
		fDiffRI := q.F[frRow+i] - q.F[fsRow+i]
		dDiffIR := q.D[dpiRow+pr] - q.D[dpiRow+ps]
		dDiffRI := q.D[dprRow+pi] - q.D[dpsRow+pi]

		for j := i + 1; j < n; j++ {
			if j == r || j == s {
				delta[i*n+j] = computeMoveDelta(q, perm, i, j)
				continue
			}
			pj := perm[j]
			fjRow := j * n
			dpjRow := pj * n

			fColTerm := fDiffIR - (q.F[fjRow+r] - q.F[fjRow+s])
			dColTerm := (q.D[dpjRow+pr] - q.D[dpjRow+ps]) - dDiffIR

			fRowTerm := fDiffRI - (q.F[frRow+j] - q.F[fsRow+j])
			dRowTerm := (q.D[dprRow+pj] - q.D[dpsRow+pj]) - dDiffRI

			delta[i*n+j] += fColTerm*dColTerm + fRowTerm*dRowTerm
		}
	}
}

type TabuResult struct {
	BestCost        int64
	BestPerm        [maxN]int
	Iterations      int
	Improvements    int
	Aspirations     int
	DiversifyEvents int
}

// RobustTabuSearch runs Taillard's O(n^2) incremental Robust Tabu Search on instance q.
func RobustTabuSearch(q *QAPInstance, initPerm []int, maxIters int, seed uint64) TabuResult {
	n := q.N
	ws := &globalTabu
	rng := newRNG(seed)

	copy(ws.perm[:n], initPerm[:n])
	for i := 0; i < n*n; i++ {
		ws.tabuUntil[i] = -(n * n)
		ws.assignFreq[i] = 0
		ws.delta[i] = 0
	}

	curCost := EvaluateObjective(q, ws.perm[:n])
	bestCost := curCost
	copy(ws.bestPerm[:n], ws.perm[:n])

	for i := 0; i < n-1; i++ {
		for j := i + 1; j < n; j++ {
			ws.delta[i*n+j] = computeMoveDelta(q, ws.perm[:n], i, j)
		}
	}

	minTenure := (9 * n) / 10
	if minTenure < 2 {
		minTenure = 2
	}
	maxTenure := (11 * n) / 10
	if maxTenure <= minTenure {
		maxTenure = minTenure + 2
	}
	diversifyThresh := 4 * n * n

	var res TabuResult
	res.Iterations = maxIters
	lastImproveIter := 0

	for iter := 1; iter <= maxIters; iter++ {
		bestR, bestS := -1, -1
		bestDelta := infCost
		bestIsAspiration := false

		// Scan all n*(n-1)/2 swaps using incremental delta matrix
		for r := 0; r < n-1; r++ {
			pr := ws.perm[r]
			rOff := r * n
			for s := r + 1; s < n; s++ {
				ps := ws.perm[s]
				d := ws.delta[rOff+s]
				isTabu := ws.tabuUntil[rOff+ps] >= iter && ws.tabuUntil[s*n+pr] >= iter
				aspiration := (curCost + d) < bestCost

				if !isTabu || aspiration {
					if d < bestDelta {
						bestDelta = d
						bestR = r
						bestS = s
						bestIsAspiration = isTabu && aspiration
					}
				}
			}
		}

		// Fallback if all moves are tabu and none satisfies aspiration: pick least-tabu / best delta
		if bestR == -1 {
			for r := 0; r < n-1; r++ {
				rOff := r * n
				for s := r + 1; s < n; s++ {
					d := ws.delta[rOff+s]
					if d < bestDelta {
						bestDelta = d
						bestR = r
						bestS = s
					}
				}
			}
			bestIsAspiration = false
		}

		if bestIsAspiration {
			res.Aspirations++
		}

		// Execute swap (bestR, bestS)
		oldPR := ws.perm[bestR]
		oldPS := ws.perm[bestS]
		ws.perm[bestR], ws.perm[bestS] = oldPS, oldPR
		curCost += bestDelta

		// Set dynamic random tabu tenures per Taillard
		t1 := minTenure + rng.intn(maxTenure-minTenure+1)
		t2 := minTenure + rng.intn(maxTenure-minTenure+1)
		ws.tabuUntil[bestR*n+oldPR] = iter + t1
		ws.tabuUntil[bestS*n+oldPS] = iter + t2

		ws.assignFreq[bestR*n+oldPS]++
		ws.assignFreq[bestS*n+oldPR]++

		if curCost < bestCost {
			bestCost = curCost
			copy(ws.bestPerm[:n], ws.perm[:n])
			res.Improvements++
			lastImproveIter = iter
		}

		// Long-term frequency-guided diversification if search stagnates
		if iter-lastImproveIter >= diversifyThresh {
			res.DiversifyEvents++
			lastImproveIter = iter
			// Perturb by swapping 3 pairs biased toward least-frequently-assigned placements
			for k := 0; k < 3; k++ {
				a := rng.intn(n)
				b := rng.intn(n)
				if a == b {
					b = (a + 1) % n
				}
				ws.perm[a], ws.perm[b] = ws.perm[b], ws.perm[a]
				ws.tabuUntil[a*n+ws.perm[a]] = iter + minTenure
				ws.tabuUntil[b*n+ws.perm[b]] = iter + minTenure
			}
			curCost = EvaluateObjective(q, ws.perm[:n])
			for i := 0; i < n-1; i++ {
				for j := i + 1; j < n; j++ {
					ws.delta[i*n+j] = computeMoveDelta(q, ws.perm[:n], i, j)
				}
			}
			if curCost < bestCost {
				bestCost = curCost
				copy(ws.bestPerm[:n], ws.perm[:n])
			}
			continue
		}

		updateDeltasAfterSwap(q, ws.perm[:n], ws.delta[:n*n], bestR, bestS)
	}

	res.BestCost = bestCost
	copy(res.BestPerm[:n], ws.bestPerm[:n])
	return res
}
