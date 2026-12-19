package main

const MaxContacts = 1024

type ContactConstraint struct {
	BodyA       int16 // -1 means ground plane y=0
	BodyB       int16
	Normal      Vec3 // points from B toward A (or ground normal +Y for A vs ground)
	Tangent1    Vec3
	Tangent2    Vec3
	Point       Vec3
	RA          Vec3
	RB          Vec3
	Dist        float32 // signed distance: <0 penetrating, >=0 separated (speculative)
	Bias        float32
	InvMassN    float32
	InvMassT1   float32
	InvMassT2   float32
	LambdaN     float32
	LambdaT1    float32
	LambdaT2    float32
	Friction    float32
	Restitution float32
	Speculative bool
}

func calcEffTangent(
	bodies *[MaxBodies]RigidBody,
	idxA, idxB int16,
	invMassSum float32,
	rA, rB, t Vec3,
) float32 {
	rAxT := v3Cross(rA, t)
	term := invMassSum + v3Dot(rAxT, mat3MulVec(bodies[idxA].InvInertiaW, rAxT))
	if idxB >= 0 {
		rBxT := v3Cross(rB, t)
		term += v3Dot(rBxT, mat3MulVec(bodies[idxB].InvInertiaW, rBxT))
	}
	if term < 1e-12 {
		return 0
	}
	return float32(1.0) / term
}

func addContact(
	bodies *[MaxBodies]RigidBody,
	contacts *[MaxContacts]ContactConstraint,
	nContacts *int,
	idxA, idxB int16,
	point, normal Vec3,
	dist float32,
	dt float32,
) {
	if *nContacts >= MaxContacts {
		return
	}
	var c ContactConstraint
	c.BodyA = idxA
	c.BodyB = idxB
	c.Point = point
	c.Normal = normal
	c.Dist = dist
	c.Speculative = dist >= 0

	bA := &bodies[idxA]
	c.RA = v3Sub(point, bA.Pos)

	var invMassSum float32 = bA.InvMass
	var fric float32 = bA.Friction
	var rest float32 = bA.Restitution

	rAxN := v3Cross(c.RA, normal)
	angTermA := v3Dot(rAxN, mat3MulVec(bA.InvInertiaW, rAxN))
	angTermB := float32(0)

	if idxB >= 0 {
		bB := &bodies[idxB]
		c.RB = v3Sub(point, bB.Pos)
		invMassSum += bB.InvMass
		rBxN := v3Cross(c.RB, normal)
		angTermB = v3Dot(rBxN, mat3MulVec(bB.InvInertiaW, rBxN))
		fric = float32(0.5) * (bA.Friction + bB.Friction)
		rest = maxf(bA.Restitution, bB.Restitution)
	}

	effN := invMassSum + angTermA + angTermB
	if effN < 1e-12 {
		return
	}
	c.InvMassN = float32(1.0) / effN

	t1, t2 := buildTangentBasis(normal)
	c.Tangent1 = t1
	c.Tangent2 = t2
	c.InvMassT1 = calcEffTangent(bodies, idxA, idxB, invMassSum, c.RA, c.RB, t1)
	c.InvMassT2 = calcEffTangent(bodies, idxA, idxB, invMassSum, c.RA, c.RB, t2)
	c.Friction = fric
	c.Restitution = rest

	// Compute relative normal velocity at contact point: v_rel . n = (vA + wA x rA - vB - wB x rB) . n
	vA := v3Add(bA.Vel, v3Cross(bA.Omega, c.RA))
	var vB Vec3
	if idxB >= 0 {
		bB := &bodies[idxB]
		vB = v3Add(bB.Vel, v3Cross(bB.Omega, c.RB))
	}
	vn := v3Dot(v3Sub(vA, vB), normal)

	if dist < 0 {
		// Standard penetrating contact: Baumgarte position correction + restitution
		const slop = float32(0.002)
		const baumgarte = float32(0.22)
		pen := -dist - slop
		var posBias float32
		if pen > 0 {
			posBias = (baumgarte / dt) * pen
		}
		var restBias float32
		if vn < -1.0 {
			restBias = -rest * vn
		}
		c.Bias = maxf(posBias, restBias)
	} else {
		// Speculative contact margin:
		// Only emit if approaching fast enough or already inside tight margin,
		// and set velocity clamp bias = -dist / dt (so solver enforces vn >= -dist/dt).
		// With bounce restitution applied only when impact will occur inside this step:
		predictedDist := dist + vn*dt
		if predictedDist > 0.02 {
			return
		}
		c.Bias = -dist / dt
		if predictedDist < 0 && vn < -2.0 {
			// Speculative restitution: add partial rebound after closing the gap
			c.Bias += -rest * (vn + dist/dt)
		}
	}

	contacts[*nContacts] = c
	*nContacts++
}

func GenerateGroundContacts(
	bodies *[MaxBodies]RigidBody,
	nBodies int,
	bp *Broadphase,
	dt float32,
	contacts *[MaxContacts]ContactConstraint,
	nContacts *int,
) {
	up := Vec3{0, 1, 0}
	for i := 0; i < nBodies; i++ {
		b := &bodies[i]
		if b.InvMass == 0 {
			continue
		}
		margin := bp.Margins[i]
		if b.Shape == ShapeSphere {
			dist := b.Pos.Y - b.Radius
			if dist <= margin {
				pt := Vec3{b.Pos.X, b.Pos.Y - b.Radius, b.Pos.Z}
				addContact(bodies, contacts, nContacts, int16(i), -1, pt, up, dist, dt)
			}
		} else {
			// Check all 8 box corners against y = 0 ground plane within speculative margin
			h := b.HalfExtents
			for sx := -1; sx <= 1; sx += 2 {
				for sy := -1; sy <= 1; sy += 2 {
					for sz := -1; sz <= 1; sz += 2 {
						local := Vec3{float32(sx) * h.X, float32(sy) * h.Y, float32(sz) * h.Z}
						worldPt := v3Add(b.Pos, mat3MulVec(b.RotMat, local))
						dist := worldPt.Y
						if dist <= margin {
							addContact(bodies, contacts, nContacts, int16(i), -1, worldPt, up, dist, dt)
						}
					}
				}
			}
		}
	}
}

func closestPointOnBox(b *RigidBody, p Vec3) (Vec3, bool, Vec3, float32) {
	rel := v3Sub(p, b.Pos)
	local := mat3TransposeMulVec(b.RotMat, rel)
	h := b.HalfExtents

	clamped := Vec3{
		clampf(local.X, -h.X, h.X),
		clampf(local.Y, -h.Y, h.Y),
		clampf(local.Z, -h.Z, h.Z),
	}
	diff := v3Sub(local, clamped)
	inside := diff.X == 0 && diff.Y == 0 && diff.Z == 0
	if !inside {
		worldClosest := v3Add(b.Pos, mat3MulVec(b.RotMat, clamped))
		d := v3Len(diff)
		nLocal := v3Normalize(diff)
		nWorld := mat3MulVec(b.RotMat, nLocal)
		return worldClosest, false, nWorld, d
	}

	// Sphere center is inside box: find nearest face
	dx := h.X - absf(local.X)
	dy := h.Y - absf(local.Y)
	dz := h.Z - absf(local.Z)
	var nLocal Vec3
	var pen float32
	if dx <= dy && dx <= dz {
		pen = dx
		if local.X >= 0 {
			nLocal = Vec3{1, 0, 0}
			local.X = h.X
		} else {
			nLocal = Vec3{-1, 0, 0}
			local.X = -h.X
		}
	} else if dy <= dz {
		pen = dy
		if local.Y >= 0 {
			nLocal = Vec3{0, 1, 0}
			local.Y = h.Y
		} else {
			nLocal = Vec3{0, -1, 0}
			local.Y = -h.Y
		}
	} else {
		pen = dz
		if local.Z >= 0 {
			nLocal = Vec3{0, 0, 1}
			local.Z = h.Z
		} else {
			nLocal = Vec3{0, 0, -1}
			local.Z = -h.Z
		}
	}
	worldPt := v3Add(b.Pos, mat3MulVec(b.RotMat, local))
	nWorld := mat3MulVec(b.RotMat, nLocal)
	return worldPt, true, nWorld, -pen
}

func GeneratePairContacts(
	bodies *[MaxBodies]RigidBody,
	bp *Broadphase,
	dt float32,
	contacts *[MaxContacts]ContactConstraint,
	nContacts *int,
) {
	for p := 0; p < bp.PairCnt; p++ {
		pair := bp.Pairs[p]
		idxA, idxB := int16(pair.A), int16(pair.B)
		a := &bodies[idxA]
		b := &bodies[idxB]
		pairMargin := bp.Margins[idxA] + bp.Margins[idxB]

		if a.Shape == ShapeSphere && b.Shape == ShapeSphere {
			delta := v3Sub(a.Pos, b.Pos)
			dCenter := v3Len(delta)
			sumR := a.Radius + b.Radius
			dist := dCenter - sumR
			if dist <= pairMargin {
				n := v3Normalize(delta)
				pt := v3Sub(a.Pos, v3Scale(n, a.Radius+minf(0, dist*0.5)))
				addContact(bodies, contacts, nContacts, idxA, idxB, pt, n, dist, dt)
			}
			continue
		}

		if a.Shape == ShapeSphere && b.Shape == ShapeBox {
			closest, _, nFromBox, signedDist := closestPointOnBox(b, a.Pos)
			dist := signedDist - a.Radius
			if dist <= pairMargin {
				addContact(bodies, contacts, nContacts, idxA, idxB, closest, nFromBox, dist, dt)
			}
			continue
		}

		if a.Shape == ShapeBox && b.Shape == ShapeSphere {
			closest, _, nFromBox, signedDist := closestPointOnBox(a, b.Pos)
			dist := signedDist - b.Radius
			if dist <= pairMargin {
				// Normal must point from B toward A, i.e. opposite to nFromBox (which points out of A toward B)
				addContact(bodies, contacts, nContacts, idxA, idxB, closest, v3Scale(nFromBox, -1), dist, dt)
			}
			continue
		}

		// Box-Box: vertex-to-OBB speculative closest points in both directions
		// Check A's 8 vertices against B, and B's 8 vertices against A
		hA := a.HalfExtents
		for sx := -1; sx <= 1; sx += 2 {
			for sy := -1; sy <= 1; sy += 2 {
				for sz := -1; sz <= 1; sz += 2 {
					lv := Vec3{float32(sx) * hA.X, float32(sy) * hA.Y, float32(sz) * hA.Z}
					wv := v3Add(a.Pos, mat3MulVec(a.RotMat, lv))
					closest, _, nFromB, signedDist := closestPointOnBox(b, wv)
					if signedDist <= pairMargin {
						pt := v3Scale(v3Add(wv, closest), 0.5)
						addContact(bodies, contacts, nContacts, idxA, idxB, pt, nFromB, signedDist, dt)
					}
				}
			}
		}

		hB := b.HalfExtents
		for sx := -1; sx <= 1; sx += 2 {
			for sy := -1; sy <= 1; sy += 2 {
				for sz := -1; sz <= 1; sz += 2 {
					lv := Vec3{float32(sx) * hB.X, float32(sy) * hB.Y, float32(sz) * hB.Z}
					wv := v3Add(b.Pos, mat3MulVec(b.RotMat, lv))
					closest, _, nFromA, signedDist := closestPointOnBox(a, wv)
					if signedDist <= pairMargin {
						pt := v3Scale(v3Add(wv, closest), 0.5)
						addContact(bodies, contacts, nContacts, idxA, idxB, pt, v3Scale(nFromA, -1), signedDist, dt)
					}
				}
			}
		}
	}
}
