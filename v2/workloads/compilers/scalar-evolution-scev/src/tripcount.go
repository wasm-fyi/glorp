package main

type TripCountResult struct {
	Known      bool
	BackedgeTC int64 // number of times backedge is taken (loop body executes BackedgeTC times if entry checked at header)
	Wrapped    bool
	PtrSafe    bool
}

func ceilDivPos(num, den int64) int64 {
	if num <= 0 {
		return 0
	}
	return (num + den - 1) / den
}

// Solve exact backedge-taken trip count for loop `spec` given `params` and `outerIters`.
func ComputeTripCount(ctx *ScevContext, az *ScevAnalyzer, spec LoopSpec, outerIters []int64, params []int64) TripCountResult {
	exitScev := az.GetSCEV(spec.ExitVal)
	limitScev := az.GetSCEV(spec.LimitVal)
	limitVal := ctx.EvalAt(limitScev, outerIters, params)
	node := ctx.Nodes[exitScev]

	if node.Kind != ScevAddRec || node.LoopID != spec.LoopID {
		return TripCountResult{Known: false}
	}

	// Affine AddRec {start, +, step}
	if node.NumOps == 2 {
		start := ctx.EvalAt(node.Ops[0], outerIters, params)
		step := ctx.EvalAt(node.Ops[1], outerIters, params)

		switch spec.ExitPred {
		case PredSLT:
			if step > 0 {
				if start >= limitVal {
					return TripCountResult{Known: true, BackedgeTC: 0, PtrSafe: node.NSW}
				}
				btc := ceilDivPos(limitVal-start, step)
				// Check signed 32-bit overflow if width == 32 and !NSW
				wrapped := false
				if spec.Width == 32 && !node.NSW {
					last := start + btc*step
					if last > 0x7FFFFFFF {
						wrapped = true
					}
				}
				return TripCountResult{Known: true, BackedgeTC: btc, Wrapped: wrapped, PtrSafe: node.NSW && !wrapped}
			}
		case PredSGT:
			if step < 0 {
				if start <= limitVal {
					return TripCountResult{Known: true, BackedgeTC: 0, PtrSafe: node.NSW}
				}
				btc := ceilDivPos(start-limitVal, -step)
				return TripCountResult{Known: true, BackedgeTC: btc, PtrSafe: node.NSW}
			}
		case PredULT:
			uStart := uint64(start)
			uLimit := uint64(limitVal)
			uStep := uint64(step)
			if spec.Width == 32 {
				uStart = uint64(uint32(start))
				uLimit = uint64(uint32(limitVal))
				uStep = uint64(uint32(step))
			} else if spec.Width == 16 {
				uStart = uint64(uint16(start))
				uLimit = uint64(uint16(limitVal))
				uStep = uint64(uint16(step))
			}
			if uStep > 0 {
				if uStart >= uLimit {
					return TripCountResult{Known: true, BackedgeTC: 0, PtrSafe: node.NUW}
				}
				diff := uLimit - uStart
				btc := (diff + uStep - 1) / uStep
				mod := uint64(1) << uint(spec.Width)
				wrapped := spec.Width < 64 && (uStart+btc*uStep) >= mod
				return TripCountResult{Known: true, BackedgeTC: int64(btc), Wrapped: wrapped, PtrSafe: node.NUW && !wrapped}
			}
		case PredNE:
			if step != 0 {
				// Solve start + k * step == limitVal (exact modular or signed)
				if spec.Width == 16 {
					s16 := uint16(start)
					st16 := uint16(step)
					l16 := uint16(limitVal)
					var k int64
					cur := s16
					for k = 0; k < 65536; k++ {
						if cur == l16 {
							return TripCountResult{Known: true, BackedgeTC: k, Wrapped: (uint32(s16) + uint32(k)*uint32(st16)) >= 65536, PtrSafe: node.NUW}
						}
						cur += st16
					}
				} else {
					diff := limitVal - start
					if (step > 0 && diff >= 0 && diff%step == 0) || (step < 0 && diff <= 0 && (-diff)%(-step) == 0) {
						return TripCountResult{Known: true, BackedgeTC: diff / step, PtrSafe: node.NSW}
					}
				}
			}
		}
	}

	// Degree-2 or degree-3 monotonic polynomial AddRec {c0, +, c1, +, c2} < limit
	if node.NumOps >= 3 && spec.ExitPred == PredSLT {
		iters := make([]int64, len(outerIters))
		copy(iters, outerIters)
		// Binary search upper bound for monotonic increasing polynomial
		lo := int64(0)
		hi := int64(4096)
		for lo < hi {
			mid := lo + (hi-lo)/2
			iters[spec.LoopID] = mid
			v := ctx.EvalAt(exitScev, iters, params)
			if v < limitVal {
				lo = mid + 1
			} else {
				hi = mid
			}
		}
		return TripCountResult{Known: true, BackedgeTC: lo, PtrSafe: node.NSW}
	}

	return TripCountResult{Known: false}
}
