package main

type PhysicsWorld struct {
	Bodies    [MaxBodies]RigidBody
	NBodies   int
	BP        Broadphase
	Contacts  [MaxContacts]ContactConstraint
	NContacts int
	Gravity   Vec3
	TotalCCD  uint32
}

func (w *PhysicsWorld) Reset() {
	w.NBodies = 0
	w.NContacts = 0
	w.TotalCCD = 0
	w.Gravity = Vec3{0, -9.81, 0}
	for i := 0; i < MaxBodies; i++ {
		w.Bodies[i] = RigidBody{}
	}
}

func (w *PhysicsWorld) AddSphere(pos, vel, omega Vec3, radius, mass, restitution, friction float32) int {
	if w.NBodies >= MaxBodies {
		return -1
	}
	idx := w.NBodies
	w.NBodies++
	var invM float32
	var invI Vec3
	if mass > 0 {
		invM = 1.0 / mass
		iVal := 0.4 * mass * radius * radius
		invI = Vec3{1 / iVal, 1 / iVal, 1 / iVal}
	}
	w.Bodies[idx] = RigidBody{
		Pos:         pos,
		Vel:         vel,
		Omega:       omega,
		Rot:         quatIdentity(),
		InvMass:     invM,
		InvInertiaL: invI,
		HalfExtents: Vec3{radius, radius, radius},
		Radius:      radius,
		Restitution: restitution,
		Friction:    friction,
		Shape:       ShapeSphere,
		Active:      true,
	}
	return idx
}

func (w *PhysicsWorld) AddBox(pos, vel, omega, halfExt Vec3, mass, restitution, friction float32) int {
	if w.NBodies >= MaxBodies {
		return -1
	}
	idx := w.NBodies
	w.NBodies++
	var invM float32
	var invI Vec3
	if mass > 0 {
		invM = 1.0 / mass
		sx, sy, sz := 2*halfExt.X, 2*halfExt.Y, 2*halfExt.Z
		ix := (mass / 12.0) * (sy*sy + sz*sz)
		iy := (mass / 12.0) * (sx*sx + sz*sz)
		iz := (mass / 12.0) * (sx*sx + sy*sy)
		invI = Vec3{1 / ix, 1 / iy, 1 / iz}
	}
	r := v3Len(halfExt)
	w.Bodies[idx] = RigidBody{
		Pos:         pos,
		Vel:         vel,
		Omega:       omega,
		Rot:         quatIdentity(),
		InvMass:     invM,
		InvInertiaL: invI,
		HalfExtents: halfExt,
		Radius:      r,
		Restitution: restitution,
		Friction:    friction,
		Shape:       ShapeBox,
		Active:      true,
	}
	return idx
}

func applyImpulse(b *RigidBody, impulse, r Vec3) {
	if b.InvMass == 0 {
		return
	}
	b.Vel = v3Add(b.Vel, v3Scale(impulse, b.InvMass))
	tau := v3Cross(r, impulse)
	b.Omega = v3Add(b.Omega, mat3MulVec(b.InvInertiaW, tau))
}

func (w *PhysicsWorld) Step(dt float32, solverIters int) {
	// 1. Apply external forces (gravity + tiny air drag)
	for i := 0; i < w.NBodies; i++ {
		b := &w.Bodies[i]
		if b.InvMass == 0 {
			continue
		}
		b.Vel = v3Add(b.Vel, v3Scale(w.Gravity, dt))
		b.Vel = v3Scale(b.Vel, 0.999)
		b.Omega = v3Scale(b.Omega, 0.998)
	}

	// 2. Swept-AABB broadphase + Speculative Contact Generation
	const baseMargin = float32(0.015)
	RunBroadphase(&w.Bodies, w.NBodies, dt, baseMargin, &w.BP)
	w.NContacts = 0
	GenerateGroundContacts(&w.Bodies, w.NBodies, &w.BP, dt, &w.Contacts, &w.NContacts)
	GeneratePairContacts(&w.Bodies, &w.BP, dt, &w.Contacts, &w.NContacts)

	for c := 0; c < w.NContacts; c++ {
		if w.Contacts[c].Speculative {
			w.TotalCCD++
		}
	}

	// 3. Projected Gauss-Seidel normal-velocity clamp + Coulomb friction solver
	for iter := 0; iter < solverIters; iter++ {
		for ci := 0; ci < w.NContacts; ci++ {
			c := &w.Contacts[ci]
			bA := &w.Bodies[c.BodyA]
			vA := v3Add(bA.Vel, v3Cross(bA.Omega, c.RA))
			var vB Vec3
			if c.BodyB >= 0 {
				bB := &w.Bodies[c.BodyB]
				vB = v3Add(bB.Vel, v3Cross(bB.Omega, c.RB))
			}
			vRel := v3Sub(vA, vB)

			// Normal impulse with speculative velocity clamp:
			// Enforces vn >= c.Bias (where c.Bias = -dist/dt for speculative contacts).
			vn := v3Dot(vRel, c.Normal)
			dLambdaN := -(vn - c.Bias) * c.InvMassN
			oldN := c.LambdaN
			c.LambdaN = maxf(0, oldN+dLambdaN)
			deltaN := c.LambdaN - oldN
			if deltaN != 0 {
				impN := v3Scale(c.Normal, deltaN)
				applyImpulse(bA, impN, c.RA)
				if c.BodyB >= 0 {
					applyImpulse(&w.Bodies[c.BodyB], v3Scale(impN, -1), c.RB)
				}
			}

			// Recompute relative velocity for tangent friction impulse
			vA = v3Add(bA.Vel, v3Cross(bA.Omega, c.RA))
			if c.BodyB >= 0 {
				bB := &w.Bodies[c.BodyB]
				vB = v3Add(bB.Vel, v3Cross(bB.Omega, c.RB))
			}
			vRel = v3Sub(vA, vB)

			maxF := c.Friction * c.LambdaN

			// Tangent 1
			vt1 := v3Dot(vRel, c.Tangent1)
			dT1 := -vt1 * c.InvMassT1
			oldT1 := c.LambdaT1
			c.LambdaT1 = clampf(oldT1+dT1, -maxF, maxF)
			deltaT1 := c.LambdaT1 - oldT1

			// Tangent 2
			vt2 := v3Dot(vRel, c.Tangent2)
			dT2 := -vt2 * c.InvMassT2
			oldT2 := c.LambdaT2
			c.LambdaT2 = clampf(oldT2+dT2, -maxF, maxF)
			deltaT2 := c.LambdaT2 - oldT2

			if deltaT1 != 0 || deltaT2 != 0 {
				impT := v3Add(v3Scale(c.Tangent1, deltaT1), v3Scale(c.Tangent2, deltaT2))
				applyImpulse(bA, impT, c.RA)
				if c.BodyB >= 0 {
					applyImpulse(&w.Bodies[c.BodyB], v3Scale(impT, -1), c.RB)
				}
			}
		}
	}

	// 4. Integrate positions and orientations
	for i := 0; i < w.NBodies; i++ {
		b := &w.Bodies[i]
		if b.InvMass == 0 {
			continue
		}
		b.Pos = v3Add(b.Pos, v3Scale(b.Vel, dt))
		b.Rot = quatIntegrate(b.Rot, b.Omega, dt)
	}
}
