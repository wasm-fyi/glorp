package main

import "math"

const (
	MaxClipVerts  = 24
	MaxCandidates = 48
	MaxManifold   = 8
	MaxBodies     = 8
)

type ContactPoint struct {
	Pos    Vec3
	Normal Vec3
	Depth  float64
}

type ContactManifold struct {
	Count  int
	Points [MaxManifold]ContactPoint
}

// ContactWorkspace holds all scratch arrays in static storage so TinyGo never heap-allocates.
type ContactWorkspace struct {
	PolyA     [MaxClipVerts]Vec3
	PolyB     [MaxClipVerts]Vec3
	Cands     [MaxCandidates]ContactPoint
	Used      [MaxCandidates]bool
	NormalAcc [MaxBodies][MaxManifold]float64
	CandCount int
	Manifolds [MaxBodies]ContactManifold
}

func (ws *ContactWorkspace) addCand(pos, normal Vec3, depth float64) {
	if depth < -1e-4 {
		return
	}
	if depth < 0.0 {
		depth = 0.0
	}
	for i := 0; i < ws.CandCount; i++ {
		d := vSub(ws.Cands[i].Pos, pos)
		if vLenSq(d) < 1e-8 {
			if depth > ws.Cands[i].Depth {
				ws.Cands[i].Depth = depth
				ws.Cands[i].Normal = normal
			}
			return
		}
	}
	if ws.CandCount < MaxCandidates {
		ws.Cands[ws.CandCount] = ContactPoint{Pos: pos, Normal: normal, Depth: depth}
		ws.CandCount++
	}
}

// clipPolyPlane clips PolyA[0..nIn-1] against half-space dot(p, planeN) <= planeD into PolyB.
func (ws *ContactWorkspace) clipPolyPlane(nIn int, planeN Vec3, planeD float64) int {
	if nIn <= 0 {
		return 0
	}
	nOut := 0
	prev := ws.PolyA[nIn-1]
	prevDist := vDot(prev, planeN) - planeD
	for i := 0; i < nIn; i++ {
		curr := ws.PolyA[i]
		currDist := vDot(curr, planeN) - planeD
		if currDist <= 1e-7 {
			if prevDist > 1e-7 {
				t := prevDist / (prevDist - currDist)
				if nOut < MaxClipVerts {
					ws.PolyB[nOut] = vAdd(prev, vScale(vSub(curr, prev), t))
					nOut++
				}
			}
			if nOut < MaxClipVerts {
				ws.PolyB[nOut] = curr
				nOut++
			}
		} else if prevDist <= 1e-7 {
			t := prevDist / (prevDist - currDist)
			if nOut < MaxClipVerts {
				ws.PolyB[nOut] = vAdd(prev, vScale(vSub(curr, prev), t))
				nOut++
			}
		}
		prev = curr
		prevDist = currDist
	}
	for i := 0; i < nOut; i++ {
		ws.PolyA[i] = ws.PolyB[i]
	}
	return nOut
}

func (ws *ContactWorkspace) collideHullWithTriangle(b *RigidBody, a, bTri, c Vec3, edgeSlop float64) {
	e0 := vSub(bTri, a)
	e1 := vSub(c, bTri)
	e2 := vSub(a, c)
	triN := vNorm(vCross(e0, vSub(c, a)))
	if triN.Y < 0 {
		triN = vScale(triN, -1.0)
	}
	triD := vDot(triN, a)

	// Fast support rejection along triN
	minProj := 1e30
	for i := 0; i < b.Hull.NumVerts; i++ {
		d := vDot(b.WorldVerts[i], triN) - triD
		if d < minProj {
			minProj = d
		}
	}
	if minProj > 1e-3 {
		return
	}

	// 1. Find most anti-parallel hull face to triN and clip it against triangle's 3 Voronoi edge planes.
	bestFace := 0
	bestDot := 1e30
	for f := 0; f < b.Hull.NumFaces; f++ {
		dot := vDot(b.WorldNormals[f], triN)
		if dot < bestDot {
			bestDot = dot
			bestFace = f
		}
	}

	hfFace := &b.Hull.Faces[bestFace]
	nPoly := hfFace.NumVerts
	for i := 0; i < nPoly; i++ {
		ws.PolyA[i] = b.WorldVerts[hfFace.Idx[i]]
	}

	// Outward edge planes perpendicular to triN
	en0 := vNorm(vCross(e0, triN))
	if vDot(en0, vSub(c, a)) > 0 {
		en0 = vScale(en0, -1.0)
	}
	en1 := vNorm(vCross(e1, triN))
	if vDot(en1, vSub(a, bTri)) > 0 {
		en1 = vScale(en1, -1.0)
	}
	en2 := vNorm(vCross(e2, triN))
	if vDot(en2, vSub(bTri, c)) > 0 {
		en2 = vScale(en2, -1.0)
	}

	nPoly = ws.clipPolyPlane(nPoly, en0, vDot(en0, a)+edgeSlop)
	nPoly = ws.clipPolyPlane(nPoly, en1, vDot(en1, bTri)+edgeSlop)
	nPoly = ws.clipPolyPlane(nPoly, en2, vDot(en2, c)+edgeSlop)

	for i := 0; i < nPoly; i++ {
		p := ws.PolyA[i]
		depth := triD - vDot(p, triN)
		if depth >= -1e-4 {
			// Barycentric check for internal-edge smoothing / anti-snag clamping
			u, v, w, ok := BarycentricXZ(p.X, p.Z, a, bTri, c)
			useN := triN
			if ok && (u < 0.015 || v < 0.015 || w < 0.015) && triN.Y > 0.7 {
				// Slightly bias near-seam horizontal normal to prevent snagging on flat/gentle seams
				useN = vNorm(Vec3{triN.X * 0.85, triN.Y, triN.Z * 0.85})
			}
			ws.addCand(p, useN, depth)
		}
	}

	// 2. Barycentric hull-vertex check inside triangle (covers tilted vertices not on incident face)
	for i := 0; i < b.Hull.NumVerts; i++ {
		vPos := b.WorldVerts[i]
		depth := triD - vDot(vPos, triN)
		if depth >= -1e-4 {
			u, v, w, ok := BarycentricXZ(vPos.X, vPos.Z, a, bTri, c)
			if ok && u >= -1e-3 && v >= -1e-3 && w >= -1e-3 {
				ws.addCand(vPos, triN, depth)
			}
		}
	}

	// 3. Triangle vertices inside convex hull (covers sharp terrain ridges poking hull bottom)
	triVerts := [3]Vec3{a, bTri, c}
	for t := 0; t < 3; t++ {
		tv := triVerts[t]
		if tv.X < b.AabbMin.X-1e-3 || tv.X > b.AabbMax.X+1e-3 ||
			tv.Y < b.AabbMin.Y-1e-3 || tv.Y > b.AabbMax.Y+1e-3 ||
			tv.Z < b.AabbMin.Z-1e-3 || tv.Z > b.AabbMax.Z+1e-3 {
			continue
		}
		inside := true
		minPen := 1e30
		for f := 0; f < b.Hull.NumFaces; f++ {
			pen := b.WorldFaceD[f] - vDot(tv, b.WorldNormals[f])
			if pen < -1e-4 {
				inside = false
				break
			}
			if pen < minPen {
				minPen = pen
			}
		}
		if inside && minPen > 0.0 && minPen < 0.5 {
			ws.addCand(tv, triN, minPen)
		}
	}
}

func (ws *ContactWorkspace) GenerateContacts(hf *Heightfield, b *RigidBody, outIdx int) int {
	b.UpdateWorldBounds()
	ws.CandCount = 0

	// Query ONLY overlapped heightfield grid cells using world AABB
	ix0 := int(math.Floor((b.AabbMin.X - hf.OriginX) / hf.CellSize))
	ix1 := int(math.Floor((b.AabbMax.X - hf.OriginX) / hf.CellSize))
	iz0 := int(math.Floor((b.AabbMin.Z - hf.OriginZ) / hf.CellSize))
	iz1 := int(math.Floor((b.AabbMax.Z - hf.OriginZ) / hf.CellSize))

	if ix0 < 0 {
		ix0 = 0
	}
	if iz0 < 0 {
		iz0 = 0
	}
	if ix1 >= GridN-1 {
		ix1 = GridN - 2
	}
	if iz1 >= GridN-1 {
		iz1 = GridN - 2
	}

	for iz := iz0; iz <= iz1; iz++ {
		for ix := ix0; ix <= ix1; ix++ {
			a0, b0, c0, a1, b1, c1 := hf.GetCellTriangles(ix, iz)
			ws.collideHullWithTriangle(b, a0, b0, c0, 1e-4)
			ws.collideHullWithTriangle(b, a1, b1, c1, 1e-4)
		}
	}

	m := &ws.Manifolds[outIdx]
	if ws.CandCount <= MaxManifold {
		m.Count = ws.CandCount
		for i := 0; i < ws.CandCount; i++ {
			m.Points[i] = ws.Cands[i]
		}
		return m.Count
	}

	// Reduce to MaxManifold points maximizing depth + spatial spread
	for i := 0; i < ws.CandCount; i++ {
		ws.Used[i] = false
	}
	best := 0
	for i := 1; i < ws.CandCount; i++ {
		if ws.Cands[i].Depth > ws.Cands[best].Depth {
			best = i
		}
	}
	m.Count = 0
	for m.Count < MaxManifold {
		ws.Used[best] = true
		m.Points[m.Count] = ws.Cands[best]
		m.Count++
		if m.Count >= MaxManifold {
			break
		}
		next := -1
		bestScore := -1.0
		for i := 0; i < ws.CandCount; i++ {
			if ws.Used[i] {
				continue
			}
			minD2 := 1e30
			for j := 0; j < m.Count; j++ {
				d2 := vLenSq(vSub(ws.Cands[i].Pos, m.Points[j].Pos))
				if d2 < minD2 {
					minD2 = d2
				}
			}
			score := minD2 + 0.05*ws.Cands[i].Depth
			if score > bestScore {
				bestScore = score
				next = i
			}
		}
		if next < 0 {
			break
		}
		best = next
	}
	return m.Count
}

func worldInvInertiaMul(b *RigidBody, v Vec3) Vec3 {
	// R * diag(InvInertiaB) * R^T * v
	rtv := Vec3{
		X: b.Rot.M[0]*v.X + b.Rot.M[3]*v.Y + b.Rot.M[6]*v.Z,
		Y: b.Rot.M[1]*v.X + b.Rot.M[4]*v.Y + b.Rot.M[7]*v.Z,
		Z: b.Rot.M[2]*v.X + b.Rot.M[5]*v.Y + b.Rot.M[8]*v.Z,
	}
	scaled := Vec3{
		X: rtv.X * b.InvInertiaB.X,
		Y: rtv.Y * b.InvInertiaB.Y,
		Z: rtv.Z * b.InvInertiaB.Z,
	}
	return Mat3MulVec(&b.Rot, scaled)
}

func (ws *ContactWorkspace) StepBodies(hf *Heightfield, bodies *[MaxBodies]RigidBody, nBodies int, dt float64, friction float64) {
	gravity := Vec3{0, -9.81, 0}
	for i := 0; i < nBodies; i++ {
		b := &bodies[i]
		b.Vel = vAdd(b.Vel, vScale(gravity, dt))
		ws.GenerateContacts(hf, b, i)
	}

	// Sequential impulse contact solver (10 PGS iterations)
	for i := 0; i < nBodies; i++ {
		for j := 0; j < MaxManifold; j++ {
			ws.NormalAcc[i][j] = 0.0
		}
	}
	invDt := 1.0 / dt
	for iter := 0; iter < 10; iter++ {
		for bi := 0; bi < nBodies; bi++ {
			b := &bodies[bi]
			m := &ws.Manifolds[bi]
			for ci := 0; ci < m.Count; ci++ {
				cp := &m.Points[ci]
				r := vSub(cp.Pos, b.Pos)
				vPt := vAdd(b.Vel, vCross(b.Omega, r))

				// Normal impulse with Baumgarte slop
				vn := vDot(vPt, cp.Normal)
				slop := cp.Depth - 0.002
				if slop < 0.0 {
					slop = 0.0
				}
				bias := 0.2 * invDt * slop

				rxn := vCross(r, cp.Normal)
				angTerm := vDot(rxn, worldInvInertiaMul(b, rxn))
				kN := b.InvMass + angTerm
				if kN > 1e-12 {
					dLambda := (-vn + bias) / kN
					old := ws.NormalAcc[bi][ci]
					next := old + dLambda
					if next < 0.0 {
						next = 0.0
					}
					dLambda = next - old
					ws.NormalAcc[bi][ci] = next

					imp := vScale(cp.Normal, dLambda)
					b.Vel = vAdd(b.Vel, vScale(imp, b.InvMass))
					b.Omega = vAdd(b.Omega, worldInvInertiaMul(b, vCross(r, imp)))
				}

				// Tangent Coulomb friction impulse
				vPt = vAdd(b.Vel, vCross(b.Omega, r))
				vt := vSub(vPt, vScale(cp.Normal, vDot(vPt, cp.Normal)))
				vtLen := math.Sqrt(vLenSq(vt))
				if vtLen > 1e-9 {
					tDir := vScale(vt, 1.0/vtLen)
					rxt := vCross(r, tDir)
					kT := b.InvMass + vDot(rxt, worldInvInertiaMul(b, rxt))
					if kT > 1e-12 {
						jt := -vtLen / kT
						maxF := friction * ws.NormalAcc[bi][ci]
						if jt < -maxF {
							jt = -maxF
						} else if jt > maxF {
							jt = maxF
						}
						impT := vScale(tDir, jt)
						b.Vel = vAdd(b.Vel, vScale(impT, b.InvMass))
						b.Omega = vAdd(b.Omega, worldInvInertiaMul(b, vCross(r, impT)))
					}
				}
			}
		}
	}

	// Integrate positions and SO(3) orientations
	for i := 0; i < nBodies; i++ {
		b := &bodies[i]
		b.Vel = vScale(b.Vel, 0.999)
		b.Omega = vScale(b.Omega, 0.998)
		b.Pos = vAdd(b.Pos, vScale(b.Vel, dt))
		ang := math.Sqrt(vLenSq(b.Omega)) * dt
		if ang > 1e-12 {
			dRot := Mat3FromAxisAngle(b.Omega, ang)
			nextRot := Mat3Mul(&dRot, &b.Rot)
			b.Rot = Mat3Orthonormalize(&nextRot)
		}
	}
}
