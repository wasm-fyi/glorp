package main

import "math"

const maxPolyVerts = 48

type Pt struct {
	X float64
	Y float64
}

type Poly struct {
	N int
	V [maxPolyVerts]Pt
}

func makeRegularPolygon(cx, cy, radius float64, sides int) Poly {
	var p Poly
	if sides > maxPolyVerts {
		sides = maxPolyVerts
	}
	p.N = sides
	for i := 0; i < sides; i++ {
		ang := 2.0 * math.Pi * float64(i) / float64(sides)
		p.V[i] = Pt{
			X: cx + radius*math.Cos(ang),
			Y: cy + radius*math.Sin(ang),
		}
	}
	return p
}

func polyAreaAndCentroid(p *Poly) (area float64, centroid Pt) {
	if p.N < 3 {
		return 0, Pt{}
	}
	sumA := 0.0
	cx := 0.0
	cy := 0.0
	for i := 0; i < p.N; i++ {
		a := p.V[i]
		b := p.V[(i+1)%p.N]
		cross := a.X*b.Y - b.X*a.Y
		sumA += cross
		cx += (a.X + b.X) * cross
		cy += (a.Y + b.Y) * cross
	}
	area = 0.5 * sumA
	if math.Abs(area) < 1e-12 {
		return 0, p.V[0]
	}
	inv := 1.0 / (6.0 * area)
	centroid = Pt{X: cx * inv, Y: cy * inv}
	if area < 0 {
		area = -area
	}
	return area, centroid
}

// clipHalfPlane clips convex polygon src by half-plane: a*x + b*y <= c
func clipHalfPlane(src *Poly, a, b, c float64, dst *Poly) {
	dst.N = 0
	if src.N < 3 {
		return
	}
	const eps = 1e-9
	prev := src.V[src.N-1]
	prevD := a*prev.X + b*prev.Y - c
	prevIn := prevD <= eps

	for i := 0; i < src.N; i++ {
		cur := src.V[i]
		curD := a*cur.X + b*cur.Y - c
		curIn := curD <= eps

		if curIn != prevIn {
			denom := prevD - curD
			if math.Abs(denom) > 1e-12 {
				t := prevD / denom
				if t < 0 {
					t = 0
				} else if t > 1 {
					t = 1
				}
				if dst.N < maxPolyVerts {
					dst.V[dst.N] = Pt{
						X: prev.X + t*(cur.X-prev.X),
						Y: prev.Y + t*(cur.Y-prev.Y),
					}
					dst.N++
				}
			}
		}
		if curIn {
			if dst.N < maxPolyVerts {
				dst.V[dst.N] = cur
				dst.N++
			}
		}
		prev = cur
		prevD = curD
		prevIn = curIn
	}
}

type Site struct {
	Pos    Pt
	Weight float64
}

// computePowerCell computes Laguerre-Voronoi power cell for site idx inside domain
func computePowerCell(domain *Poly, sites []Site, idx int, scratch *Poly, out *Poly) {
	*out = *domain
	pi := sites[idx].Pos
	wi := sites[idx].Weight
	piNorm2 := pi.X*pi.X + pi.Y*pi.Y

	for j := 0; j < len(sites); j++ {
		if j == idx || out.N < 3 {
			continue
		}
		pj := sites[j].Pos
		wj := sites[j].Weight
		pjNorm2 := pj.X*pj.X + pj.Y*pj.Y

		// 2*(pj - pi) · x <= (||pj||^2 - wj) - (||pi||^2 - wi)
		a := 2.0 * (pj.X - pi.X)
		b := 2.0 * (pj.Y - pi.Y)
		c := (pjNorm2 - wj) - (piNorm2 - wi)

		clipHalfPlane(out, a, b, c, scratch)
		*out = *scratch
	}
}
