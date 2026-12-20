package main

// AffineSCEV represents an induction expression {Base + OuterCoeff*i + InnerCoeff*j}.
type AffineSCEV struct {
	ArrID      int32
	IsWrite    bool
	OuterCoeff int32
	InnerCoeff int32
	Offset     int32
}

type LoopRecurrence struct {
	Start int32
	Limit int32
	Step  int32
}

// ComputeTripCount computes exact constant iteration count of {Start, +, Step} < Limit.
func ComputeTripCount(r LoopRecurrence) int32 {
	if r.Step <= 0 || r.Start >= r.Limit {
		return 0
	}
	span := r.Limit - r.Start
	return (span + r.Step - 1) / r.Step
}

type DepCheckResult struct {
	JamLegal        bool
	InnerSimdReady  bool
	MinOuterDist    int32
	ConflictCount   int32
}

// CheckUnrollAndJamLegality evaluates loop-carried dependence distance vectors (d_outer, d_inner)
// across all memory references in the inner loop body.
// Unroll-and-jam is illegal if any true/anti/output dependence has d_outer > 0 && d_inner < 0,
// because jamming outer iterations before advancing inner iterations would violate execution order.
func CheckUnrollAndJamLegality(refs []AffineSCEV, outerTrips, innerTrips int32) DepCheckResult {
	res := DepCheckResult{
		JamLegal:       true,
		InnerSimdReady: true,
		MinOuterDist:   0x7FFFFFFF,
	}
	if outerTrips <= 1 || innerTrips <= 0 {
		res.JamLegal = false
		res.InnerSimdReady = false
		return res
	}

	for a := 0; a < len(refs); a++ {
		ra := refs[a]
		if ra.InnerCoeff != 1 && ra.InnerCoeff != 0 {
			res.InnerSimdReady = false
		}
		for b := a; b < len(refs); b++ {
			rb := refs[b]
			if ra.ArrID != rb.ArrID || (!ra.IsWrite && !rb.IsWrite) {
				continue
			}
			// Check if identical affine coefficients admit a shifted distance vector
			if ra.OuterCoeff == rb.OuterCoeff && ra.InnerCoeff == rb.InnerCoeff {
				// Accesses collide when OuterCoeff*(i2 - i1) + InnerCoeff*(j2 - j1) == (ra.Offset - rb.Offset)
				diff := ra.Offset - rb.Offset
				if ra.OuterCoeff != 0 && ra.InnerCoeff != 0 {
					// Test small outer step d_o in [1..4] to find resulting d_i
					for do := int32(1); do <= 4 && do < outerTrips; do++ {
						rem := diff - ra.OuterCoeff*do
						if rem%ra.InnerCoeff == 0 {
							di := rem / ra.InnerCoeff
							if di > -innerTrips && di < innerTrips {
								if do < res.MinOuterDist {
									res.MinOuterDist = do
								}
								if di < 0 {
									res.JamLegal = false
									res.ConflictCount++
								}
							}
						}
					}
				} else if ra.OuterCoeff == 0 && ra.InnerCoeff != 0 {
					// Loop-invariant outer write vs inner access -> outer jam creates WAW across jammed inner bodies
					if ra.IsWrite && rb.IsWrite && diff == 0 {
						res.ConflictCount++
					}
				}
			} else if ra.OuterCoeff != rb.OuterCoeff || ra.InnerCoeff != rb.InnerCoeff {
				// Distinct affine slopes (e.g. transpose A[i][j] vs A[j][i]) inhibit SIMD & jam
				res.JamLegal = false
				res.InnerSimdReady = false
				res.ConflictCount++
			}
		}
	}
	return res
}
