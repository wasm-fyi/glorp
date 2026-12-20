package main

import "math"

func selectRoulette(ws *VRPWorkspace, weights []float64) int {
	sum := 0.0
	for _, w := range weights {
		sum += w
	}
	r := ws.NextFloat() * sum
	acc := 0.0
	for i, w := range weights {
		acc += w
		if r <= acc {
			return i
		}
	}
	return len(weights) - 1
}

// SolveCVRP runs Clarke-Wright Parallel Savings initialization, local search polishing,
// and Adaptive Large Neighborhood Search (ALNS) with Simulated Annealing acceptance.
func SolveCVRP(ws *VRPWorkspace, maxIters int32, seed uint64) bool {
	ws.RNG = seed
	ws.Stats = ALNSStats{}

	// 1. Multi-shape Clarke-Wright Parallel Savings initialization (test lambda in {0.8, 1.0, 1.2})
	lambdas := [3]float64{1.0, 0.85, 1.15}
	bestInitCost := infCost
	for _, lam := range lambdas {
		BuildClarkeWright(ws, &ws.Cand, lam)
		if !VerifySolution(ws, &ws.Cand) {
			return false
		}
		if ws.Cand.TotalCost < bestInitCost {
			bestInitCost = ws.Cand.TotalCost
			ws.Current.CopyFrom(&ws.Cand)
		}
	}
	ws.Stats.InitCost = ws.Current.TotalCost

	// Initial local search polish
	LocalSearchPolish(ws, &ws.Current, 4)
	if !VerifySolution(ws, &ws.Current) {
		return false
	}
	ws.Best.CopyFrom(&ws.Current)

	// 2. Initialize ALNS adaptive operator weights
	for i := 0; i < NumDestroyOp; i++ {
		ws.DestroyWeight[i] = 1.0
		ws.DestroyScore[i] = 0.0
		ws.DestroyUses[i] = 0
	}
	for i := 0; i < NumRepairOp; i++ {
		ws.RepairWeight[i] = 1.0
		ws.RepairScore[i] = 0.0
		ws.RepairUses[i] = 0
	}

	// Simulated annealing temperature schedule (Ropke & Pisinger)
	temp := (0.04 * ws.Current.TotalCost) / math.Ln2
	if temp < 1.0 {
		temp = 1.0
	}
	cooling := 0.985

	const (
		segLen  = 25
		rho     = 0.20
		sigma1  = 33.0 // new global best
		sigma2  = 9.0  // improved over current
		sigma3  = 3.0  // accepted non-improving
	)

	n := ws.Inst.NumCust
	minQ := n / 8
	if minQ < 3 {
		minQ = 3
	}
	maxQ := (n * 3) / 10
	if maxQ < minQ+1 {
		maxQ = minQ + 1
	}
	if maxQ > n-2 {
		maxQ = n - 2
	}

	// 3. Main ALNS iteration loop
	for iter := int32(1); iter <= maxIters; iter++ {
		ws.Stats.Iterations++

		dOp := selectRoulette(ws, ws.DestroyWeight[:])
		rOp := selectRoulette(ws, ws.RepairWeight[:])

		ws.DestroyUses[dOp]++
		ws.RepairUses[rOp]++
		ws.Stats.DestroyUsage[dOp]++
		ws.Stats.RepairUsage[rOp]++

		q := minQ + ws.NextInt(maxQ-minQ+1)
		ws.Cand.CopyFrom(&ws.Current)

		switch dOp {
		case 0:
			DestroyShaw(ws, &ws.Cand, q)
		case 1:
			DestroyWorst(ws, &ws.Cand, q)
		case 2:
			DestroyRandom(ws, &ws.Cand, q)
		default:
			DestroyClusterRoute(ws, &ws.Cand, q)
		}

		switch rOp {
		case 0:
			RepairGreedy(ws, &ws.Cand)
		case 1:
			RepairRegret2(ws, &ws.Cand)
		default:
			RepairRegret3Noisy(ws, &ws.Cand)
		}

		// Quick intra-route 2-opt cleanup on candidate
		for r := int32(0); r < ws.Cand.NumRoutes; r++ {
			TwoOptRoute(&ws.Inst, &ws.Cand.Routes[r])
		}
		ws.Cand.RecomputeAll(&ws.Inst)

		delta := ws.Cand.TotalCost - ws.Current.TotalCost
		reward := 0.0

		if ws.Cand.TotalCost < ws.Best.TotalCost-1e-6 {
			// Full intensification on new global best!
			LocalSearchPolish(ws, &ws.Cand, 3)
			ws.Current.CopyFrom(&ws.Cand)
			ws.Best.CopyFrom(&ws.Cand)
			ws.Stats.GlobalBestHits++
			ws.Stats.AcceptedBetter++
			reward = sigma1
		} else if delta < -1e-6 {
			ws.Current.CopyFrom(&ws.Cand)
			ws.Stats.AcceptedBetter++
			reward = sigma2
		} else {
			prob := math.Exp(-delta / temp)
			if ws.NextFloat() < prob {
				ws.Current.CopyFrom(&ws.Cand)
				ws.Stats.AcceptedWorse++
				reward = sigma3
			}
		}

		ws.DestroyScore[dOp] += reward
		ws.RepairScore[rOp] += reward
		temp *= cooling
		if temp < 0.05 {
			temp = 0.05
		}

		// Adaptive weight update at end of each segment
		if iter%segLen == 0 {
			for i := 0; i < NumDestroyOp; i++ {
				if ws.DestroyUses[i] > 0 {
					avg := ws.DestroyScore[i] / float64(ws.DestroyUses[i])
					ws.DestroyWeight[i] = (1.0-rho)*ws.DestroyWeight[i] + rho*avg
					if ws.DestroyWeight[i] < 0.25 {
						ws.DestroyWeight[i] = 0.25
					}
				}
				ws.DestroyScore[i] = 0.0
				ws.DestroyUses[i] = 0
			}
			for i := 0; i < NumRepairOp; i++ {
				if ws.RepairUses[i] > 0 {
					avg := ws.RepairScore[i] / float64(ws.RepairUses[i])
					ws.RepairWeight[i] = (1.0-rho)*ws.RepairWeight[i] + rho*avg
					if ws.RepairWeight[i] < 0.25 {
						ws.RepairWeight[i] = 0.25
					}
				}
				ws.RepairScore[i] = 0.0
				ws.RepairUses[i] = 0
			}
		}
	}

	// Final intensification on best incumbent + strict invariant verification
	LocalSearchPolish(ws, &ws.Best, 6)
	ws.Stats.BestCost = ws.Best.TotalCost
	if !VerifySolution(ws, &ws.Best) {
		return false
	}
	if ws.Best.TotalCost > ws.Stats.InitCost+1e-5 {
		return false
	}
	return true
}
