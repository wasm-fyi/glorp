package main

import "hash/fnv"

var (
	gCtx  ScevContext
	gProg LoopProgram
	gAz   ScevAnalyzer
)

func simLoopScalar(p *LoopProgram, valID int32, spec LoopSpec, params []int64) (int64, int64) {
	var vals [64]int64
	for i := int32(0); i < p.NumVals; i++ {
		if p.Vals[i].Op == IrConst {
			vals[i] = p.Vals[i].Const
		} else if p.Vals[i].Op == IrParam {
			vals[i] = params[p.Vals[i].Const]
		} else if p.Vals[i].Op == IrPhi {
			vals[i] = vals[p.Vals[i].Lhs]
		}
	}
	evalNonPhi := func() {
		for i := int32(0); i < p.NumVals; i++ {
			v := &p.Vals[i]
			switch v.Op {
			case IrAdd:
				vals[i] = vals[v.Lhs] + vals[v.Rhs]
			case IrSub:
				vals[i] = vals[v.Lhs] - vals[v.Rhs]
			case IrMul:
				vals[i] = vals[v.Lhs] * vals[v.Rhs]
			case IrSExt16:
				vals[i] = signExtendBits(vals[v.Lhs], 16)
			case IrZExt16:
				vals[i] = zeroExtendBits(vals[v.Lhs], 16)
			}
		}
	}

	evalNonPhi()
	var iters int64
	for iters = 0; iters < 65536; iters++ {
		cur := vals[spec.ExitVal]
		lim := vals[spec.LimitVal]
		cond := false
		switch spec.ExitPred {
		case PredSLT:
			cond = cur < lim
		case PredSGT:
			cond = cur > lim
		case PredULT:
			if spec.Width == 32 {
				cond = uint32(cur) < uint32(lim)
			} else if spec.Width == 16 {
				cond = uint16(cur) < uint16(lim)
			} else {
				cond = uint64(cur) < uint64(lim)
			}
		case PredNE:
			if spec.Width == 16 {
				cond = uint16(cur) != uint16(lim)
			} else {
				cond = cur != lim
			}
		}
		if !cond {
			break
		}
		var nextPhi [64]int64
		for i := int32(0); i < p.NumVals; i++ {
			if p.Vals[i].Op == IrPhi {
				v := vals[p.Vals[i].Rhs]
				if spec.Width == 16 {
					v = int64(uint16(v))
				}
				nextPhi[i] = v
			}
		}
		for i := int32(0); i < p.NumVals; i++ {
			if p.Vals[i].Op == IrPhi {
				vals[i] = nextPhi[i]
			}
		}
		evalNonPhi()
	}
	return iters, vals[valID]
}

//go:export benchmark
func benchmark() uint64 {
	h := fnv.New64a()
	var digest uint64 = 0xcbf29ce484222325

	mix := func(x uint64) {
		var b [8]byte
		b[0] = byte(x)
		b[1] = byte(x >> 8)
		b[2] = byte(x >> 16)
		b[3] = byte(x >> 24)
		b[4] = byte(x >> 32)
		b[5] = byte(x >> 40)
		b[6] = byte(x >> 48)
		b[7] = byte(x >> 56)
		_, _ = h.Write(b[:])
	}

	// Case 1: Strided signed affine AddRec + sign-extended GEP offset:
	// i = {3, +, 5}, ptr = base + sext16(i) * 4, i < N
	for trial := 0; trial < 5; trial++ {
		gCtx.Reset()
		gProg.Reset()
		base := gProg.AddParam(0)
		limit := gProg.AddParam(1)
		c3 := gProg.AddConst(3)
		c5 := gProg.AddConst(5)
		c4 := gProg.AddConst(4)
		iPhi := gProg.AddPhi(0, c3)
		iNext := gProg.AddBin(IrAdd, iPhi, c5, true, true)
		gProg.SetPhiBackedge(iPhi, iNext, true, true)
		extI := gProg.AddExt(IrSExt16, iPhi)
		scaled := gProg.AddBin(IrMul, extI, c4, true, true)
		ptr := gProg.AddBin(IrAdd, base, scaled, true, true)

		spec := LoopSpec{LoopID: 0, ExitVal: iPhi, ExitPred: PredSLT, LimitVal: limit, Width: 32}
		gAz.Init(&gCtx, &gProg)
		ptrScev := gAz.GetSCEV(ptr)

		params := []int64{4096, int64(25 + trial*17)}
		iters := []int64{0}
		tc := ComputeTripCount(&gCtx, &gAz, spec, iters, params)
		if !tc.Known {
			return 0xDEAD0001
		}
		iters[0] = tc.BackedgeTC
		closedPtr := gCtx.EvalAt(ptrScev, iters, params)
		simTC, simPtr := simLoopScalar(&gProg, ptr, spec, params)
		if simTC != tc.BackedgeTC || simPtr != closedPtr {
			return 0xDEAD0002
		}
		mix(uint64(tc.BackedgeTC))
		mix(uint64(closedPtr))
		mix(gCtx.HashNode(ptrScev))
	}

	// Case 2: Countdown signed loop: i = {N, +, -3}, i > 4, paired with affine accumulator
	for trial := 0; trial < 4; trial++ {
		gCtx.Reset()
		gProg.Reset()
		nParam := gProg.AddParam(0)
		lim := gProg.AddConst(4)
		cNeg3 := gProg.AddConst(-3)
		c7 := gProg.AddConst(7)
		c11 := gProg.AddConst(11)
		iPhi := gProg.AddPhi(0, nParam)
		iNext := gProg.AddBin(IrAdd, iPhi, cNeg3, true, false)
		gProg.SetPhiBackedge(iPhi, iNext, true, false)

		accPhi := gProg.AddPhi(0, c7)
		accNext := gProg.AddBin(IrAdd, accPhi, c11, true, true)
		gProg.SetPhiBackedge(accPhi, accNext, true, true)

		spec := LoopSpec{LoopID: 0, ExitVal: iPhi, ExitPred: PredSGT, LimitVal: lim, Width: 32}
		gAz.Init(&gCtx, &gProg)
		accScev := gAz.GetSCEV(accPhi)

		params := []int64{int64(37 + trial*19)}
		iters := []int64{0}
		tc := ComputeTripCount(&gCtx, &gAz, spec, iters, params)
		if !tc.Known {
			return 0xDEAD0003
		}
		iters[0] = tc.BackedgeTC
		closedAcc := gCtx.EvalAt(accScev, iters, params)
		simTC, simAcc := simLoopScalar(&gProg, accPhi, spec, params)
		if simTC != tc.BackedgeTC || simAcc != closedAcc {
			return 0xDEAD0004
		}
		mix(uint64(tc.BackedgeTC))
		mix(uint64(closedAcc))
	}

	// Case 3: Coupled quadratic recurrence {0, +, 2, +, 3} + product of two affine AddRecs!
	for trial := 0; trial < 5; trial++ {
		gCtx.Reset()
		gProg.Reset()
		lim := gProg.AddParam(0)
		c0 := gProg.AddConst(0)
		c2 := gProg.AddConst(2)
		c3 := gProg.AddConst(3)
		c5 := gProg.AddConst(5)

		iPhi := gProg.AddPhi(0, c0)
		iNext := gProg.AddBin(IrAdd, iPhi, c3, true, true)
		gProg.SetPhiBackedge(iPhi, iNext, true, true)

		// step = {2, +, 3}: c2 + iPhi
		step := gProg.AddBin(IrAdd, c2, iPhi, true, true)
		qPhi := gProg.AddPhi(0, c0)
		qNext := gProg.AddBin(IrAdd, qPhi, step, true, true)
		gProg.SetPhiBackedge(qPhi, qNext, true, true)

		// Also build product (iPhi + 5) * (qStep):
		ip5 := gProg.AddBin(IrAdd, iPhi, c5, true, true)
		prod := gProg.AddBin(IrMul, ip5, step, true, true)
		combo := gProg.AddBin(IrAdd, qPhi, prod, true, true)

		spec := LoopSpec{LoopID: 0, ExitVal: qPhi, ExitPred: PredSLT, LimitVal: lim, Width: 64}
		gAz.Init(&gCtx, &gProg)
		comboScev := gAz.GetSCEV(combo)

		params := []int64{int64(250 + trial*400)}
		iters := []int64{0}
		tc := ComputeTripCount(&gCtx, &gAz, spec, iters, params)
		if !tc.Known {
			return 0xDEAD0005
		}
		iters[0] = tc.BackedgeTC
		closedVal := gCtx.EvalAt(comboScev, iters, params)
		simTC, simVal := simLoopScalar(&gProg, combo, spec, params)
		if simTC != tc.BackedgeTC || simVal != closedVal {
			return 0xDEAD0006
		}
		mix(uint64(tc.BackedgeTC))
		mix(uint64(closedVal))
		mix(gCtx.HashNode(comboScev))
	}

	// Case 4: 16-bit unsigned wrap-around equality loop: u16 i = 0; while (i != target) i += 3
	wrapTargets := [4]int64{1, 2, 4, 5}
	for trial := 0; trial < 4; trial++ {
		gCtx.Reset()
		gProg.Reset()
		target := gProg.AddParam(0)
		c0 := gProg.AddConst(0)
		c3 := gProg.AddConst(3)
		iPhi := gProg.AddPhi(0, c0)
		iNext := gProg.AddBin(IrAdd, iPhi, c3, false, false)
		gProg.SetPhiBackedge(iPhi, iNext, false, false)

		spec := LoopSpec{LoopID: 0, ExitVal: iPhi, ExitPred: PredNE, LimitVal: target, Width: 16}
		gAz.Init(&gCtx, &gProg)
		params := []int64{wrapTargets[trial]} // non-multiples of 3 force 16-bit modular wrap (3 * k == target mod 65536)!
		iters := []int64{0}
		tc := ComputeTripCount(&gCtx, &gAz, spec, iters, params)
		if !tc.Known || !tc.Wrapped {
			return 0xDEAD0007
		}
		simTC, _ := simLoopScalar(&gProg, iPhi, spec, params)
		if simTC != tc.BackedgeTC {
			return 0xDEAD0008
		}
		mix(uint64(tc.BackedgeTC))
	}

	digest ^= h.Sum64()
	return digest
}
