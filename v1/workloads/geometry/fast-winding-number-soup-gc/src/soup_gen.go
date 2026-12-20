package main

import "math"

const (
	MaxTris  = 4096
	MaxNodes = 8192
)

type SoupBuffer struct {
	Tris [MaxTris]Triangle
	NumT int
}

type SplitMix64 struct {
	State uint64
}

func (r *SplitMix64) Next() uint64 {
	r.State += 0x9e3779b97f4a7c15
	z := r.State
	z = (z ^ (z >> 30)) * 0xbf58476d1ce4e5b9
	z = (z ^ (z >> 27)) * 0x94d049bb133111eb
	return z ^ (z >> 31)
}

func (r *SplitMix64) Unit() float64 {
	return float64((r.Next()>>11)&0x1FFFFFFFFFFFFF) / 9007199254740992.0
}

func (s *SoupBuffer) Reset() {
	s.NumT = 0
}

func (s *SoupBuffer) AddTri(a, b, c Vec3) {
	if s.NumT >= MaxTris {
		return
	}
	areaVec := b.Sub(a).Cross(c.Sub(a)).Scale(0.5)
	area := areaVec.Len()
	if area < 1e-14 {
		return
	}
	s.Tris[s.NumT] = Triangle{
		A:        a,
		B:        b,
		C:        c,
		Centroid: a.Add(b).Add(c).Scale(1.0 / 3.0),
		AreaVec:  areaVec,
		Area:     area,
	}
	s.NumT++
}

func spherePoint(center Vec3, radius, th, ph float64) Vec3 {
	st := math.Sin(th)
	return Vec3{
		center.X + radius*st*math.Cos(ph),
		center.Y + radius*st*math.Sin(ph),
		center.Z + radius*math.Cos(th),
	}
}

// Cracked & noisy UV sphere soup with missing polar caps and random dropped patches
func buildCrackedSphereSoup(s *SoupBuffer, nu, nv int, radius float64, center Vec3, seed uint64, dropMod int) {
	rng := SplitMix64{State: seed}
	const twoPi = 2.0 * math.Pi
	for i := 0; i < nu; i++ {
		theta0 := math.Pi * (0.08 + 0.84*float64(i)/float64(nu))
		theta1 := math.Pi * (0.08 + 0.84*float64(i+1)/float64(nu))
		for j := 0; j < nv; j++ {
			phi0 := twoPi * float64(j) / float64(nv)
			phi1 := twoPi * float64(j+1) / float64(nv)

			p00 := spherePoint(center, radius, theta0, phi0)
			p10 := spherePoint(center, radius, theta1, phi0)
			p11 := spherePoint(center, radius, theta1, phi1)
			p01 := spherePoint(center, radius, theta0, phi1)

			if (i*nv+j)%dropMod == 1 && rng.Unit() < 0.75 {
				continue
			}
			jitter := Vec3{(rng.Unit() - 0.5) * 0.08, (rng.Unit() - 0.5) * 0.08, (rng.Unit() - 0.5) * 0.08}
			s.AddTri(p00, p10, p11.Add(jitter))
			if (i+j)%7 != 3 {
				s.AddTri(p00, p11, p01)
			}
		}
	}
}

func torusPoint(offset Vec3, R, r, u, v float64) Vec3 {
	rr := r * (1.0 + 0.05*math.Sin(3.0*u+2.0*v))
	return Vec3{
		offset.X + (R+rr*math.Cos(v))*math.Cos(u),
		offset.Y + (R+rr*math.Cos(v))*math.Sin(u),
		offset.Z + rr*math.Sin(v),
	}
}

func addTorusSoup(s *SoupBuffer, nu, nv int, R, r float64, offset Vec3, flip bool, dropMod int) {
	const twoPi = 2.0 * math.Pi
	for i := 0; i < nu; i++ {
		u0 := twoPi * float64(i) / float64(nu)
		u1 := twoPi * float64(i+1) / float64(nu)
		for j := 0; j < nv; j++ {
			if (i*13+j*7)%dropMod == 0 {
				continue
			}
			v0 := twoPi * float64(j) / float64(nv)
			v1 := twoPi * float64(j+1) / float64(nv)
			p00 := torusPoint(offset, R, r, u0, v0)
			p10 := torusPoint(offset, R, r, u1, v0)
			p11 := torusPoint(offset, R, r, u1, v1)
			p01 := torusPoint(offset, R, r, u0, v1)
			if flip {
				s.AddTri(p00, p11, p10)
				s.AddTri(p00, p01, p11)
			} else {
				s.AddTri(p00, p10, p11)
				s.AddTri(p00, p11, p01)
			}
		}
	}
}

// Nested non-watertight torus + inner cavity shell (double-walled with holes)
func buildNestedTorusSoup(s *SoupBuffer, seed uint64) {
	s.Reset()
	addTorusSoup(s, 28, 16, 9.0, 3.8, Vec3{0, 0, 0}, false, 11)
	buildCrackedSphereSoup(s, 14, 22, 4.5, Vec3{0, 0, 0}, seed^0x5555, 9)
}

func addBoxFace(s *SoupBuffer, rng *SplitMix64, origin, du, dv Vec3, grid, dropEvery int) {
	for i := 0; i < grid; i++ {
		for j := 0; j < grid; j++ {
			if dropEvery > 0 && (i*grid+j)%dropEvery == 2 {
				continue
			}
			s0 := float64(i) / float64(grid)
			s1 := float64(i+1) / float64(grid)
			t0 := float64(j) / float64(grid)
			t1 := float64(j+1) / float64(grid)
			p00 := origin.Add(du.Scale(s0)).Add(dv.Scale(t0))
			p10 := origin.Add(du.Scale(s1)).Add(dv.Scale(t0))
			p11 := origin.Add(du.Scale(s1)).Add(dv.Scale(t1))
			p01 := origin.Add(du.Scale(s0)).Add(dv.Scale(t1))
			jit := Vec3{(rng.Unit() - 0.5) * 0.05, (rng.Unit() - 0.5) * 0.05, (rng.Unit() - 0.5) * 0.05}
			s.AddTri(p00, p10, p11.Add(jit))
			s.AddTri(p00, p11, p01)
		}
	}
}

// Open box-with-missing-face + holes
func buildOpenBoxSoup(s *SoupBuffer, half float64, grid int, seed uint64) {
	s.Reset()
	rng := SplitMix64{State: seed}
	h := half
	addBoxFace(s, &rng, Vec3{-h, -h, -h}, Vec3{0, 2 * h, 0}, Vec3{2 * h, 0, 0}, grid, 17)
	addBoxFace(s, &rng, Vec3{-h, -h, -h}, Vec3{2 * h, 0, 0}, Vec3{0, 0, 2 * h}, grid, 19)
	addBoxFace(s, &rng, Vec3{-h, h, -h}, Vec3{0, 0, 2 * h}, Vec3{2 * h, 0, 0}, grid, 23)
	addBoxFace(s, &rng, Vec3{-h, -h, -h}, Vec3{0, 0, 2 * h}, Vec3{0, 2 * h, 0}, grid, 13)
	addBoxFace(s, &rng, Vec3{h, -h, -h}, Vec3{0, 2 * h, 0}, Vec3{0, 0, 2 * h}, grid, 29)
}
