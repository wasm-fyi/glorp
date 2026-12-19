package main

import (
	"math"
	"sort"
)

func removeCustomerFromSolution(ws *VRPWorkspace, sol *Solution, cust int32) {
	r := sol.CustRoute[cust]
	pos := sol.CustPos[cust]
	if r < 0 || pos < 0 {
		return
	}
	rt := &sol.Routes[r]
	for k := pos; k < rt.Len-1; k++ {
		nextC := rt.Nodes[k+1]
		rt.Nodes[k] = nextC
		sol.CustPos[nextC] = k
	}
	rt.Len--
	sol.CustRoute[cust] = -1
	sol.CustPos[cust] = -1
	ws.IsRemoved[cust] = 1
	ws.Removed[ws.RemovedCnt] = cust
	ws.RemovedCnt++
}

func resetRemovalBank(ws *VRPWorkspace) {
	ws.RemovedCnt = 0
	for i := int32(0); i <= ws.Inst.NumCust; i++ {
		ws.IsRemoved[i] = 0
	}
}

// DestroyShaw implements Ropke & Pisinger's Shaw Relatedness Removal:
// removes customers that are geographically close, have similar demands, and share routes.
func DestroyShaw(ws *VRPWorkspace, sol *Solution, q int32) {
	inst := &ws.Inst
	n := inst.NumCust
	resetRemovalBank(ws)

	// Pick random seed customer
	seed := 1 + ws.NextInt(n)
	removeCustomerFromSolution(ws, sol, seed)

	const (
		phiDist  = 9.0
		chiDem   = 3.0
		psiRoute = 2.0
		detPower = 6.0
	)

	for ws.RemovedCnt < q {
		refCust := ws.Removed[ws.NextInt(ws.RemovedCnt)]
		refRoute := ws.Current.CustRoute[refCust]
		refDem := float64(inst.Customers[refCust].Demand)

		cnt := 0
		for c := int32(1); c <= n; c++ {
			if ws.IsRemoved[c] != 0 {
				continue
			}
			dTerm := inst.dist(refCust, c) / inst.MaxDist
			qTerm := math.Abs(refDem-float64(inst.Customers[c].Demand)) / inst.MaxDemand
			rTerm := 1.0
			if ws.Current.CustRoute[c] == refRoute {
				rTerm = 0.0
			}
			score := phiDist*dTerm + chiDem*qTerm + psiRoute*rTerm
			ws.RankList.Data[cnt] = RankedCust{Cust: c, Score: score}
			cnt++
		}
		if cnt == 0 {
			break
		}
		ws.RankList.LenN = cnt
		sort.Sort(&ws.RankList)

		y := ws.NextFloat()
		pick := int(math.Pow(y, detPower) * float64(cnt))
		if pick >= cnt {
			pick = cnt - 1
		}
		removeCustomerFromSolution(ws, sol, ws.RankList.Data[pick].Cust)
	}
	sol.RecomputeAll(inst)
}

// DestroyWorst removes customers contributing the largest marginal detour savings.
func DestroyWorst(ws *VRPWorkspace, sol *Solution, q int32) {
	inst := &ws.Inst
	n := inst.NumCust
	resetRemovalBank(ws)

	const detPower = 5.0

	for ws.RemovedCnt < q {
		cnt := 0
		for c := int32(1); c <= n; c++ {
			if ws.IsRemoved[c] != 0 {
				continue
			}
			r := sol.CustRoute[c]
			pos := sol.CustPos[c]
			rt := &sol.Routes[r]
			prev := int32(0)
			if pos > 0 {
				prev = rt.Nodes[pos-1]
			}
			next := int32(0)
			if pos+1 < rt.Len {
				next = rt.Nodes[pos+1]
			}
			// Higher removal saving -> more expensive customer -> sort ascending on -saving
			saving := inst.dist(prev, c) + inst.dist(c, next) - inst.dist(prev, next)
			ws.RankList.Data[cnt] = RankedCust{Cust: c, Score: -saving}
			cnt++
		}
		if cnt == 0 {
			break
		}
		ws.RankList.LenN = cnt
		sort.Sort(&ws.RankList)

		y := ws.NextFloat()
		pick := int(math.Pow(y, detPower) * float64(cnt))
		if pick >= cnt {
			pick = cnt - 1
		}
		removeCustomerFromSolution(ws, sol, ws.RankList.Data[pick].Cust)
	}
	sol.RecomputeAll(inst)
}

// DestroyRandom removes q customers uniformly at random for search diversification.
func DestroyRandom(ws *VRPWorkspace, sol *Solution, q int32) {
	inst := &ws.Inst
	n := inst.NumCust
	resetRemovalBank(ws)

	for ws.RemovedCnt < q {
		c := 1 + ws.NextInt(n)
		if ws.IsRemoved[c] != 0 {
			continue
		}
		removeCustomerFromSolution(ws, sol, c)
	}
	sol.RecomputeAll(inst)
}

// DestroyClusterRoute strips a random route / spatial neighborhood to trigger major restructuring.
func DestroyClusterRoute(ws *VRPWorkspace, sol *Solution, q int32) {
	inst := &ws.Inst
	n := inst.NumCust
	resetRemovalBank(ws)

	// Pick a seed customer and remove its route peers first, then nearest geographic neighbors
	seed := 1 + ws.NextInt(n)
	seedRoute := sol.CustRoute[seed]
	if seedRoute >= 0 {
		rt := &sol.Routes[seedRoute]
		// Copy route customers into RankList before mutating
		cnt := 0
		for p := int32(0); p < rt.Len; p++ {
			c := rt.Nodes[p]
			ws.RankList.Data[cnt] = RankedCust{Cust: c, Score: inst.dist(seed, c)}
			cnt++
		}
		ws.RankList.LenN = cnt
		sort.Sort(&ws.RankList)
		for i := 0; i < cnt && ws.RemovedCnt < q; i++ {
			removeCustomerFromSolution(ws, sol, ws.RankList.Data[i].Cust)
		}
	}

	// Fill remaining removal quota with geographically nearest remaining customers to seed
	if ws.RemovedCnt < q {
		cnt := 0
		for c := int32(1); c <= n; c++ {
			if ws.IsRemoved[c] != 0 {
				continue
			}
			ws.RankList.Data[cnt] = RankedCust{Cust: c, Score: inst.dist(seed, c)}
			cnt++
		}
		ws.RankList.LenN = cnt
		sort.Sort(&ws.RankList)
		for i := 0; i < cnt && ws.RemovedCnt < q; i++ {
			removeCustomerFromSolution(ws, sol, ws.RankList.Data[i].Cust)
		}
	}

	sol.RecomputeAll(inst)
}
