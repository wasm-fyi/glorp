package main

import "math"

const MaxClipVerts = 64

type Vertex struct {
	X, Y, Z, W float64
	U, V       float64
	R, G, B    float64
}

type Plane struct {
	A, B, C, D float64
}

func (p Plane) Eval(v Vertex) float64 {
	return p.A*v.X + p.B*v.Y + p.C*v.Z + p.D*v.W
}

type Mat4 [16]float64

func Mat4Mul(a, b Mat4) Mat4 {
	var out Mat4
	for col := 0; col < 4; col++ {
		for row := 0; row < 4; row++ {
			sum := 0.0
			for k := 0; k < 4; k++ {
				sum += a[k*4+row] * b[col*4+k]
			}
			out[col*4+row] = sum
		}
	}
	return out
}

func Mat4Transform(m Mat4, x, y, z, w float64) (float64, float64, float64, float64) {
	rx := m[0]*x + m[4]*y + m[8]*z + m[12]*w
	ry := m[1]*x + m[5]*y + m[9]*z + m[13]*w
	rz := m[2]*x + m[6]*y + m[10]*z + m[14]*w
	rw := m[3]*x + m[7]*y + m[11]*z + m[15]*w
	return rx, ry, rz, rw
}

func MakePerspective(fovY, aspect, near, far float64) Mat4 {
	f := 1.0 / math.Tan(fovY*0.5)
	nf := 1.0 / (near - far)
	var m Mat4
	m[0] = f / aspect
	m[5] = f
	m[10] = (far + near) * nf
	m[11] = -1.0
	m[14] = (2.0 * far * near) * nf
	return m
}

func MakeRotY(angle float64) Mat4 {
	c := math.Cos(angle)
	s := math.Sin(angle)
	var m Mat4
	m[0] = c
	m[2] = -s
	m[5] = 1.0
	m[8] = s
	m[10] = c
	m[15] = 1.0
	return m
}

func MakeRotX(angle float64) Mat4 {
	c := math.Cos(angle)
	s := math.Sin(angle)
	var m Mat4
	m[0] = 1.0
	m[5] = c
	m[6] = s
	m[9] = -s
	m[10] = c
	m[15] = 1.0
	return m
}

func MakeTranslate(tx, ty, tz float64) Mat4 {
	var m Mat4
	m[0] = 1.0
	m[5] = 1.0
	m[10] = 1.0
	m[12] = tx
	m[13] = ty
	m[14] = tz
	m[15] = 1.0
	return m
}

type Clipper struct {
	Planes [6]Plane
	bufA   [MaxClipVerts]Vertex
	bufB   [MaxClipVerts]Vertex
}

func DefaultClipFrustum() [6]Plane {
	return [6]Plane{
		{1, 0, 0, 1},   // Left:   x + w >= 0
		{-1, 0, 0, 1},  // Right: -x + w >= 0
		{0, 1, 0, 1},   // Bottom: y + w >= 0
		{0, -1, 0, 1},  // Top:   -y + w >= 0
		{0, 0, 1, 1},   // Near:   z + w >= 0
		{0, 0, -1, 1},  // Far:   -z + w >= 0
	}
}

func lerpVertex(a, b Vertex, t float64) Vertex {
	return Vertex{
		X: a.X + (b.X-a.X)*t,
		Y: a.Y + (b.Y-a.Y)*t,
		Z: a.Z + (b.Z-a.Z)*t,
		W: a.W + (b.W-a.W)*t,
		U: a.U + (b.U-a.U)*t,
		V: a.V + (b.V-a.V)*t,
		R: a.R + (b.R-a.R)*t,
		G: a.G + (b.G-a.G)*t,
		B: a.B + (b.B-a.B)*t,
	}
}

func clipAgainstPlane(in []Vertex, out *[MaxClipVerts]Vertex, plane Plane) int {
	n := len(in)
	if n == 0 {
		return 0
	}
	const eps = 1e-11
	outN := 0

	prev := in[n-1]
	dPrev := plane.Eval(prev)
	inPrev := dPrev >= -eps

	for i := 0; i < n; i++ {
		curr := in[i]
		dCurr := plane.Eval(curr)
		inCurr := dCurr >= -eps

		if inCurr != inPrev {
			denom := dPrev - dCurr
			t := 0.5
			if math.Abs(denom) > 1e-15 {
				t = dPrev / denom
				if t < 0.0 {
					t = 0.0
				} else if t > 1.0 {
					t = 1.0
				}
			}
			if outN < MaxClipVerts {
				out[outN] = lerpVertex(prev, curr, t)
				outN++
			}
		}

		if inCurr && outN < MaxClipVerts {
			out[outN] = curr
			outN++
		}

		prev = curr
		dPrev = dCurr
		inPrev = inCurr
	}

	return outN
}

func (c *Clipper) ClipPolygon(verts []Vertex) []Vertex {
	n := len(verts)
	if n < 3 || n > MaxClipVerts {
		return nil
	}
	copy(c.bufA[:n], verts)

	inBuf := &c.bufA
	outBuf := &c.bufB
	count := n

	for p := 0; p < 6; p++ {
		if count < 3 {
			return nil
		}
		count = clipAgainstPlane(inBuf[:count], outBuf, c.Planes[p])
		inBuf, outBuf = outBuf, inBuf
	}

	if count < 3 {
		return nil
	}
	return inBuf[:count]
}

// ComputeNDCArea divides clipped vertices by w and computes 2D shoelace area in NDC.
func ComputeNDCArea(verts []Vertex) float64 {
	n := len(verts)
	if n < 3 {
		return 0.0
	}
	sum := 0.0
	prev := verts[n-1]
	px := prev.X / prev.W
	py := prev.Y / prev.W
	for i := 0; i < n; i++ {
		cur := verts[i]
		cx := cur.X / cur.W
		cy := cur.Y / cur.W
		sum += px*cy - cx*py
		px, py = cx, cy
	}
	return math.Abs(sum) * 0.5
}
