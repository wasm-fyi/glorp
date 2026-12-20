package main

import "math"

type Vec2 struct {
	X, Y float64
}

func vSub(a, b Vec2) Vec2    { return Vec2{a.X - b.X, a.Y - b.Y} }
func vAdd(a, b Vec2) Vec2    { return Vec2{a.X + b.X, a.Y + b.Y} }
func vScale(a Vec2, s float64) Vec2 { return Vec2{a.X * s, a.Y * s} }
func vDot(a, b Vec2) float64 { return a.X*b.X + a.Y*b.Y }
func vCross(a, b Vec2) float64 { return a.X*b.Y - a.Y*b.X }
func vLen(a Vec2) float64    { return math.Sqrt(a.X*a.X + a.Y*a.Y) }

func vNorm(a Vec2) Vec2 {
	l := vLen(a)
	if l < 1e-12 {
		return Vec2{0, 0}
	}
	return Vec2{a.X / l, a.Y / l}
}

func nonZeroSign(n float64) float64 {
	if n >= 0 {
		return 1.0
	}
	return -1.0
}

type SignedDistance struct {
	Distance float64
	Dot      float64
}

func sdCloser(a, b SignedDistance) bool {
	aa := math.Abs(a.Distance)
	bb := math.Abs(b.Distance)
	if math.Abs(aa-bb) > 1e-9 {
		return aa < bb
	}
	return a.Dot < b.Dot
}

type EdgeColor uint8

const (
	ColorBlack   EdgeColor = 0
	ColorRed     EdgeColor = 1
	ColorGreen   EdgeColor = 2
	ColorYellow  EdgeColor = 3
	ColorBlue    EdgeColor = 4
	ColorMagenta EdgeColor = 5
	ColorCyan    EdgeColor = 6
	ColorWhite   EdgeColor = 7
)

type EdgeKind uint8

const (
	EdgeLinear EdgeKind = iota
	EdgeQuadratic
)

type EdgeSegment struct {
	Kind  EdgeKind
	Color EdgeColor
	P0    Vec2
	P1    Vec2
	P2    Vec2
}

func (e *EdgeSegment) Point(t float64) Vec2 {
	if e.Kind == EdgeLinear {
		return Vec2{
			X: e.P0.X + (e.P1.X-e.P0.X)*t,
			Y: e.P0.Y + (e.P1.Y-e.P0.Y)*t,
		}
	}
	u := 1.0 - t
	return Vec2{
		X: u*u*e.P0.X + 2.0*u*t*e.P1.X + t*t*e.P2.X,
		Y: u*u*e.P0.Y + 2.0*u*t*e.P1.Y + t*t*e.P2.Y,
	}
}

func (e *EdgeSegment) Direction(t float64) Vec2 {
	if e.Kind == EdgeLinear {
		return vSub(e.P1, e.P0)
	}
	// 2 * ((1-t)*(P1-P0) + t*(P2-P1))
	d0 := vSub(e.P1, e.P0)
	d1 := vSub(e.P2, e.P1)
	tangent := Vec2{
		X: (1.0-t)*d0.X + t*d1.X,
		Y: (1.0-t)*d0.Y + t*d1.Y,
	}
	if vLen(tangent) < 1e-12 {
		return vSub(e.P2, e.P0)
	}
	return tangent
}

func solveCubicNormed(a, b, c float64, x *[3]float64) int {
	a2 := a * a
	q := (a2 - 3.0*b) / 9.0
	r := (a*(2.0*a2-9.0*b) + 27.0*c) / 54.0
	r2 := r * r
	q3 := q * q * q
	a3 := a / 3.0

	if r2 < q3 {
		t := r / math.Sqrt(q3)
		if t < -1.0 {
			t = -1.0
		} else if t > 1.0 {
			t = 1.0
		}
		t = math.Acos(t)
		sq := -2.0 * math.Sqrt(q)
		x[0] = sq*math.Cos(t/3.0) - a3
		x[1] = sq*math.Cos((t+2.0*math.Pi)/3.0) - a3
		x[2] = sq*math.Cos((t-2.0*math.Pi)/3.0) - a3
		return 3
	}

	u := -math.Cbrt(math.Abs(r) + math.Sqrt(r2-q3))
	if r < 0 {
		u = -u
	}
	var v float64
	if u != 0 {
		v = q / u
	}
	x[0] = (u + v) - a3
	if math.Abs(u-v) < 1e-12*math.Abs(u+v) {
		x[1] = -0.5*(u+v) - a3
		return 2
	}
	return 1
}

func solveCubic(a, b, c, d float64, x *[3]float64) int {
	if math.Abs(a) > 1e-14 {
		return solveCubicNormed(b/a, c/a, d/a, x)
	}
	// Quadratic b*t^2 + c*t + d = 0
	if math.Abs(b) > 1e-14 {
		disc := c*c - 4.0*b*d
		if disc < 0 {
			return 0
		}
		sq := math.Sqrt(disc)
		x[0] = (-c + sq) / (2.0 * b)
		x[1] = (-c - sq) / (2.0 * b)
		return 2
	}
	if math.Abs(c) > 1e-14 {
		x[0] = -d / c
		return 1
	}
	return 0
}

func (e *EdgeSegment) SignedDistance(origin Vec2) (SignedDistance, float64) {
	if e.Kind == EdgeLinear {
		aq := vSub(origin, e.P0)
		ab := vSub(e.P1, e.P0)
		ab2 := vDot(ab, ab)
		var param float64
		if ab2 > 1e-14 {
			param = vDot(aq, ab) / ab2
		}
		var eq Vec2
		if param > 0.5 {
			eq = vSub(e.P1, origin)
		} else {
			eq = vSub(e.P0, origin)
		}
		endpointDist := vLen(eq)
		if param > 0.0 && param < 1.0 {
			ortho := Vec2{ab.Y, -ab.X}
			orthoNorm := vNorm(ortho)
			orthoDist := vDot(orthoNorm, aq)
			if math.Abs(orthoDist) < endpointDist {
				return SignedDistance{Distance: orthoDist, Dot: 0.0}, param
			}
		}
		dotVal := math.Abs(vDot(vNorm(ab), vNorm(eq)))
		return SignedDistance{
			Distance: nonZeroSign(vCross(aq, ab)) * endpointDist,
			Dot:      dotVal,
		}, param
	}

	// Quadratic Bezier signed distance
	qa := vSub(e.P0, origin)
	ab := vSub(e.P1, e.P0)
	br := vSub(vSub(e.P2, e.P1), ab)

	a := vDot(br, br)
	b := 3.0 * vDot(ab, br)
	c := 2.0*vDot(ab, ab) + vDot(qa, br)
	d := vDot(qa, ab)

	var roots [3]float64
	nRoots := solveCubic(a, b, c, d, &roots)

	epDir := e.Direction(0.0)
	minDist := nonZeroSign(vCross(epDir, qa)) * vLen(qa)
	param := 0.0
	if l := vLen(epDir); l > 1e-12 {
		param = -vDot(qa, epDir) / (l * l)
	}

	epDir1 := e.Direction(1.0)
	dist1 := vLen(vSub(e.P2, origin))
	if dist1 < math.Abs(minDist) {
		minDist = nonZeroSign(vCross(epDir1, vSub(e.P2, origin))) * dist1
		if l := vLen(epDir1); l > 1e-12 {
			param = vDot(vSub(origin, e.P1), epDir1) / (l * l)
		}
	}

	for i := 0; i < nRoots; i++ {
		t := roots[i]
		if t > 0.0 && t < 1.0 {
			qe := Vec2{
				X: qa.X + 2.0*t*ab.X + t*t*br.X,
				Y: qa.Y + 2.0*t*ab.Y + t*t*br.Y,
			}
			dist := vLen(qe)
			if dist <= math.Abs(minDist) {
				tang := Vec2{X: ab.X + t*br.X, Y: ab.Y + t*br.Y}
				minDist = nonZeroSign(vCross(tang, qe)) * dist
				param = t
			}
		}
	}

	if param >= 0.0 && param <= 1.0 {
		return SignedDistance{Distance: minDist, Dot: 0.0}, param
	}
	if param < 0.5 {
		return SignedDistance{
			Distance: minDist,
			Dot:      math.Abs(vDot(vNorm(e.Direction(0.0)), vNorm(qa))),
		}, param
	}
	return SignedDistance{
		Distance: minDist,
		Dot:      math.Abs(vDot(vNorm(e.Direction(1.0)), vNorm(vSub(e.P2, origin)))),
	}, param
}

func (e *EdgeSegment) DistanceToPseudoDistance(sd *SignedDistance, origin Vec2, param float64) {
	if param < 0.0 {
		dir := vNorm(e.Direction(0.0))
		aq := vSub(origin, e.P0)
		ts := vDot(aq, dir)
		if ts < 0.0 {
			pseudo := vCross(aq, dir)
			if math.Abs(pseudo) <= math.Abs(sd.Distance) {
				sd.Distance = pseudo
				sd.Dot = 0.0
			}
		}
	} else if param > 1.0 {
		dir := vNorm(e.Direction(1.0))
		pEnd := e.P1
		if e.Kind == EdgeQuadratic {
			pEnd = e.P2
		}
		bq := vSub(origin, pEnd)
		ts := vDot(bq, dir)
		if ts > 0.0 {
			pseudo := vCross(bq, dir)
			if math.Abs(pseudo) <= math.Abs(sd.Distance) {
				sd.Distance = pseudo
				sd.Dot = 0.0
			}
		}
	}
}

const (
	MaxEdgesPerContour = 16
	MaxContoursPerGlyph = 3
)

type Contour struct {
	Edges    [MaxEdgesPerContour]EdgeSegment
	NumEdges int
}

type GlyphShape struct {
	Contours    [MaxContoursPerGlyph]Contour
	NumContours int
}

func isCorner(aDir, bDir Vec2, crossThresh float64) bool {
	na := vNorm(aDir)
	nb := vNorm(bDir)
	return vDot(na, nb) <= 0.0 || math.Abs(vCross(na, nb)) > crossThresh
}

func switchColor(c *EdgeColor, seed *uint64, banned EdgeColor) {
	combined := *c & banned
	if combined == ColorRed || combined == ColorGreen || combined == ColorBlue {
		*c = combined ^ ColorWhite
		return
	}
	if *c == ColorBlack || *c == ColorWhite {
		colors := [3]EdgeColor{ColorCyan, ColorMagenta, ColorYellow}
		*c = colors[*seed%3]
		*seed /= 3
		return
	}
	shifted := *c << (1 + (*seed & 1))
	*c = (shifted | (shifted >> 3)) & ColorWhite
	*seed >>= 1
}

func EdgeColoringSimple(shape *GlyphShape, angleThreshold float64, seed uint64) {
	crossThresh := math.Sin(angleThreshold)
	color := ColorWhite

	for ci := 0; ci < shape.NumContours; ci++ {
		edges := shape.Contours[ci].Edges[:shape.Contours[ci].NumEdges]
		n := len(edges)
		if n == 0 {
			continue
		}

		// Find first corner
		firstCorner := -1
		for i := 0; i < n; i++ {
			prev := (i + n - 1) % n
			if isCorner(edges[prev].Direction(1.0), edges[i].Direction(0.0), crossThresh) {
				firstCorner = i
				break
			}
		}

		if firstCorner < 0 {
			// Smooth loop with no sharp corners
			for i := 0; i < n; i++ {
				edges[i].Color = ColorWhite
			}
			continue
		}

		// Count corners
		cornerCount := 0
		for i := 0; i < n; i++ {
			prev := (i + n - 1) % n
			if isCorner(edges[prev].Direction(1.0), edges[i].Direction(0.0), crossThresh) {
				cornerCount++
			}
		}

		if cornerCount == 1 {
			colors := [3]EdgeColor{ColorWhite, ColorWhite, ColorWhite}
			switchColor(&color, &seed, ColorBlack)
			colors[0] = color
			switchColor(&color, &seed, ColorBlack)
			colors[2] = color
			for i := 0; i < n; i++ {
				idx := (firstCorner + i) % n
				cIdx := 1
				if i == 0 {
					cIdx = 0
				} else if i == n-1 {
					cIdx = 2
				}
				edges[idx].Color = colors[cIdx]
			}
			continue
		}

		// Multiple corners: cycle Cyan / Magenta / Yellow across corner-delimited chains
		spline := 0
		initialColor := ColorBlack
		switchColor(&color, &seed, ColorBlack)
		initialColor = color

		for i := 0; i < n; i++ {
			idx := (firstCorner + i) % n
			if i > 0 {
				prev := (idx + n - 1) % n
				if isCorner(edges[prev].Direction(1.0), edges[idx].Direction(0.0), crossThresh) {
					spline++
					banned := ColorBlack
					if spline == cornerCount-1 {
						banned = initialColor
					}
					switchColor(&color, &seed, banned)
				}
			}
			edges[idx].Color = color
		}
	}
}
