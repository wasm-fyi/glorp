package main

import "math"

const (
	MaxCust      = 80
	MaxNodes     = MaxCust + 1 // node 0 = depot, 1..NumCust = customers
	MaxRoutes    = 32
	MaxRouteLen  = 48
	MaxSavings   = MaxCust * (MaxCust - 1) / 2
	NumDestroyOp = 4
	NumRepairOp  = 3
)

type Customer struct {
	X       float64
	Y       float64
	Demand  int32
	Cluster int32
}

type CVRPInstance struct {
	NumCust   int32
	Capacity  int32
	Customers [MaxNodes]Customer
	Dist      [MaxNodes * MaxNodes]float64
	MaxDist   float64
	MaxDemand float64
}

func (inst *CVRPInstance) dist(a, b int32) float64 {
	return inst.Dist[int(a)*MaxNodes+int(b)]
}

func (inst *CVRPInstance) PrecomputeDistances() {
	n := int(inst.NumCust)
	inst.MaxDist = 1.0
	inst.MaxDemand = 1.0
	for i := 1; i <= n; i++ {
		if float64(inst.Customers[i].Demand) > inst.MaxDemand {
			inst.MaxDemand = float64(inst.Customers[i].Demand)
		}
	}
	for i := 0; i <= n; i++ {
		xi, yi := inst.Customers[i].X, inst.Customers[i].Y
		for j := 0; j <= n; j++ {
			dx := xi - inst.Customers[j].X
			dy := yi - inst.Customers[j].Y
			d := math.Sqrt(dx*dx + dy*dy)
			inst.Dist[i*MaxNodes+j] = d
			if d > inst.MaxDist {
				inst.MaxDist = d
			}
		}
	}
}

type Route struct {
	Nodes [MaxRouteLen]int32
	Len   int32
	Load  int32
	Cost  float64
}

type Solution struct {
	Routes    [MaxRoutes]Route
	NumRoutes int32
	TotalCost float64
	CustRoute [MaxNodes]int32
	CustPos   [MaxNodes]int32
}

func (sol *Solution) Reset() {
	sol.NumRoutes = 0
	sol.TotalCost = 0.0
	for i := 0; i < MaxNodes; i++ {
		sol.CustRoute[i] = -1
		sol.CustPos[i] = -1
	}
}

func (sol *Solution) CopyFrom(src *Solution) {
	sol.NumRoutes = src.NumRoutes
	sol.TotalCost = src.TotalCost
	for r := int32(0); r < src.NumRoutes; r++ {
		sol.Routes[r] = src.Routes[r]
	}
	sol.CustRoute = src.CustRoute
	sol.CustPos = src.CustPos
}

func (sol *Solution) RecomputeRoute(inst *CVRPInstance, r int32) {
	rt := &sol.Routes[r]
	if rt.Len == 0 {
		rt.Load = 0
		rt.Cost = 0.0
		return
	}
	load := int32(0)
	cost := inst.dist(0, rt.Nodes[0])
	load += inst.Customers[rt.Nodes[0]].Demand
	sol.CustRoute[rt.Nodes[0]] = r
	sol.CustPos[rt.Nodes[0]] = 0
	for i := int32(1); i < rt.Len; i++ {
		u := rt.Nodes[i-1]
		v := rt.Nodes[i]
		cost += inst.dist(u, v)
		load += inst.Customers[v].Demand
		sol.CustRoute[v] = r
		sol.CustPos[v] = i
	}
	cost += inst.dist(rt.Nodes[rt.Len-1], 0)
	rt.Load = load
	rt.Cost = cost
}

func (sol *Solution) RecomputeAll(inst *CVRPInstance) {
	for i := 0; i < MaxNodes; i++ {
		sol.CustRoute[i] = -1
		sol.CustPos[i] = -1
	}
	// Compact out empty routes
	outR := int32(0)
	total := 0.0
	for r := int32(0); r < sol.NumRoutes; r++ {
		if sol.Routes[r].Len == 0 {
			continue
		}
		if outR != r {
			sol.Routes[outR] = sol.Routes[r]
		}
		sol.RecomputeRoute(inst, outR)
		total += sol.Routes[outR].Cost
		outR++
	}
	sol.NumRoutes = outR
	sol.TotalCost = total
}

// SavingsEntry for Clarke-Wright parallel savings, sorted via Go stdlib sort.Sort
type SavingsEntry struct {
	I      int32
	J      int32
	Saving float64
}

type SavingsList struct {
	Data [MaxSavings]SavingsEntry
	LenN int
}

func (s *SavingsList) Len() int { return s.LenN }
func (s *SavingsList) Less(i, j int) bool {
	if s.Data[i].Saving != s.Data[j].Saving {
		return s.Data[i].Saving > s.Data[j].Saving // descending
	}
	if s.Data[i].I != s.Data[j].I {
		return s.Data[i].I < s.Data[j].I
	}
	return s.Data[i].J < s.Data[j].J
}
func (s *SavingsList) Swap(i, j int) {
	s.Data[i], s.Data[j] = s.Data[j], s.Data[i]
}

// RankedCust for Shaw / Worst destroy sorting via Go stdlib sort.Sort
type RankedCust struct {
	Cust  int32
	Score float64
}

type RankedCustList struct {
	Data [MaxNodes]RankedCust
	LenN int
}

func (r *RankedCustList) Len() int { return r.LenN }
func (r *RankedCustList) Less(i, j int) bool {
	if r.Data[i].Score != r.Data[j].Score {
		return r.Data[i].Score < r.Data[j].Score // ascending (used by Shaw; Worst negates)
	}
	return r.Data[i].Cust < r.Data[j].Cust
}
func (r *RankedCustList) Swap(i, j int) {
	r.Data[i], r.Data[j] = r.Data[j], r.Data[i]
}

// RegretItem & RegretHeap implementing Go stdlib container/heap.Interface
type RegretItem struct {
	Cust      int32
	BestRoute int32
	BestPos   int32
	BestDelta float64
	Priority  float64 // max-heap on Priority (regret value or -bestDelta)
}

type RegretHeap struct {
	Data [MaxNodes]RegretItem
	LenN int
}

func (h *RegretHeap) Len() int { return h.LenN }
func (h *RegretHeap) Less(i, j int) bool {
	if h.Data[i].Priority != h.Data[j].Priority {
		return h.Data[i].Priority > h.Data[j].Priority // max-heap
	}
	return h.Data[i].Cust < h.Data[j].Cust
}
func (h *RegretHeap) Swap(i, j int) {
	h.Data[i], h.Data[j] = h.Data[j], h.Data[i]
}
func (h *RegretHeap) Push(x any) {
	// Not called via heap.Push to avoid interface boxing; we use custom push + heap.Fix/Init
}
func (h *RegretHeap) Pop() any {
	h.LenN--
	return h.Data[h.LenN]
}

type ALNSStats struct {
	InitCost         float64
	BestCost         float64
	Iterations       int32
	AcceptedBetter   int32
	AcceptedWorse    int32
	GlobalBestHits   int32
	LocalSearchMoves int32
	DestroyUsage     [NumDestroyOp]int32
	RepairUsage      [NumRepairOp]int32
}

type VRPWorkspace struct {
	Inst    CVRPInstance
	Current Solution
	Best    Solution
	Cand    Solution

	Savings  SavingsList
	RankList RankedCustList
	RHeap    RegretHeap

	// Unassigned bank during Destroy/Repair
	Removed     [MaxNodes]int32
	RemovedCnt  int32
	IsRemoved   [MaxNodes]uint8
	SeenScratch [MaxNodes]uint8

	// Clarke-Wright route merge working arrays
	CWRouteOf [MaxNodes]int32
	CWRoutes  [MaxNodes]Route

	// ALNS adaptive weights & segment scores
	DestroyWeight [NumDestroyOp]float64
	RepairWeight  [NumRepairOp]float64
	DestroyScore  [NumDestroyOp]float64
	RepairScore   [NumRepairOp]float64
	DestroyUses   [NumDestroyOp]int32
	RepairUses    [NumRepairOp]int32

	RNG   uint64
	Stats ALNSStats
}

func (ws *VRPWorkspace) NextU64() uint64 {
	ws.RNG += 0x9E3779B97F4A7C15
	z := ws.RNG
	z = (z ^ (z >> 30)) * 0xBF58476D1CE4E5B9
	z = (z ^ (z >> 27)) * 0x94D049BB133111EB
	return z ^ (z >> 31)
}

func (ws *VRPWorkspace) NextFloat() float64 {
	return float64(ws.NextU64()>>11) * (1.0 / 9007199254740992.0)
}

func (ws *VRPWorkspace) NextInt(n int32) int32 {
	if n <= 1 {
		return 0
	}
	return int32(ws.NextU64() % uint64(n))
}
