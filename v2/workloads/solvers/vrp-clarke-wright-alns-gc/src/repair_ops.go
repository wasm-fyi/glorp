package main

import "container/heap"

const infCost = 1e18

// findBestInsertionInRoute computes the cheapest insertion position of `cust` into route `r`.
func findBestInsertionInRoute(inst *CVRPInstance, rt *Route, cust int32) (int32, float64) {
	dem := inst.Customers[cust].Demand
	if rt.Load+dem > inst.Capacity || rt.Len >= MaxRouteLen {
		return -1, infCost
	}
	bestPos := int32(-1)
	bestDelta := infCost
	for pos := int32(0); pos <= rt.Len; pos++ {
		a := int32(0)
		if pos > 0 {
			a = rt.Nodes[pos-1]
		}
		b := int32(0)
		if pos < rt.Len {
			b = rt.Nodes[pos]
		}
		delta := inst.dist(a, cust) + inst.dist(cust, b) - inst.dist(a, b)
		if delta < bestDelta {
			bestDelta = delta
			bestPos = pos
		}
	}
	return bestPos, bestDelta
}

func insertCustomerIntoSolution(inst *CVRPInstance, sol *Solution, cust, routeIdx, pos int32) {
	if routeIdx < 0 || routeIdx >= sol.NumRoutes {
		// Open a new route for cust
		r := sol.NumRoutes
		if r >= MaxRoutes {
			return
		}
		rt := &sol.Routes[r]
		rt.Nodes[0] = cust
		rt.Len = 1
		rt.Load = inst.Customers[cust].Demand
		rt.Cost = 2.0 * inst.dist(0, cust)
		sol.NumRoutes++
		sol.CustRoute[cust] = r
		sol.CustPos[cust] = 0
		return
	}

	rt := &sol.Routes[routeIdx]
	for k := rt.Len; k > pos; k-- {
		moved := rt.Nodes[k-1]
		rt.Nodes[k] = moved
		sol.CustPos[moved] = k
	}
	rt.Nodes[pos] = cust
	rt.Len++
	rt.Load += inst.Customers[cust].Demand
	sol.CustRoute[cust] = routeIdx
	sol.CustPos[cust] = pos
}

// evaluateCustomerRegret finds the top 3 route insertion costs for `cust` across all routes
// (including the option of opening a fresh route at cost 2*d(0, cust)).
func evaluateCustomerRegret(inst *CVRPInstance, sol *Solution, cust int32) (bestR, bestPos int32, d1, d2, d3 float64) {
	bestR = -1
	bestPos = 0
	d1, d2, d3 = infCost, infCost, infCost

	for r := int32(0); r < sol.NumRoutes; r++ {
		pos, delta := findBestInsertionInRoute(inst, &sol.Routes[r], cust)
		if pos < 0 {
			continue
		}
		if delta < d1 {
			d3 = d2
			d2 = d1
			d1 = delta
			bestR = r
			bestPos = pos
		} else if delta < d2 {
			d3 = d2
			d2 = delta
		} else if delta < d3 {
			d3 = delta
		}
	}

	// Option to open a new route if route pool has spare capacity
	if sol.NumRoutes < MaxRoutes {
		newCost := 2.0 * inst.dist(0, cust)
		if newCost < d1 {
			d3 = d2
			d2 = d1
			d1 = newCost
			bestR = -1
			bestPos = 0
		} else if newCost < d2 {
			d3 = d2
			d2 = newCost
		} else if newCost < d3 {
			d3 = newCost
		}
	}

	// Cap infinite fallback values so regret math stays well-conditioned
	if d2 >= infCost*0.5 {
		d2 = d1 + 4.0*inst.MaxDist
	}
	if d3 >= infCost*0.5 {
		d3 = d2 + 2.0*inst.MaxDist
	}
	return bestR, bestPos, d1, d2, d3
}

// RepairGreedy inserts unassigned customers in order of globally cheapest feasible insertion
// using Go stdlib container/heap.Init to prioritize candidates.
func RepairGreedy(ws *VRPWorkspace, sol *Solution) {
	inst := &ws.Inst
	remaining := ws.RemovedCnt

	for remaining > 0 {
		ws.RHeap.LenN = 0
		for i := int32(0); i < ws.RemovedCnt; i++ {
			c := ws.Removed[i]
			if ws.IsRemoved[c] == 0 {
				continue
			}
			bestR, bestPos, d1, _, _ := evaluateCustomerRegret(inst, sol, c)
			ws.RHeap.Data[ws.RHeap.LenN] = RegretItem{
				Cust:      c,
				BestRoute: bestR,
				BestPos:   bestPos,
				BestDelta: d1,
				Priority:  -d1, // max-heap on -d1 => cheapest insertion first
			}
			ws.RHeap.LenN++
		}
		if ws.RHeap.LenN == 0 {
			break
		}
		heap.Init(&ws.RHeap)
		top := ws.RHeap.Data[0]
		insertCustomerIntoSolution(inst, sol, top.Cust, top.BestRoute, top.BestPos)
		ws.IsRemoved[top.Cust] = 0
		remaining--
	}

	sol.RecomputeAll(inst)
}

// RepairRegret2 implements Ropke & Pisinger's Regret-2 Insertion heuristic:
// prioritizes unassigned customers with maximum (second_best_cost - best_cost) via container/heap.
func RepairRegret2(ws *VRPWorkspace, sol *Solution) {
	inst := &ws.Inst
	remaining := ws.RemovedCnt

	for remaining > 0 {
		ws.RHeap.LenN = 0
		for i := int32(0); i < ws.RemovedCnt; i++ {
			c := ws.Removed[i]
			if ws.IsRemoved[c] == 0 {
				continue
			}
			bestR, bestPos, d1, d2, _ := evaluateCustomerRegret(inst, sol, c)
			regret := d2 - d1
			ws.RHeap.Data[ws.RHeap.LenN] = RegretItem{
				Cust:      c,
				BestRoute: bestR,
				BestPos:   bestPos,
				BestDelta: d1,
				Priority:  regret - 1e-4*d1,
			}
			ws.RHeap.LenN++
		}
		if ws.RHeap.LenN == 0 {
			break
		}
		heap.Init(&ws.RHeap)
		top := ws.RHeap.Data[0]
		insertCustomerIntoSolution(inst, sol, top.Cust, top.BestRoute, top.BestPos)
		ws.IsRemoved[top.Cust] = 0
		remaining--
	}

	sol.RecomputeAll(inst)
}

// RepairRegret3Noisy implements Regret-3 Insertion with mild deterministic noise for diversification.
func RepairRegret3Noisy(ws *VRPWorkspace, sol *Solution) {
	inst := &ws.Inst
	remaining := ws.RemovedCnt
	noiseAmp := 0.03 * inst.MaxDist

	for remaining > 0 {
		ws.RHeap.LenN = 0
		for i := int32(0); i < ws.RemovedCnt; i++ {
			c := ws.Removed[i]
			if ws.IsRemoved[c] == 0 {
				continue
			}
			bestR, bestPos, d1, d2, d3 := evaluateCustomerRegret(inst, sol, c)
			noise := (ws.NextFloat()*2.0 - 1.0) * noiseAmp
			regret3 := (d2 - d1) + (d3 - d1) + noise
			ws.RHeap.Data[ws.RHeap.LenN] = RegretItem{
				Cust:      c,
				BestRoute: bestR,
				BestPos:   bestPos,
				BestDelta: d1,
				Priority:  regret3 - 1e-4*d1,
			}
			ws.RHeap.LenN++
		}
		if ws.RHeap.LenN == 0 {
			break
		}
		heap.Init(&ws.RHeap)
		top := ws.RHeap.Data[0]
		insertCustomerIntoSolution(inst, sol, top.Cust, top.BestRoute, top.BestPos)
		ws.IsRemoved[top.Cust] = 0
		remaining--
	}

	sol.RecomputeAll(inst)
}
