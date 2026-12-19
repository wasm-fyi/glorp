package main

import (
	"encoding/binary"
	"hash/fnv"
	"math"
)

func nodeVolt(sol *[maxMNA]float64, n int) float64 {
	if n <= 0 {
		return 0.0
	}
	return sol[n-1]
}

// solveNewtonStep solves one nonlinear MNA equilibrium (either DC OP if dt <= 0 or trapezoidal transient step).
func solveNewtonStep(c *Circuit, s *MNASolver, t, dt float64, isDC bool, maxIter int) bool {
	n := c.mnaSize
	for iter := 0; iter < maxIter; iter++ {
		s.zeroSystem(n)

		// 1. Stamp precompiled sparse linear stamps
		for i := 0; i < c.numLin; i++ {
			st := c.linStamps[i]
			s.mat[st.row][st.col] += st.val
		}

		// 2. Stamp independent voltage & current sources
		for i := 0; i < c.numVSrc; i++ {
			vs := &c.vsources[i]
			v := evalVSource(vs, t)
			if isDC && vs.waveKind != waveDC && vs.waveKind != wavePulse {
				v = vs.dc
			}
			s.rhs[vs.branchIdx] = v
		}
		for i := 0; i < c.numISrc; i++ {
			is := &c.isources[i]
			val := is.dc + is.amp*math.Sin(2.0*math.Pi*is.freq*t)
			s.stampCurrentSource(is.nPos, is.nNeg, val)
		}

		// 3. Stamp reactive elements via trapezoidal integration (if transient)
		if !isDC && dt > 0.0 {
			for i := 0; i < c.numCaps; i++ {
				cp := &c.caps[i]
				geq := (2.0 * cp.c) / dt
				ieq := geq*cp.prevV + cp.prevI
				s.stampConductance(cp.n1, cp.n2, geq)
				// Companion: i_{n+1} = geq*v_{n+1} - ieq -> enters n2, leaves n1
				s.stampCurrentSource(cp.n1, cp.n2, -ieq)
			}
			for i := 0; i < c.numInds; i++ {
				ind := &c.inds[i]
				req := (2.0 * ind.l) / dt
				veq := -(ind.prevV + req*ind.prevI)
				s.stampMatrix(ind.branchIdx, ind.branchIdx, -req)
				s.rhs[ind.branchIdx] += veq
			}
		} else {
			// DC OP: capacitors open (Gmin only), inductors shorted (0V branch)
			for i := 0; i < c.numCaps; i++ {
				cp := &c.caps[i]
				s.stampConductance(cp.n1, cp.n2, 1e-11)
			}
		}

		// 4. Stamp nonlinear Shockley diodes
		for i := 0; i < c.numDiodes; i++ {
			d := &c.diodes[i]
			vdRaw := nodeVolt(&s.x0, d.nA) - nodeVolt(&s.x0, d.nC)
			vcrit := d.nVt * math.Log(d.nVt/(1.41421356*d.is))
			vd := vdRaw
			if iter > 0 {
				vd = pnjLim(vdRaw, d.oldVd, d.nVt, vcrit)
			}
			d.oldVd = vd
			id, gd := diodeEval(d, vd)
			ieq := id - gd*vd
			s.stampConductance(d.nA, d.nC, gd)
			s.stampCurrentSource(d.nA, d.nC, ieq)
		}

		// 5. Stamp nonlinear Level-1 MOSFETs (linearized companion model)
		for i := 0; i < c.numMosfets; i++ {
			m := &c.mosfets[i]
			vD := nodeVolt(&s.x0, m.nD)
			vG := nodeVolt(&s.x0, m.nG)
			vS := nodeVolt(&s.x0, m.nS)
			effD, effS, vgs, vds, ids, gm, gds := mosfetEval(m, vD, vG, vS)
			if iter > 0 {
				vgsLim := vgs
				if m.isPMOS {
					vgsLim = -fetLim(-vgs, -m.oldVgs, m.vth)
				} else {
					vgsLim = fetLim(vgs, m.oldVgs, m.vth)
				}
				if vgsLim != vgs {
					if effS == m.nS {
						vG = vS + vgsLim
					} else {
						vG = vD + vgsLim
					}
					effD, effS, vgs, vds, ids, gm, gds = mosfetEval(m, vD, vG, vS)
				}
			}
			m.oldVgs = vgs
			m.oldVds = vds

			ieq := ids - gm*vgs - gds*vds
			s.stampConductance(effD, effS, gds)
			if effD > 0 {
				if m.nG > 0 {
					s.mat[effD-1][m.nG-1] += gm
				}
				if effS > 0 {
					s.mat[effD-1][effS-1] -= gm
				}
			}
			if effS > 0 {
				if m.nG > 0 {
					s.mat[effS-1][m.nG-1] -= gm
				}
				if effS > 0 {
					s.mat[effS-1][effS-1] += gm
				}
			}
			s.stampCurrentSource(effD, effS, ieq)
		}

		if !s.solveLU() {
			return false
		}

		maxDiff := 0.0
		for i := 0; i < n; i++ {
			diff := math.Abs(s.sol[i] - s.x0[i])
			if diff > maxDiff {
				maxDiff = diff
			}
			s.x0[i] = s.sol[i]
		}
		if maxDiff < 1e-7 && iter >= 1 {
			return true
		}
	}
	return true
}

func runTransient(c *Circuit, s *MNASolver, tStop, dt float64, hashSeed uint64) (uint64, bool) {
	c.compileLinearStamps()
	for i := 0; i < c.mnaSize; i++ {
		s.x0[i] = 0.0
		s.sol[i] = 0.0
	}
	for i := 0; i < c.numDiodes; i++ {
		c.diodes[i].oldVd = 0.6
	}
	for i := 0; i < c.numMosfets; i++ {
		c.mosfets[i].oldVgs = 0.0
		c.mosfets[i].oldVds = 0.0
	}

	// DC Operating Point
	if !solveNewtonStep(c, s, 0.0, 0.0, true, 60) {
		return 0, false
	}

	// Initialize capacitor/inductor history from DC OP (or explicit IC)
	for i := 0; i < c.numCaps; i++ {
		cp := &c.caps[i]
		if cp.ic != 0.0 {
			cp.prevV = cp.ic
		} else {
			cp.prevV = nodeVolt(&s.sol, cp.n1) - nodeVolt(&s.sol, cp.n2)
		}
		cp.prevI = 0.0
	}
	for i := 0; i < c.numInds; i++ {
		ind := &c.inds[i]
		ind.prevV = nodeVolt(&s.sol, ind.n1) - nodeVolt(&s.sol, ind.n2)
		ind.prevI = s.sol[ind.branchIdx]
	}

	h := fnv.New64a()
	var buf [8]byte
	binary.LittleEndian.PutUint64(buf[:], hashSeed)
	h.Write(buf[:])

	steps := int(math.Round(tStop / dt))
	for step := 1; step <= steps; step++ {
		t := float64(step) * dt
		if !solveNewtonStep(c, s, t, dt, false, 45) {
			return 0, false
		}

		// Update trapezoidal companion states
		for i := 0; i < c.numCaps; i++ {
			cp := &c.caps[i]
			vNew := nodeVolt(&s.sol, cp.n1) - nodeVolt(&s.sol, cp.n2)
			geq := (2.0 * cp.c) / dt
			iNew := geq*(vNew-cp.prevV) - cp.prevI
			cp.prevV = vNew
			cp.prevI = iNew
		}
		for i := 0; i < c.numInds; i++ {
			ind := &c.inds[i]
			vNew := nodeVolt(&s.sol, ind.n1) - nodeVolt(&s.sol, ind.n2)
			iNew := s.sol[ind.branchIdx]
			ind.prevV = vNew
			ind.prevI = iNew
		}

		// Sample node voltages periodically into hash
		if (step & 3) == 0 {
			for i := 0; i < c.numNodes; i++ {
				q := int64(math.Round(s.sol[i] * 100000.0))
				binary.LittleEndian.PutUint64(buf[:], uint64(q))
				h.Write(buf[:])
			}
		}
	}

	return h.Sum64(), true
}
