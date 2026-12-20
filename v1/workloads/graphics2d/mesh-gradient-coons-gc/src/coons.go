package main

type Vec2 struct {
	X, Y float32
}

type Color4 struct {
	R, G, B, A float32
}

type CubicVec2 struct {
	P [4]Vec2
}

type CubicColor struct {
	C [4]Color4
}

type CoonsPatch struct {
	Top    CubicVec2
	Bottom CubicVec2
	Left   CubicVec2
	Right  CubicVec2

	CTop    CubicColor
	CBottom CubicColor
	CLeft   CubicColor
	CRight  CubicColor
}

func (cb *CubicVec2) Eval(t float32) Vec2 {
	u := 1.0 - t
	u2 := u * u
	t2 := t * t
	b0 := u2 * u
	b1 := 3.0 * u2 * t
	b2 := 3.0 * u * t2
	b3 := t2 * t
	return Vec2{
		X: b0*cb.P[0].X + b1*cb.P[1].X + b2*cb.P[2].X + b3*cb.P[3].X,
		Y: b0*cb.P[0].Y + b1*cb.P[1].Y + b2*cb.P[2].Y + b3*cb.P[3].Y,
	}
}

func (cc *CubicColor) Eval(t float32) Color4 {
	u := 1.0 - t
	u2 := u * u
	t2 := t * t
	b0 := u2 * u
	b1 := 3.0 * u2 * t
	b2 := 3.0 * u * t2
	b3 := t2 * t
	return Color4{
		R: b0*cc.C[0].R + b1*cc.C[1].R + b2*cc.C[2].R + b3*cc.C[3].R,
		G: b0*cc.C[0].G + b1*cc.C[1].G + b2*cc.C[2].G + b3*cc.C[3].G,
		B: b0*cc.C[0].B + b1*cc.C[1].B + b2*cc.C[2].B + b3*cc.C[3].B,
		A: b0*cc.C[0].A + b1*cc.C[1].A + b2*cc.C[2].A + b3*cc.C[3].A,
	}
}

func (p *CoonsPatch) Eval(u, v float32) (Vec2, Color4) {
	iu := 1.0 - u
	iv := 1.0 - v

	// Geometric Coons surface: S(u,v) = Lc(u,v) + Ld(u,v) - B(u,v)
	pt := p.Top.Eval(u)
	pb := p.Bottom.Eval(u)
	pl := p.Left.Eval(v)
	pr := p.Right.Eval(v)

	c00 := p.Top.P[0]
	c10 := p.Top.P[3]
	c01 := p.Bottom.P[0]
	c11 := p.Bottom.P[3]

	bx := iu*iv*c00.X + u*iv*c10.X + iu*v*c01.X + u*v*c11.X
	by := iu*iv*c00.Y + u*iv*c10.Y + iu*v*c01.Y + u*v*c11.Y

	pos := Vec2{
		X: iv*pt.X + v*pb.X + iu*pl.X + u*pr.X - bx,
		Y: iv*pt.Y + v*pb.Y + iu*pl.Y + u*pr.Y - by,
	}

	// Tensor-product Coons color interpolation
	ct := p.CTop.Eval(u)
	cb := p.CBottom.Eval(u)
	cl := p.CLeft.Eval(v)
	cr := p.CRight.Eval(v)

	cc00 := p.CTop.C[0]
	cc10 := p.CTop.C[3]
	cc01 := p.CBottom.C[0]
	cc11 := p.CBottom.C[3]

	col := Color4{
		R: iv*ct.R + v*cb.R + iu*cl.R + u*cr.R - (iu*iv*cc00.R + u*iv*cc10.R + iu*v*cc01.R + u*v*cc11.R),
		G: iv*ct.G + v*cb.G + iu*cl.G + u*cr.G - (iu*iv*cc00.G + u*iv*cc10.G + iu*v*cc01.G + u*v*cc11.G),
		B: iv*ct.B + v*cb.B + iu*cl.B + u*cr.B - (iu*iv*cc00.B + u*iv*cc10.B + iu*v*cc01.B + u*v*cc11.B),
		A: iv*ct.A + v*cb.A + iu*cl.A + u*cr.A - (iu*iv*cc00.A + u*iv*cc10.A + iu*v*cc01.A + u*v*cc11.A),
	}
	return pos, col
}

type Vertex struct {
	Pos Vec2
	Col Color4
}

func edgeFn(a, b Vec2, cx, cy float32) float32 {
	return (cx-a.X)*(b.Y-a.Y) - (cy-a.Y)*(b.X-a.X)
}

func clampU8f(v float32) byte {
	if v <= 0.0 {
		return 0
	}
	if v >= 255.0 {
		return 255
	}
	return byte(v + 0.5)
}

func minF3(a, b, c float32) float32 {
	m := a
	if b < m {
		m = b
	}
	if c < m {
		m = c
	}
	return m
}

func maxF3(a, b, c float32) float32 {
	m := a
	if b > m {
		m = b
	}
	if c > m {
		m = c
	}
	return m
}

func rasterTriangle(v0, v1, v2 Vertex, fb []byte, w, h int) {
	area := edgeFn(v0.Pos, v1.Pos, v2.Pos.X, v2.Pos.Y)
	if area < 0 {
		v1, v2 = v2, v1
		area = -area
	}
	if area < 1e-4 {
		return
	}
	invArea := 1.0 / area

	minX := int(minF3(v0.Pos.X, v1.Pos.X, v2.Pos.X))
	maxX := int(maxF3(v0.Pos.X, v1.Pos.X, v2.Pos.X)) + 1
	minY := int(minF3(v0.Pos.Y, v1.Pos.Y, v2.Pos.Y))
	maxY := int(maxF3(v0.Pos.Y, v1.Pos.Y, v2.Pos.Y)) + 1

	if minX < 0 {
		minX = 0
	}
	if minY < 0 {
		minY = 0
	}
	if maxX >= w {
		maxX = w - 1
	}
	if maxY >= h {
		maxY = h - 1
	}

	for y := minY; y <= maxY; y++ {
		py := float32(y) + 0.5
		for x := minX; x <= maxX; x++ {
			px := float32(x) + 0.5
			w0 := edgeFn(v1.Pos, v2.Pos, px, py)
			w1 := edgeFn(v2.Pos, v0.Pos, px, py)
			w2 := edgeFn(v0.Pos, v1.Pos, px, py)
			if w0 >= -1e-4 && w1 >= -1e-4 && w2 >= -1e-4 {
				l0 := w0 * invArea
				l1 := w1 * invArea
				l2 := w2 * invArea
				r := (l0*v0.Col.R + l1*v1.Col.R + l2*v2.Col.R) * 255.0
				g := (l0*v0.Col.G + l1*v1.Col.G + l2*v2.Col.G) * 255.0
				b := (l0*v0.Col.B + l1*v1.Col.B + l2*v2.Col.B) * 255.0
				a := (l0*v0.Col.A + l1*v1.Col.A + l2*v2.Col.A) * 255.0

				idx := (y*w + x) * 4
				fb[idx+0] = clampU8f(r)
				fb[idx+1] = clampU8f(g)
				fb[idx+2] = clampU8f(b)
				fb[idx+3] = clampU8f(a)
			}
		}
	}
}

func makeEdgeColor(c0, c1 Color4, shift float32) CubicColor {
	m1 := Color4{
		R: c0.R*0.67 + c1.R*0.33 + shift,
		G: c0.G*0.67 + c1.G*0.33 - shift*0.5,
		B: c0.B*0.67 + c1.B*0.33 + shift*0.5,
		A: 1.0,
	}
	m2 := Color4{
		R: c0.R*0.33 + c1.R*0.67 - shift*0.5,
		G: c0.G*0.33 + c1.G*0.67 + shift,
		B: c0.B*0.33 + c1.B*0.67 - shift*0.5,
		A: 1.0,
	}
	return CubicColor{C: [4]Color4{c0, m1, m2, c1}}
}

func RasterizePatch(patch *CoonsPatch, grid *[17][17]Vertex, steps int, fb []byte, w, h int) {
	inv := float32(1.0) / float32(steps)
	for j := 0; j <= steps; j++ {
		v := float32(j) * inv
		for i := 0; i <= steps; i++ {
			u := float32(i) * inv
			pos, col := patch.Eval(u, v)
			grid[j][i] = Vertex{Pos: pos, Col: col}
		}
	}

	for j := 0; j < steps; j++ {
		for i := 0; i < steps; i++ {
			v00 := grid[j][i]
			v10 := grid[j][i+1]
			v01 := grid[j+1][i]
			v11 := grid[j+1][i+1]
			rasterTriangle(v00, v10, v11, fb, w, h)
			rasterTriangle(v00, v11, v01, fb, w, h)
		}
	}
}
