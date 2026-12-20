package main

import (
	"encoding/binary"
	"math"
)

var (
	gTerrain Heightfield
	gWS      ContactWorkspace
	gBodies  [MaxBodies]RigidBody
)

func mix64(h *uint64, v uint64) {
	*h ^= v
	*h *= 1099511628211
	*h ^= *h >> 33
}

func qFloat(h *uint64, v, scale float64) {
	q := uint64(int64(math.Round(v * scale)))
	mix64(h, q)
}

func makeBoxBody(pos Vec3, rot Mat3, hx, hy, hz, mass float64) RigidBody {
	ixx := (mass / 12.0) * (4.0*hy*hy + 4.0*hz*hz)
	iyy := (mass / 12.0) * (4.0*hx*hx + 4.0*hz*hz)
	izz := (mass / 12.0) * (4.0*hx*hx + 4.0*hy*hy)
	return RigidBody{
		Pos:         pos,
		Rot:         rot,
		Mass:        mass,
		InvMass:     1.0 / mass,
		InvInertiaB: Vec3{1.0 / ixx, 1.0 / iyy, 1.0 / izz},
		Hull:        MakeBoxHull(hx, hy, hz),
	}
}

func verifyHeightfieldContacts() uint64 {
	// 1. Exact barycentric interpolation and normal on tilted plane y = 0.25*x - 0.15*z + 1.2
	gTerrain.InitPlane(0.25, -0.15, 1.2)
	ySample, nSample := gTerrain.SampleHeightAndNormal(2.37, -1.83)
	expY := 1.2 + 0.25*2.37 - 0.15*(-1.83)
	if math.Abs(ySample-expY) > 1e-9 {
		return 0xDEAD000500000010
	}
	expN := vNorm(Vec3{-0.25, 1.0, 0.15})
	if vLenSq(vSub(nSample, expN)) > 1e-12 {
		return 0xDEAD000500000011
	}

	// 2. Box resting on flat plane y = 0: verify 4+ clipped contacts and exact depth 0.03
	gTerrain.InitPlane(0.0, 0.0, 0.0)
	gBodies[0] = makeBoxBody(Vec3{0.23, 0.47, -0.19}, Mat3Identity(), 0.65, 0.50, 0.65, 10.0)
	cnt := gWS.GenerateContacts(&gTerrain, &gBodies[0], 0)
	if cnt < 4 {
		return 0xDEAD000500000020
	}
	maxD := 0.0
	for i := 0; i < cnt; i++ {
		if gWS.Manifolds[0].Points[i].Depth > maxD {
			maxD = gWS.Manifolds[0].Points[i].Depth
		}
		if math.Abs(gWS.Manifolds[0].Points[i].Normal.Y-1.0) > 1e-5 {
			return 0xDEAD000500000021
		}
	}
	if math.Abs(maxD-0.03) > 1e-5 {
		return 0xDEAD000500000022
	}

	// 3. Smooth sliding across triangle seams without vertical snagging
	gBodies[0] = makeBoxBody(Vec3{-4.0, 0.50, 0.15}, Mat3Identity(), 0.5, 0.5, 0.5, 8.0)
	gBodies[0].Vel = Vec3{4.0, 0.0, 0.0}
	for s := 0; s < 120; s++ {
		gWS.StepBodies(&gTerrain, &gBodies, 1, 1.0/120.0, 0.0)
		if math.Abs(gBodies[0].Vel.Y) > 0.05 || gBodies[0].Pos.Y < 0.48 || gBodies[0].Pos.Y > 0.52 {
			return 0xDEAD000500000030
		}
	}

	// 4. Box straddling sharp terrain ridge peak: triangle ridge vertices at x=+-0.25 (y~1.4375) pierce bottom (y=1.40)
	gTerrain.InitRidge()
	gBodies[0] = makeBoxBody(Vec3{0.0, 1.80, 0.0}, Mat3Identity(), 0.7, 0.4, 0.7, 10.0)
	cntRidge := gWS.GenerateContacts(&gTerrain, &gBodies[0], 0)
	if cntRidge < 2 {
		return 0xDEAD000500000040
	}

	return 0
}

//go:wasmexport benchmark
func benchmark() uint64 {
	if err := verifyHeightfieldContacts(); err != 0 {
		return err
	}

	var checksum uint64 = 0xcbf29ce484222325
	gTerrain.InitProceduralTerrain(3)

	// Spawn 6 diverse convex hulls (boxes, hexagonal rollers, tapered rover hulls) above terrain
	nBodies := 6
	for i := 0; i < nBodies; i++ {
		x := -4.5 + 1.8*float64(i)
		z := -2.5 + 1.1*float64((i*7)%5)
		ySurf, _ := gTerrain.SampleHeightAndNormal(x, z)
		rot := Mat3FromAxisAngle(Vec3{0.4, 1.0, 0.3}, 0.45*float64(i))

		var hull ConvexHull
		mass := 6.0 + 1.5*float64(i)
		if i%3 == 0 {
			hull = MakeBoxHull(0.55, 0.38, 0.55)
		} else if i%3 == 1 {
			hull = MakeHexPrismHull(0.52, 0.35)
		} else {
			hull = MakeFrustumHull(0.62, 0.38, 0.36)
		}
		invI := 1.0 / (0.25 * mass)
		gBodies[i] = RigidBody{
			Pos:         Vec3{x, ySurf + 0.85 + 0.1*float64(i%2), z},
			Vel:         Vec3{1.2 * math.Cos(float64(i)), 0.0, 0.8 * math.Sin(float64(i))},
			Rot:         rot,
			Omega:       Vec3{0.2 * float64(i-2), 0.5, -0.3 * float64(i-3)},
			Mass:        mass,
			InvMass:     1.0 / mass,
			InvInertiaB: Vec3{invI, invI, invI},
			Hull:        hull,
		}
	}

	dt := 1.0 / 120.0
	for step := 0; step < 180; step++ {
		gWS.StepBodies(&gTerrain, &gBodies, nBodies, dt, 0.45)

		if (step % 10) == 9 {
			for i := 0; i < nBodies; i++ {
				b := &gBodies[i]
				qFloat(&checksum, b.Pos.X, 1e6)
				qFloat(&checksum, b.Pos.Y, 1e6)
				qFloat(&checksum, b.Pos.Z, 1e6)
				qFloat(&checksum, b.Vel.X, 1e5)
				qFloat(&checksum, b.Vel.Y, 1e5)
				qFloat(&checksum, b.Vel.Z, 1e5)
				mix64(&checksum, uint64(gWS.Manifolds[i].Count))
				if gWS.Manifolds[i].Count > 0 {
					qFloat(&checksum, gWS.Manifolds[i].Points[0].Depth, 1e6)
				}
			}
		}
	}

	var buf [8]byte
	binary.LittleEndian.PutUint64(buf[:], checksum)
	var out uint64 = 0xcbf29ce484222325
	for i := 0; i < 8; i++ {
		out ^= uint64(buf[i])
		out *= 1099511628211
	}
	return out
}
