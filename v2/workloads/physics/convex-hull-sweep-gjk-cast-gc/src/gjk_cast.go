package main

// SweepResult holds the outcome of a GJK linear convex shape cast.
type SweepResult struct {
	Hit    bool
	Lambda float64
	Normal Vec3
	PointA Vec3
	Iters  int
}

type simplex4 struct {
	p    [4]Vec3 // Minkowski difference points in B0 - A0
	a    [4]Vec3 // World support on A0
	b    [4]Vec3 // World support on B0
	size int
}

func (s *simplex4) copySlot(dst, src int) {
	s.p[dst] = s.p[src]
	s.a[dst] = s.a[src]
	s.b[dst] = s.b[src]
}

var gSimp simplex4

var tetFaces = [4][4]int{
	{0, 1, 2, 3},
	{0, 2, 3, 1},
	{0, 3, 1, 2},
	{1, 3, 2, 0},
}
// reduces the simplex to the minimal face, and returns (v = -closest, barycentric witness).
// Note: v = x - closestPoint(conv(Y), x) = -(closestPoint(conv(Y - x), 0)).
func closestRelativeToX(s *simplex4, x Vec3) (Vec3, Vec3, Vec3, bool) {
	switch s.size {
	case 1:
		q0 := s.p[0].Sub(x)
		return q0.Neg(), s.a[0], s.b[0], false

	case 2:
		a := s.p[0].Sub(x)
		b := s.p[1].Sub(x)
		ab := b.Sub(a)
		abLenSq := ab.LenSq()
		if abLenSq < 1e-18 {
			s.size = 1
			return a.Neg(), s.a[0], s.b[0], false
		}
		t := -a.Dot(ab) / abLenSq
		if t <= 0.0 {
			s.size = 1
			return a.Neg(), s.a[0], s.b[0], false
		}
		if t >= 1.0 {
			s.copySlot(0, 1)
			s.size = 1
			return b.Neg(), s.a[0], s.b[0], false
		}
		cl := a.Add(ab.Mul(t))
		wa := s.a[0].Mul(1.0 - t).Add(s.a[1].Mul(t))
		wb := s.b[0].Mul(1.0 - t).Add(s.b[1].Mul(t))
		return cl.Neg(), wa, wb, false

	case 3:
		a := s.p[0].Sub(x)
		b := s.p[1].Sub(x)
		c := s.p[2].Sub(x)
		ab := b.Sub(a)
		ac := c.Sub(a)
		ap := a.Neg()

		d1 := ab.Dot(ap)
		d2 := ac.Dot(ap)
		if d1 <= 0.0 && d2 <= 0.0 {
			s.size = 1
			return a.Neg(), s.a[0], s.b[0], false
		}

		bp := b.Neg()
		d3 := ab.Dot(bp)
		d4 := ac.Dot(bp)
		if d3 >= 0.0 && d4 <= d3 {
			s.copySlot(0, 1)
			s.size = 1
			return b.Neg(), s.a[0], s.b[0], false
		}

		vc := d1*d4 - d3*d2
		if vc <= 0.0 && d1 >= 0.0 && d3 <= 0.0 {
			v := d1 / (d1 - d3)
			s.size = 2
			cl := a.Add(ab.Mul(v))
			wa := s.a[0].Mul(1.0 - v).Add(s.a[1].Mul(v))
			wb := s.b[0].Mul(1.0 - v).Add(s.b[1].Mul(v))
			return cl.Neg(), wa, wb, false
		}

		cp := c.Neg()
		d5 := ab.Dot(cp)
		d6 := ac.Dot(cp)
		if d6 >= 0.0 && d5 <= d6 {
			s.copySlot(0, 2)
			s.size = 1
			return c.Neg(), s.a[0], s.b[0], false
		}

		vb := d5*d2 - d1*d6
		if vb <= 0.0 && d2 >= 0.0 && d6 <= 0.0 {
			w := d2 / (d2 - d6)
			s.copySlot(1, 2)
			s.size = 2
			cl := a.Add(ac.Mul(w))
			wa := s.a[0].Mul(1.0 - w).Add(s.a[1].Mul(w))
			wb := s.b[0].Mul(1.0 - w).Add(s.b[1].Mul(w))
			return cl.Neg(), wa, wb, false
		}

		va := d3*d6 - d5*d4
		if va <= 0.0 && (d4-d3) >= 0.0 && (d5-d6) >= 0.0 {
			w := (d4 - d3) / ((d4 - d3) + (d5 - d6))
			s.copySlot(0, 1)
			s.copySlot(1, 2)
			s.size = 2
			cl := b.Add(c.Sub(b).Mul(w))
			wa := s.a[0].Mul(1.0 - w).Add(s.a[1].Mul(w))
			wb := s.b[0].Mul(1.0 - w).Add(s.b[1].Mul(w))
			return cl.Neg(), wa, wb, false
		}

		denom := 1.0 / (va + vb + vc)
		v := vb * denom
		w := vc * denom
		u := 1.0 - v - w
		cl := a.Add(ab.Mul(v)).Add(ac.Mul(w))
		wa := s.a[0].Mul(u).Add(s.a[1].Mul(v)).Add(s.a[2].Mul(w))
		wb := s.b[0].Mul(u).Add(s.b[1].Mul(v)).Add(s.b[2].Mul(w))
		return cl.Neg(), wa, wb, false

	default: // case 4: Tetrahedron
		bestFace := -1
		bestDistSq := 1e30
		for f := 0; f < 4; f++ {
			i0, i1, i2, iOpp := tetFaces[f][0], tetFaces[f][1], tetFaces[f][2], tetFaces[f][3]
			p0 := s.p[i0].Sub(x)
			p1 := s.p[i1].Sub(x)
			p2 := s.p[i2].Sub(x)
			opp := s.p[iOpp].Sub(x)
			n := p1.Sub(p0).Cross(p2.Sub(p0))
			if n.Dot(opp.Sub(p0)) > 0.0 {
				n = n.Neg()
			}
			side := n.Dot(p0.Neg())
			if side > 0.0 {
				n2 := n.LenSq()
				if n2 > 1e-18 {
					d2 := (side * side) / n2
					if d2 < bestDistSq {
						bestDistSq = d2
						bestFace = f
					}
				} else {
					bestFace = f
					bestDistSq = 0.0
				}
			}
		}
		if bestFace < 0 {
			// x is strictly inside the tetrahedron!
			wa := s.a[0].Add(s.a[1]).Add(s.a[2]).Add(s.a[3]).Mul(0.25)
			wb := s.b[0].Add(s.b[1]).Add(s.b[2]).Add(s.b[3]).Mul(0.25)
			return Vec3{}, wa, wb, true
		}
		if bestFace == 1 {
			s.copySlot(1, 2)
			s.copySlot(2, 3)
		} else if bestFace == 2 {
			s.copySlot(2, 1)
			s.copySlot(1, 3)
		} else if bestFace == 3 {
			s.copySlot(0, 1)
			s.copySlot(1, 3)
		}
		s.size = 3
		return closestRelativeToX(s, x)
	}
}

// SweepHullsGJK implements van den Bergen's GJK Ray Cast / Linear Convex Shape Sweep.
// Sweeps hull A from poseA by deltaA against hull B from poseB by deltaB for lambda in [0, 1].
// Uses Go multi-value returns extensively across simplex queries.
func SweepHullsGJK(
	hullA *ConvexHull, poseA Pose, deltaA Vec3,
	hullB *ConvexHull, poseB Pose, deltaB Vec3,
) SweepResult {
	// Relative trajectory of A wrt B: x(lambda) = lambda * r in Minkowski space B0 - A0
	r := deltaA.Sub(deltaB)

	lambda := 0.0
	x := Vec3{0, 0, 0}
	normal := Vec3{0, 1, 0}

	// Seed initial separating direction from initial centers
	sa0 := hullA.SupportWorld(poseA, Vec3{1, 0, 0})
	sb0 := hullB.SupportWorld(poseB, Vec3{1, 0, 0})
	v := x.Sub(sb0.Sub(sa0))
	if v.LenSq() < 1e-12 {
		v = poseA.Pos.Sub(poseB.Pos)
		if v.LenSq() < 1e-12 {
			v = Vec3{1, 0, 0}
		}
	}

	simp := &gSimp
	simp.size = 0
	const maxIter = 64
	const epsSq = 1e-10
	const relTol = 1e-7

	wa := poseA.Pos
	iter := 0

	for iter = 0; iter < maxIter; iter++ {
		vLenSq := v.LenSq()
		if vLenSq <= epsSq {
			return SweepResult{
				Hit:    true,
				Lambda: lambda,
				Normal: normal,
				PointA: wa.Add(deltaA.Mul(lambda)),
				Iters:  iter + 1,
			}
		}

		// Support on M = B0 - A0 in direction v
		sb := hullB.SupportWorld(poseB, v)
		sa := hullA.SupportWorld(poseA, v.Neg())
		p := sb.Sub(sa)
		w := x.Sub(p)

		// Separating hyperplane check: v . (x - p) > 0 means x is strictly outside M
		vw := v.Dot(w)
		if vw > relTol*vLenSq {
			vr := v.Dot(r)
			if vr >= -1e-12 {
				// Ray moves parallel or away from separating plane -> guaranteed miss
				return SweepResult{Hit: false, Lambda: 1.0, Normal: normal, PointA: poseA.Pos, Iters: iter + 1}
			}
			lambdaNew := lambda - vw/vr
			if lambdaNew > 1.0 {
				return SweepResult{Hit: false, Lambda: 1.0, Normal: normal, PointA: poseA.Pos, Iters: iter + 1}
			}
			if lambdaNew > lambda {
				lambda = lambdaNew
				x = r.Mul(lambda)
				normal = v.Normalized()
				// Drop old vertices that violate separation? Keep simplex clean with p as anchor
				// Keeping existing vertices in Y works because Y subset M; update w_i relative to new x
			}
		} else {
			// Check convergence when plane is within tolerance and we already have simplex vertices
			if simp.size > 0 {
				dup := false
				for k := 0; k < simp.size; k++ {
					if simp.p[k].Sub(p).LenSq() < 1e-14 {
						dup = true
						break
					}
				}
				if dup {
					break
				}
			}
		}

		if simp.size >= 4 {
			break
		}
		simp.p[simp.size] = p
		simp.a[simp.size] = sa
		simp.b[simp.size] = sb
		simp.size++

		var inside bool
		v, wa, _, inside = closestRelativeToX(simp, x)
		if inside {
			return SweepResult{
				Hit:    true,
				Lambda: lambda,
				Normal: normal,
				PointA: wa.Add(deltaA.Mul(lambda)),
				Iters:  iter + 1,
			}
		}
	}

	if v.LenSq() <= 1e-5 {
		return SweepResult{
			Hit:    true,
			Lambda: lambda,
			Normal: normal,
			PointA: wa.Add(deltaA.Mul(lambda)),
			Iters:  iter,
		}
	}
	return SweepResult{Hit: false, Lambda: 1.0, Normal: normal, PointA: poseA.Pos, Iters: iter}
}
