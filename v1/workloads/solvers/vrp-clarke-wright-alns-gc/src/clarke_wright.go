package main

import (
	"math"
	"sort"
)

// BuildClarkeWright constructs an initial feasible CVRP solution via the
// Clarke-Wright Parallel Savings algorithm with shape parameter lambda,
// sorting all O(N^2) pairwise savings using Go stdlib sort.Sort.
func BuildClarkeWright(ws *VRPWorkspace, sol *Solution, lambda float64) {
	inst := &ws.Inst
	n := inst.NumCust
	capLim := inst.Capacity

	// 1. Initialize one dedicated route (0 -> i -> 0) per customer i = 1..n
	for i := int32(1); i <= n; i++ {
		rt := &ws.CWRoutes[i]
		rt.Nodes[0] = i
		rt.Len = 1
		rt.Load = inst.Customers[i].Demand
		rt.Cost = 2.0 * inst.dist(0, i)
		ws.CWRouteOf[i] = i
	}

	// 2. Populate pairwise savings s(i, j) = d(0, i) + d(0, j) - lambda * d(i, j)
	idx := 0
	for i := int32(1); i <= n; i++ {
		d0i := inst.dist(0, i)
		for j := i + 1; j <= n; j++ {
			sav := d0i + inst.dist(0, j) - lambda*inst.dist(i, j)
			if sav > 1e-9 {
				ws.Savings.Data[idx] = SavingsEntry{I: i, J: j, Saving: sav}
				idx++
			}
		}
	}
	ws.Savings.LenN = idx
	sort.Sort(&ws.Savings)

	// 3. Greedily merge route endpoints in descending savings order
	for k := 0; k < ws.Savings.LenN; k++ {
		e := ws.Savings.Data[k]
		ri := ws.CWRouteOf[e.I]
		rj := ws.CWRouteOf[e.J]
		if ri == rj || ri <= 0 || rj <= 0 {
			continue
		}

		rtI := &ws.CWRoutes[ri]
		rtJ := &ws.CWRoutes[rj]

		if rtI.Load+rtJ.Load > capLim {
			continue
		}
		if rtI.Len+rtJ.Len > MaxRouteLen {
			continue
		}

		// Check if e.I is an endpoint of rtI and e.J is an endpoint of rtJ
		iAtFront := rtI.Nodes[0] == e.I
		iAtBack := rtI.Nodes[rtI.Len-1] == e.I
		jAtFront := rtJ.Nodes[0] == e.J
		jAtBack := rtJ.Nodes[rtJ.Len-1] == e.J

		if (!iAtFront && !iAtBack) || (!jAtFront && !jAtBack) {
			continue
		}

		// Orient rtI so e.I is at the back, and rtJ so e.J is at the front
		if iAtFront && !iAtBack {
			reverseRouteNodes(rtI)
		}
		if jAtBack && !jAtFront {
			reverseRouteNodes(rtJ)
		}

		// Append rtJ onto rtI
		for p := int32(0); p < rtJ.Len; p++ {
			c := rtJ.Nodes[p]
			rtI.Nodes[rtI.Len] = c
			rtI.Len++
			ws.CWRouteOf[c] = ri
		}
		rtI.Load += rtJ.Load
		rtJ.Len = 0
		rtJ.Load = 0
	}

	// 4. Pack non-empty merged routes into Solution
	sol.Reset()
	for i := int32(1); i <= n; i++ {
		if ws.CWRoutes[i].Len > 0 && sol.NumRoutes < MaxRoutes {
			sol.Routes[sol.NumRoutes] = ws.CWRoutes[i]
			sol.NumRoutes++
		}
	}
	sol.RecomputeAll(inst)
}

func reverseRouteNodes(rt *Route) {
	l := int32(0)
	r := rt.Len - 1
	for l < r {
		rt.Nodes[l], rt.Nodes[r] = rt.Nodes[r], rt.Nodes[l]
		l++
		r--
	}
}

// VerifySolution strictly checks all CVRP invariants:
//  1. Every customer 1..NumCust is visited exactly once.
//  2. Every route load equals exact demand sum and <= Capacity.
//  3. Recomputed total Euclidean cost matches sol.TotalCost within 1e-5.
func VerifySolution(ws *VRPWorkspace, sol *Solution) bool {
	inst := &ws.Inst
	n := inst.NumCust
	for i := int32(0); i <= n; i++ {
		ws.SeenScratch[i] = 0
	}

	totalCost := 0.0
	visited := int32(0)

	for r := int32(0); r < sol.NumRoutes; r++ {
		rt := &sol.Routes[r]
		if rt.Len <= 0 || rt.Len > MaxRouteLen {
			return false
		}
		load := int32(0)
		prev := int32(0)
		rcost := 0.0
		for p := int32(0); p < rt.Len; p++ {
			c := rt.Nodes[p]
			if c < 1 || c > n {
				return false
			}
			if ws.SeenScratch[c] != 0 {
				return false
			}
			ws.SeenScratch[c] = 1
			visited++
			load += inst.Customers[c].Demand
			rcost += inst.dist(prev, c)
			prev = c
		}
		rcost += inst.dist(prev, 0)
		if load > inst.Capacity || load != rt.Load {
			return false
		}
		if math.Abs(rcost-rt.Cost) > 1e-5 {
			return false
		}
		totalCost += rcost
	}

	if visited != n {
		return false
	}
	if math.Abs(totalCost-sol.TotalCost) > 1e-4 {
		return false
	}
	return true
}
