package main

import (
	"encoding/binary"
	"sort"
)

var (
	gWS    SimWorkspace
	gPlans [4]UnrollPlan
)

func fnv1a64(h, v uint64) uint64 {
	h ^= v
	h *= 1099511628211
	return h
}

func buildKernel(kind KernelKind, seed int32) LoopNest {
	m := int32(15 + (seed & 7)) // non-power-of-two trip counts exercise epilogues!
	n := int32(19 + ((seed >> 3) & 7))
	nest := LoopNest{
		Kind:  kind,
		Outer: LoopRecurrence{Start: 0, Limit: m, Step: 1},
		Inner: LoopRecurrence{Start: 0, Limit: n, Step: 1},
	}
	switch kind {
	case KernelMatMulAccum:
		nest.BaseRegs = 4
		nest.AccumRegs = 2
		nest.HasReuse = true
		nest.NumRefs = 3
		nest.Refs[0] = AffineSCEV{ArrID: 0, IsWrite: true, OuterCoeff: MaxCols, InnerCoeff: 1, Offset: 0}
		nest.Refs[1] = AffineSCEV{ArrID: 1, IsWrite: false, OuterCoeff: MaxCols, InnerCoeff: 1, Offset: 0}
		nest.Refs[2] = AffineSCEV{ArrID: 2, IsWrite: false, OuterCoeff: 0, InnerCoeff: 1, Offset: 0}
	case KernelRowScaleReuse:
		nest.BaseRegs = 5
		nest.AccumRegs = 3
		nest.HasReuse = true
		nest.NumRefs = 3
		nest.Refs[0] = AffineSCEV{ArrID: 0, IsWrite: true, OuterCoeff: MaxCols, InnerCoeff: 1, Offset: 0}
		nest.Refs[1] = AffineSCEV{ArrID: 1, IsWrite: false, OuterCoeff: MaxCols, InnerCoeff: 1, Offset: 0}
		nest.Refs[2] = AffineSCEV{ArrID: 2, IsWrite: false, OuterCoeff: 0, InnerCoeff: 1, Offset: 0}
	case KernelStencil2D:
		nest.BaseRegs = 6
		nest.AccumRegs = 2
		nest.HasReuse = true
		nest.NumRefs = 4
		nest.Refs[0] = AffineSCEV{ArrID: 0, IsWrite: true, OuterCoeff: MaxCols, InnerCoeff: 1, Offset: 0}
		nest.Refs[1] = AffineSCEV{ArrID: 1, IsWrite: false, OuterCoeff: MaxCols, InnerCoeff: 1, Offset: 0}
		nest.Refs[2] = AffineSCEV{ArrID: 1, IsWrite: false, OuterCoeff: MaxCols, InnerCoeff: 1, Offset: 1}
		nest.Refs[3] = AffineSCEV{ArrID: 1, IsWrite: false, OuterCoeff: MaxCols, InnerCoeff: 1, Offset: MaxCols}
	case KernelAntiDepUnsafe:
		nest.BaseRegs = 4
		nest.AccumRegs = 2
		nest.HasReuse = false
		nest.NumRefs = 2
		nest.Refs[0] = AffineSCEV{ArrID: 0, IsWrite: true, OuterCoeff: MaxCols, InnerCoeff: 1, Offset: 0}
		// Out[i-1, j+1] relative to Out[i, j] => d_outer = +1, d_inner = -1!
		nest.Refs[1] = AffineSCEV{ArrID: 0, IsWrite: false, OuterCoeff: MaxCols, InnerCoeff: 1, Offset: -MaxCols + 1}
	}
	return nest
}

type PlanSlice []UnrollPlan

func (p PlanSlice) Len() int           { return len(p) }
func (p PlanSlice) Swap(i, j int)      { p[i], p[j] = p[j], p[i] }
func (p PlanSlice) Less(i, j int) bool { return p[i].OuterFactor*p[i].InnerFactor > p[j].OuterFactor*p[j].InnerFactor }

//go:export benchmark
func benchmark() uint64 {
	var h uint64 = 14695981039346656037
	var buf [8]byte

	for round := int32(0); round < 20; round++ {
		for k := 0; k < 4; k++ {
			kind := KernelKind(k)
			nest := buildKernel(kind, round*5+int32(k))
			plan := SelectUnrollPlan(&nest)
			gPlans[k] = plan

			// Safety & profitability invariants
			if kind == KernelAntiDepUnsafe && plan.Jammed {
				return 0xDEAD1000
			}
			if kind != KernelAntiDepUnsafe && (!plan.Jammed || !plan.SimdPacked) {
				return 0xDEAD2000 | uint64(k)
			}

			InitWorkspace(&gWS, 0x9e3779b97f4a7c15^uint64(round*17+int32(k)))
			RunOriginalNest(&gWS, &nest)
			RunUnrolledJammedNest(&gWS, &nest, plan)

			// Verify bit-for-bit output equivalence across entire workspace
			for idx := 0; idx < MaxRows*MaxCols; idx++ {
				if gWS.OutOrig[idx] != gWS.OutOpt[idx] {
					return 0xDEAD3000 | uint64(k)
				}
				h = fnv1a64(h, uint64(uint32(gWS.OutOpt[idx])))
			}

			packed := (uint64(plan.OuterFactor) << 40) | (uint64(plan.InnerFactor) << 32) |
				(uint64(plan.EstRegs) << 16) | uint64(plan.EpilogueO*31+plan.EpilogueI)
			binary.LittleEndian.PutUint64(buf[:], packed)
			h = fnv1a64(h, binary.BigEndian.Uint64(buf[:]))
		}
		sort.Sort(PlanSlice(gPlans[:]))
		h = fnv1a64(h, uint64(gPlans[0].OuterFactor*gPlans[0].InnerFactor))
	}

	return h
}

func main() {}
