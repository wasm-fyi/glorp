package main

import "sort"

const (
	ShapeSphere = 0
	ShapeBox    = 1

	MaxBodies = 64
	MaxPairs  = 512
)

type RigidBody struct {
	Pos         Vec3
	Vel         Vec3
	Omega       Vec3
	Rot         Quat
	RotMat      Mat3
	InvMass     float32
	InvInertiaL Vec3
	InvInertiaW Mat3
	HalfExtents Vec3 // For sphere: X=radius; for box: hx,hy,hz
	Radius      float32
	Restitution float32
	Friction    float32
	Shape       uint8
	Active      bool
}

type BroadphasePair struct {
	A uint16
	B uint16
}

type SapEntry struct {
	MinX float32
	MaxX float32
	Idx  uint16
}

type Broadphase struct {
	AABBs   [MaxBodies]AABB
	Margins [MaxBodies]float32
	Entries [MaxBodies]SapEntry
	Pairs   [MaxPairs]BroadphasePair
	PairCnt int
}

// ComputeSweptAABB inflates each body's static AABB by its linear displacement
// vel*dt, rotational sweep bound |omega|*radius*dt, and base contact margin.
func ComputeSweptAABBs(bodies *[MaxBodies]RigidBody, nBodies int, dt float32, baseMargin float32, bp *Broadphase) {
	for i := 0; i < nBodies; i++ {
		b := &bodies[i]
		b.RotMat = quatToMat3(b.Rot)
		if b.InvMass > 0 {
			b.InvInertiaW = computeWorldInvInertia(b.RotMat, b.InvInertiaL)
		} else {
			b.InvInertiaW = Mat3{}
		}

		var half Vec3
		if b.Shape == ShapeSphere {
			r := b.Radius
			half = Vec3{r, r, r}
		} else {
			m := b.RotMat
			h := b.HalfExtents
			half = Vec3{
				absf(m.M[0])*h.X + absf(m.M[1])*h.Y + absf(m.M[2])*h.Z,
				absf(m.M[3])*h.X + absf(m.M[4])*h.Y + absf(m.M[5])*h.Z,
				absf(m.M[6])*h.X + absf(m.M[7])*h.Y + absf(m.M[8])*h.Z,
			}
		}

		// Velocity + angular sweep expansion for speculative contact generation
		angSpeed := v3Len(b.Omega)
		angSweep := angSpeed * b.Radius * dt
		linMargin := baseMargin + angSweep

		disp := v3Scale(b.Vel, dt)
		minP := Vec3{
			b.Pos.X - half.X + minf(0, disp.X) - linMargin,
			b.Pos.Y - half.Y + minf(0, disp.Y) - linMargin,
			b.Pos.Z - half.Z + minf(0, disp.Z) - linMargin,
		}
		maxP := Vec3{
			b.Pos.X + half.X + maxf(0, disp.X) + linMargin,
			b.Pos.Y + half.Y + maxf(0, disp.Y) + linMargin,
			b.Pos.Z + half.Z + maxf(0, disp.Z) + linMargin,
		}

		bp.AABBs[i] = AABB{Min: minP, Max: maxP}
		bp.Margins[i] = baseMargin + v3Len(disp) + angSweep
		bp.Entries[i] = SapEntry{MinX: minP.X, MaxX: maxP.X, Idx: uint16(i)}
	}
}

func RunBroadphase(bodies *[MaxBodies]RigidBody, nBodies int, dt float32, baseMargin float32, bp *Broadphase) int {
	ComputeSweptAABBs(bodies, nBodies, dt, baseMargin, bp)

	slice := bp.Entries[:nBodies]
	sort.Slice(slice, func(i, j int) bool {
		if slice[i].MinX == slice[j].MinX {
			return slice[i].Idx < slice[j].Idx
		}
		return slice[i].MinX < slice[j].MinX
	})

	bp.PairCnt = 0
	for i := 0; i < nBodies; i++ {
		ei := bp.Entries[i]
		bi := &bodies[ei.Idx]
		ai := bp.AABBs[ei.Idx]
		for j := i + 1; j < nBodies; j++ {
			ej := bp.Entries[j]
			if ej.MinX > ei.MaxX {
				break
			}
			bj := &bodies[ej.Idx]
			if bi.InvMass == 0 && bj.InvMass == 0 {
				continue
			}
			aj := bp.AABBs[ej.Idx]
			if ai.Max.Y < aj.Min.Y || ai.Min.Y > aj.Max.Y {
				continue
			}
			if ai.Max.Z < aj.Min.Z || ai.Min.Z > aj.Max.Z {
				continue
			}
			if bp.PairCnt < MaxPairs {
				aIdx, bIdx := ei.Idx, ej.Idx
				if aIdx > bIdx {
					aIdx, bIdx = bIdx, aIdx
				}
				bp.Pairs[bp.PairCnt] = BroadphasePair{A: aIdx, B: bIdx}
				bp.PairCnt++
			}
		}
	}
	return bp.PairCnt
}
