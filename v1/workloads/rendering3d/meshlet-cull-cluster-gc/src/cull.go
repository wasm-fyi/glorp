package main

import "math"

type Plane struct {
	N Vec3
	D float32
}

type Mat4 [16]float32

func mat4LookAt(eye, target, up Vec3) Mat4 {
	f := v3Norm(v3Sub(target, eye))
	r := v3Norm(v3Cross(f, up))
	u := v3Cross(r, f)
	return Mat4{
		r.X, r.Y, r.Z, -v3Dot(r, eye),
		u.X, u.Y, u.Z, -v3Dot(u, eye),
		-f.X, -f.Y, -f.Z, v3Dot(f, eye),
		0, 0, 0, 1,
	}
}

func mat4Perspective(fovY, aspect, znear, zfar float32) Mat4 {
	f := float32(1.0 / math.Tan(float64(fovY)*0.5))
	q := zfar / (znear - zfar)
	return Mat4{
		f / aspect, 0, 0, 0,
		0, f, 0, 0,
		0, 0, q, q * znear,
		0, 0, -1, 0,
	}
}

func mat4Mul(a, b Mat4) Mat4 {
	var out Mat4
	for r := 0; r < 4; r++ {
		for c := 0; c < 4; c++ {
			out[r*4+c] = a[r*4+0]*b[0*4+c] + a[r*4+1]*b[1*4+c] + a[r*4+2]*b[2*4+c] + a[r*4+3]*b[3*4+c]
		}
	}
	return out
}

func extractFrustumPlanes(vp Mat4) [6]Plane {
	// Gribb-Hartmann row extraction for row-major vp * v
	normPlane := func(a, b, c, d float32) Plane {
		l := float32(math.Sqrt(float64(a*a + b*b + c*c)))
		inv := 1.0 / l
		return Plane{N: Vec3{a * inv, b * inv, c * inv}, D: d * inv}
	}
	return [6]Plane{
		normPlane(vp[12]+vp[0], vp[13]+vp[1], vp[14]+vp[2], vp[15]+vp[3]),   // Left
		normPlane(vp[12]-vp[0], vp[13]-vp[1], vp[14]-vp[2], vp[15]-vp[3]),   // Right
		normPlane(vp[12]+vp[4], vp[13]+vp[5], vp[14]+vp[6], vp[15]+vp[7]),   // Bottom
		normPlane(vp[12]-vp[4], vp[13]-vp[5], vp[14]-vp[6], vp[15]-vp[7]),   // Top
		normPlane(vp[8], vp[9], vp[10], vp[11]),                             // Near (z >= 0)
		normPlane(vp[12]-vp[8], vp[13]-vp[9], vp[14]-vp[10], vp[15]-vp[11]), // Far
	}
}

func isFrustumCulled(planes [6]Plane, center Vec3, radius float32) bool {
	for i := 0; i < 6; i++ {
		if v3Dot(planes[i].N, center)+planes[i].D < -radius {
			return true
		}
	}
	return false
}

func isConeBackfaceCulled(ml *Meshlet, eye Vec3) bool {
	if ml.ConeCutoff >= 0.999 {
		return false
	}
	d := v3Sub(ml.SphereCenter, eye)
	dist := v3Len(d)
	if dist <= ml.SphereRadius {
		return false
	}
	return v3Dot(d, ml.ConeAxis) >= ml.ConeCutoff*dist+ml.SphereRadius
}

func verifyNoFalseConeCull(m *Mesh, ml *Meshlet, eye Vec3) bool {
	tc := int(ml.TriCount)
	for t := 0; t < tc; t++ {
		v0 := ml.Verts[ml.LocalTris[t*3+0]]
		v1 := ml.Verts[ml.LocalTris[t*3+1]]
		v2 := ml.Verts[ml.LocalTris[t*3+2]]
		p0, p1, p2 := m.Pos[v0], m.Pos[v1], m.Pos[v2]
		n := v3Norm(v3Cross(v3Sub(p1, p0), v3Sub(p2, p0)))
		if v3Dot(v3Sub(p0, eye), n) < -1e-3 {
			return false
		}
	}
	return true
}
