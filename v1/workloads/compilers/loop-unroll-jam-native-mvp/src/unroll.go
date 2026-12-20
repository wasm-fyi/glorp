package main

import "math/bits"

const (
	MaxRows = 32
	MaxCols = 32
	RegBudget = 16
)

type KernelKind uint8

const (
	KernelMatMulAccum KernelKind = iota
	KernelRowScaleReuse
	KernelStencil2D
	KernelAntiDepUnsafe // Has (d_outer=+1, d_inner=-1) -> Jam MUST be blocked!
)

type LoopNest struct {
	Kind       KernelKind
	Outer      LoopRecurrence
	Inner      LoopRecurrence
	BaseRegs   int32
	AccumRegs  int32
	HasReuse   bool
	Refs       [4]AffineSCEV
	NumRefs    int
}

type UnrollPlan struct {
	OuterFactor int32
	InnerFactor int32
	MainOuter   int32
	EpilogueO   int32
	MainInner   int32
	EpilogueI   int32
	EstRegs     int32
	SimdPacked  bool
	Jammed      bool
}

// SelectUnrollPlan chooses (uf_outer, uf_inner) bounded by register pressure and dependence legality.
func SelectUnrollPlan(nest *LoopNest) UnrollPlan {
	m := ComputeTripCount(nest.Outer)
	n := ComputeTripCount(nest.Inner)
	dep := CheckUnrollAndJamLegality(nest.Refs[:nest.NumRefs], m, n)

	bestOuter := int32(1)
	bestInner := int32(1)
	bestScore := int32(-1)
	bestRegs := nest.BaseRegs + nest.AccumRegs

	factors := [4]int32{1, 2, 4, 8}
	for _, uo := range factors {
		if uo > 1 && (!dep.JamLegal || uo > m) {
			continue
		}
		for _, ui := range factors {
			if ui > n {
				continue
			}
			// Register pressure model: base + uo*accum + simd lane temps
			simdBonus := int32(0)
			if dep.InnerSimdReady && ui >= 4 {
				simdBonus = 18
			}
			estRegs := nest.BaseRegs + uo*nest.AccumRegs + int32(bits.Len32(uint32(ui)))
			if estRegs > RegBudget {
				continue
			}
			reuseGain := int32(0)
			if nest.HasReuse && uo > 1 {
				reuseGain = (uo - 1) * 14
			}
			loopOvReduction := (uo - 1)*6 + (ui - 1)*4
			score := reuseGain + simdBonus + loopOvReduction - estRegs
			if score > bestScore {
				bestScore = score
				bestOuter = uo
				bestInner = ui
				bestRegs = estRegs
			}
		}
	}

	return UnrollPlan{
		OuterFactor: bestOuter,
		InnerFactor: bestInner,
		MainOuter:   m - (m % bestOuter),
		EpilogueO:   m % bestOuter,
		MainInner:   n - (n % bestInner),
		EpilogueI:   n % bestInner,
		EstRegs:     bestRegs,
		SimdPacked:  dep.InnerSimdReady && bestInner >= 4,
		Jammed:      bestOuter > 1,
	}
}

type SimWorkspace struct {
	A   [MaxRows * MaxCols]int32
	B   [MaxRows * MaxCols]int32
	OutOrig [MaxRows * MaxCols]int32
	OutOpt  [MaxRows * MaxCols]int32
}

func InitWorkspace(ws *SimWorkspace, seed uint64) {
	s := seed
	for i := 0; i < MaxRows*MaxCols; i++ {
		s += 0x9e3779b97f4a7c15
		z := (s ^ (s >> 30)) * 0xbf58476d1ce4e5b9
		z = (z ^ (z >> 27)) * 0x94d049bb133111eb
		z ^= z >> 31
		ws.A[i] = int32(int16(z & 0xFF)) - 64
		ws.B[i] = int32(int16((z >> 8) & 0xFF)) - 64
		ws.OutOrig[i] = int32(int16((z >> 16) & 0x7F))
	}
	// Bulk-memory copy (Wasm 2.0 memory.copy)
	copy(ws.OutOpt[:], ws.OutOrig[:])
}

func stepCell(kind KernelKind, a []int32, b []int32, out []int32, i, j, cols int32) {
	idx := int(i*cols + j)
	switch kind {
	case KernelMatMulAccum:
		// Out[i, j] += A[i, j] * B[0, j] (B[0, j] reused across jammed outer rows!)
		out[idx] += a[idx] * b[int(j)]
	case KernelRowScaleReuse:
		// Out[i, j] = Out[i, j] + A[i, j]*3 - B[0, j]
		out[idx] = out[idx] + a[idx]*3 - b[int(j)]
	case KernelStencil2D:
		// Out[i, j] = (A[i, j] + A[i, j+1] + A[i+1, j]) >> 1
		out[idx] = (a[idx] + a[idx+1] + a[idx+int(cols)]) >> 1
	case KernelAntiDepUnsafe:
		// Reads Out[i-1, j+1] while writing Out[i, j]: d_outer=+1, d_inner=-1!
		if i > 0 && j+1 < cols {
			out[idx] = out[int((i-1)*cols+j+1)] + a[idx]
		} else {
			out[idx] += a[idx]
		}
	}
}

func RunOriginalNest(ws *SimWorkspace, nest *LoopNest) {
	cols := int32(MaxCols)
	for i := nest.Outer.Start; i < nest.Outer.Limit; i += nest.Outer.Step {
		for j := nest.Inner.Start; j < nest.Inner.Limit; j += nest.Inner.Step {
			stepCell(nest.Kind, ws.A[:], ws.B[:], ws.OutOrig[:], i, j, cols)
		}
	}
}

// RunUnrolledJammedNest executes the transformed schedule:
// outer main loop unrolled by plan.OuterFactor and jammed over inner loop (unrolled by plan.InnerFactor),
// followed by inner and outer epilogue loops.
func RunUnrolledJammedNest(ws *SimWorkspace, nest *LoopNest, plan UnrollPlan) {
	cols := int32(MaxCols)
	uo := plan.OuterFactor
	ui := plan.InnerFactor
	sO := nest.Outer.Step
	sI := nest.Inner.Step

	outerMainEnd := nest.Outer.Start + plan.MainOuter*sO
	innerMainEnd := nest.Inner.Start + plan.MainInner*sI

	// Main unrolled-and-jammed outer loop
	for i := nest.Outer.Start; i < outerMainEnd; i += uo * sO {
		// Jammed inner main loop
		for j := nest.Inner.Start; j < innerMainEnd; j += ui * sI {
			for ku := int32(0); ku < uo; ku++ {
				ii := i + ku*sO
				for ki := int32(0); ki < ui; ki++ {
					stepCell(nest.Kind, ws.A[:], ws.B[:], ws.OutOpt[:], ii, j+ki*sI, cols)
				}
			}
		}
		// Inner epilogue for jammed rows
		for j := innerMainEnd; j < nest.Inner.Limit; j += sI {
			for ku := int32(0); ku < uo; ku++ {
				stepCell(nest.Kind, ws.A[:], ws.B[:], ws.OutOpt[:], i+ku*sO, j, cols)
			}
		}
	}

	// Outer epilogue loop
	for i := outerMainEnd; i < nest.Outer.Limit; i += sO {
		for j := nest.Inner.Start; j < nest.Inner.Limit; j += sI {
			stepCell(nest.Kind, ws.A[:], ws.B[:], ws.OutOpt[:], i, j, cols)
		}
	}
}
