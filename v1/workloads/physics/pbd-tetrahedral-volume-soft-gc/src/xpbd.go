package main

import "math"

func sqrt32(x float32) float32 {
	return float32(math.Sqrt(float64(x)))
}

func (m *TetMesh) solveEdgeConstraints(alphaTilde float32) {
	for e := 0; e < m.numEdges; e++ {
		a := m.edgeA[e]
		b := m.edgeB[e]
		wa := m.invMass[a]
		wb := m.invMass[b]
		wSum := wa + wb
		if wSum <= 0 {
			continue
		}
		d := vSub(m.pos[a], m.pos[b])
		len2 := vDot(d, d)
		if len2 < 1e-12 {
			continue
		}
		l := sqrt32(len2)
		c := l - m.restLen[e]
		dl := (-c - alphaTilde*m.lambdaEdge[e]) / (wSum + alphaTilde)
		m.lambdaEdge[e] += dl

		invL := dl / l
		grad := vScale(d, invL)
		if wa > 0 {
			m.pos[a] = vAdd(m.pos[a], vScale(grad, wa))
		}
		if wb > 0 {
			m.pos[b] = vSub(m.pos[b], vScale(grad, wb))
		}
	}
}

func (m *TetMesh) solveVolumeConstraints(alphaTilde float32) {
	for t := 0; t < m.numTets; t++ {
		idx := m.tetIdx[t]
		i0, i1, i2, i3 := idx[0], idx[1], idx[2], idx[3]
		w0, w1, w2, w3 := m.invMass[i0], m.invMass[i1], m.invMass[i2], m.invMass[i3]
		if w0+w1+w2+w3 <= 0 {
			continue
		}

		p0, p1, p2, p3 := m.pos[i0], m.pos[i1], m.pos[i2], m.pos[i3]

		// Exact XPBD tetrahedral volume gradients of C = (p1-p0)x(p2-p0).(p3-p0) - 6*V0
		g0 := vCross(vSub(p3, p1), vSub(p2, p1))
		g1 := vCross(vSub(p2, p0), vSub(p3, p0))
		g2 := vCross(vSub(p3, p0), vSub(p1, p0))
		g3 := vCross(vSub(p1, p0), vSub(p2, p0))

		denom := w0*vDot(g0, g0) + w1*vDot(g1, g1) + w2*vDot(g2, g2) + w3*vDot(g3, g3) + alphaTilde
		if denom < 1e-12 {
			continue
		}

		vol6 := vDot(vCross(vSub(p1, p0), vSub(p2, p0)), vSub(p3, p0))
		// Scale residual with restVol to stay well-conditioned
		c := vol6 - m.restVol6[t]
		dl := (-c - alphaTilde*m.lambdaVol[t]) / denom
		m.lambdaVol[t] += dl

		if w0 > 0 {
			m.pos[i0] = vAdd(p0, vScale(g0, dl*w0))
		}
		if w1 > 0 {
			m.pos[i1] = vAdd(p1, vScale(g1, dl*w1))
		}
		if w2 > 0 {
			m.pos[i2] = vAdd(p2, vScale(g2, dl*w2))
		}
		if w3 > 0 {
			m.pos[i3] = vAdd(p3, vScale(g3, dl*w3))
		}
	}
}

func (m *TetMesh) stepXPBD(dt float32, substeps, iters int) {
	subDt := dt / float32(substeps)
	invSubDt := 1.0 / subDt
	edgeAlpha := m.edgeComp / (subDt * subDt)
	volAlpha := m.volComp / (subDt * subDt)
	dampFactor := 1.0 - m.damping*subDt
	if dampFactor < 0.5 {
		dampFactor = 0.5
	}

	for s := 0; s < substeps; s++ {
		for i := 0; i < m.numVerts; i++ {
			if m.invMass[i] <= 0 {
				m.prevPos[i] = m.pos[i]
				continue
			}
			m.prevPos[i] = m.pos[i]
			m.vel[i].y += m.gravityY * subDt
			m.vel[i] = vScale(m.vel[i], dampFactor)
			m.pos[i] = vAdd(m.pos[i], vScale(m.vel[i], subDt))
		}

		for e := 0; e < m.numEdges; e++ {
			m.lambdaEdge[e] = 0
		}
		for t := 0; t < m.numTets; t++ {
			m.lambdaVol[t] = 0
		}

		for it := 0; it < iters; it++ {
			m.solveEdgeConstraints(edgeAlpha)
			m.solveVolumeConstraints(volAlpha)

			// Floor & optional compression ceiling collision projection
			for i := 0; i < m.numVerts; i++ {
				if m.invMass[i] <= 0 {
					continue
				}
				if m.pos[i].y < m.floorY {
					pen := m.floorY - m.pos[i].y
					m.pos[i].y = m.floorY
					// Tangential friction displacement clamp
					dx := m.pos[i].x - m.prevPos[i].x
					dz := m.pos[i].z - m.prevPos[i].z
					ds := sqrt32(dx*dx + dz*dz)
					maxSlip := m.friction * pen
					if ds > 1e-6 && ds > maxSlip {
						scale := (ds - maxSlip) / ds
						m.pos[i].x = m.prevPos[i].x + dx*scale
						m.pos[i].z = m.prevPos[i].z + dz*scale
					} else if ds <= maxSlip {
						m.pos[i].x = m.prevPos[i].x
						m.pos[i].z = m.prevPos[i].z
					}
				}
				if m.ceilActive && m.pos[i].y > m.ceilY {
					m.pos[i].y = m.ceilY
				}
			}
		}

		for i := 0; i < m.numVerts; i++ {
			if m.invMass[i] <= 0 {
				continue
			}
			m.vel[i] = vScale(vSub(m.pos[i], m.prevPos[i]), invSubDt)
		}
	}
}
