package main

import "math"

const (
	Width  = 192
	Height = 144
	NumPix = Width * Height
)

type ToonTarget struct {
	Color       [NumPix]uint32
	Depth       [NumPix]float32
	Normal      [NumPix]Vec3
	OutlineMask [NumPix]uint8
	EdgeMask    [NumPix]uint8
	SobelEdges  int
	HullPixels  int
	ToonPixels  int
}

type DrawObject struct {
	MeshIdx     int
	Model       Mat4
	BaseColor   Vec3
	SpecColor   Vec3
	RimColor    Vec3
	OutlineThick float32
	ViewDepth   float32
}

func (t *ToonTarget) Clear() {
	for i := 0; i < NumPix; i++ {
		// Cel-shaded sky gradient background
		y := i / Width
		g := uint32(198 - (y * 42 / Height))
		b := uint32(235 - (y * 30 / Height))
		t.Color[i] = (uint32(165) << 16) | (g << 8) | b
		t.Depth[i] = 1.0
		t.Normal[i] = Vec3{0, 0, 1}
		t.OutlineMask[i] = 0
	}
	t.SobelEdges = 0
	t.HullPixels = 0
	t.ToonPixels = 0
}

type ScreenVertex struct {
	SX, SY float32
	Z      float32
	InvW   float32
	ViewP  Vec3
	ViewN  Vec3
}

func projectVertex(vPos, vNorm Vec3, model, view, proj Mat4, outlineExtrude float32) (ScreenVertex, bool) {
	extruded := v3Add(vPos, v3Mul(vNorm, outlineExtrude))
	wp := mat4MulVec4(model, Vec4{extruded.X, extruded.Y, extruded.Z, 1.0})
	vp := mat4MulVec4(view, wp)
	cp := mat4MulVec4(proj, vp)
	if cp.W <= 0.15 {
		return ScreenVertex{}, false
	}
	invW := 1.0 / cp.W
	ndcX := cp.X * invW
	ndcY := cp.Y * invW
	ndcZ := cp.Z * invW
	vn := v3Norm(mat4MulDir(view, mat4MulDir(model, vNorm)))
	return ScreenVertex{
		SX:    (ndcX*0.5 + 0.5) * float32(Width),
		SY:    (0.5 - ndcY*0.5) * float32(Height),
		Z:     ndcZ*0.5 + 0.5,
		InvW:  invW,
		ViewP: Vec3{vp.X, vp.Y, vp.Z},
		ViewN: vn,
	}, true
}

func edgeFunc(ax, ay, bx, by, cx, cy float32) float32 {
	return (bx-ax)*(cy-ay) - (by-ay)*(cx-ax)
}

func quantizeToonRamp(ndotl float32) float32 {
	// 4-band quantized NPR ramp with crisp smoothstep edges
	smooth := func(edge, x float32) float32 {
		t := (x - (edge - 0.025)) / 0.05
		if t < 0 {
			t = 0
		} else if t > 1 {
			t = 1
		}
		return t * t * (3 - 2*t)
	}
	r := float32(0.24)
	r += 0.24 * smooth(0.04, ndotl)
	r += 0.28 * smooth(0.36, ndotl)
	r += 0.24 * smooth(0.72, ndotl)
	return r
}

func clampU8(x float32) uint32 {
	if x < 0 {
		return 0
	}
	if x > 255 {
		return 255
	}
	return uint32(x)
}

func packRGB(c Vec3) uint32 {
	return (clampU8(c.X*255.0) << 16) | (clampU8(c.Y*255.0) << 8) | clampU8(c.Z*255.0)
}

func (t *ToonTarget) RenderInvertedHull(m *Mesh, obj DrawObject, view, proj Mat4) {
	ink := uint32((20 << 16) | (16 << 8) | 28)
	for ti := 0; ti < m.NumTris; ti++ {
		tri := m.Tris[ti]
		v0, ok0 := projectVertex(m.Verts[tri.I0].Pos, m.Verts[tri.I0].Normal, obj.Model, view, proj, obj.OutlineThick)
		v1, ok1 := projectVertex(m.Verts[tri.I1].Pos, m.Verts[tri.I1].Normal, obj.Model, view, proj, obj.OutlineThick)
		v2, ok2 := projectVertex(m.Verts[tri.I2].Pos, m.Verts[tri.I2].Normal, obj.Model, view, proj, obj.OutlineThick)
		if !ok0 || !ok1 || !ok2 {
			continue
		}
		// Inverted-hull: ONLY rasterize backfaces (positive screen-space area in flipped Y = backface)
		area := edgeFunc(v0.SX, v0.SY, v1.SX, v1.SY, v2.SX, v2.SY)
		if area >= -0.05 {
			continue
		}
		// Flip to positive area for barycentrics
		a, b, c := v0, v2, v1
		area = -area
		invArea := 1.0 / area

		minX := int(math.Floor(float64(min3(a.SX, b.SX, c.SX))))
		maxX := int(math.Ceil(float64(max3(a.SX, b.SX, c.SX))))
		minY := int(math.Floor(float64(min3(a.SY, b.SY, c.SY))))
		maxY := int(math.Ceil(float64(max3(a.SY, b.SY, c.SY))))
		if minX < 0 {
			minX = 0
		}
		if minY < 0 {
			minY = 0
		}
		if maxX >= Width {
			maxX = Width - 1
		}
		if maxY >= Height {
			maxY = Height - 1
		}

		for y := minY; y <= maxY; y++ {
			py := float32(y) + 0.5
			for x := minX; x <= maxX; x++ {
				px := float32(x) + 0.5
				w0 := edgeFunc(b.SX, b.SY, c.SX, c.SY, px, py)
				w1 := edgeFunc(c.SX, c.SY, a.SX, a.SY, px, py)
				w2 := edgeFunc(a.SX, a.SY, b.SX, b.SY, px, py)
				if w0 < 0 || w1 < 0 || w2 < 0 {
					continue
				}
				z := (w0*a.Z + w1*b.Z + w2*c.Z)*invArea + 0.0008
				idx := y*Width + x
				if z < t.Depth[idx] && z > 0.0 {
					t.Depth[idx] = z
					t.Color[idx] = ink
					t.OutlineMask[idx] = 1
					t.HullPixels++
				}
			}
		}
	}
}

func (t *ToonTarget) RenderToonPass(m *Mesh, obj DrawObject, view, proj Mat4, lightViewDir Vec3) {
	for ti := 0; ti < m.NumTris; ti++ {
		tri := m.Tris[ti]
		v0, ok0 := projectVertex(m.Verts[tri.I0].Pos, m.Verts[tri.I0].Normal, obj.Model, view, proj, 0.0)
		v1, ok1 := projectVertex(m.Verts[tri.I1].Pos, m.Verts[tri.I1].Normal, obj.Model, view, proj, 0.0)
		v2, ok2 := projectVertex(m.Verts[tri.I2].Pos, m.Verts[tri.I2].Normal, obj.Model, view, proj, 0.0)
		if !ok0 || !ok1 || !ok2 {
			continue
		}
		// Standard front-face keep
		area := edgeFunc(v0.SX, v0.SY, v1.SX, v1.SY, v2.SX, v2.SY)
		if area <= 0.05 {
			continue
		}
		invArea := 1.0 / area

		minX := int(math.Floor(float64(min3(v0.SX, v1.SX, v2.SX))))
		maxX := int(math.Ceil(float64(max3(v0.SX, v1.SX, v2.SX))))
		minY := int(math.Floor(float64(min3(v0.SY, v1.SY, v2.SY))))
		maxY := int(math.Ceil(float64(max3(v0.SY, v1.SY, v2.SY))))
		if minX < 0 {
			minX = 0
		}
		if minY < 0 {
			minY = 0
		}
		if maxX >= Width {
			maxX = Width - 1
		}
		if maxY >= Height {
			maxY = Height - 1
		}

		for y := minY; y <= maxY; y++ {
			py := float32(y) + 0.5
			for x := minX; x <= maxX; x++ {
				px := float32(x) + 0.5
				w0 := edgeFunc(v1.SX, v1.SY, v2.SX, v2.SY, px, py)
				w1 := edgeFunc(v2.SX, v2.SY, v0.SX, v0.SY, px, py)
				w2 := edgeFunc(v0.SX, v0.SY, v1.SX, v1.SY, px, py)
				if w0 < 0 || w1 < 0 || w2 < 0 {
					continue
				}
				b0, b1, b2 := w0*invArea, w1*invArea, w2*invArea
				z := b0*v0.Z + b1*v1.Z + b2*v2.Z
				idx := y*Width + x
				if z >= t.Depth[idx] || z <= 0.0 {
					continue
				}

				iw0, iw1, iw2 := b0*v0.InvW, b1*v1.InvW, b2*v2.InvW
				invW := iw0 + iw1 + iw2
				if invW < 1e-8 {
					continue
				}
				wScale := 1.0 / invW

				nx := (iw0*v0.ViewN.X + iw1*v1.ViewN.X + iw2*v2.ViewN.X) * wScale
				ny := (iw0*v0.ViewN.Y + iw1*v1.ViewN.Y + iw2*v2.ViewN.Y) * wScale
				nz := (iw0*v0.ViewN.Z + iw1*v1.ViewN.Z + iw2*v2.ViewN.Z) * wScale
				n := v3Norm(Vec3{nx, ny, nz})

				pxV := (iw0*v0.ViewP.X + iw1*v1.ViewP.X + iw2*v2.ViewP.X) * wScale
				pyV := (iw0*v0.ViewP.Y + iw1*v1.ViewP.Y + iw2*v2.ViewP.Y) * wScale
				pzV := (iw0*v0.ViewP.Z + iw1*v1.ViewP.Z + iw2*v2.ViewP.Z) * wScale
				viewDir := v3Norm(Vec3{-pxV, -pyV, -pzV})

				ndotl := v3Dot(n, lightViewDir)
				ramp := quantizeToonRamp(ndotl)

				// Stylized hard-threshold specular band
				halfVec := v3Norm(v3Add(lightViewDir, viewDir))
				ndoth := v3Dot(n, halfVec)
				specBand := float32(0.0)
				if ndoth > 0.0 && ndotl > 0.1 {
					sp := float32(math.Pow(float64(ndoth), 28.0))
					if sp > 0.42 {
						specBand = 0.85
					} else if sp > 0.25 {
						specBand = 0.25
					}
				}

				// Stylized Fresnel rim band
				ndotv := v3Dot(n, viewDir)
				if ndotv < 0 {
					ndotv = 0
				}
				rim := float32(0.0)
				if (1.0 - ndotv) > 0.68 && ndotl > -0.2 {
					rim = 0.45
				}

				shaded := Vec3{
					obj.BaseColor.X*ramp + obj.SpecColor.X*specBand + obj.RimColor.X*rim,
					obj.BaseColor.Y*ramp + obj.SpecColor.Y*specBand + obj.RimColor.Y*rim,
					obj.BaseColor.Z*ramp + obj.SpecColor.Z*specBand + obj.RimColor.Z*rim,
				}
				t.Depth[idx] = z
				t.Normal[idx] = n
				t.Color[idx] = packRGB(shaded)
				t.OutlineMask[idx] = 0
				t.ToonPixels++
			}
		}
	}
}

func (t *ToonTarget) SobelEdgePostpass() {
	for i := 0; i < NumPix; i++ {
		t.EdgeMask[i] = 0
	}
	for y := 1; y < Height-1; y++ {
		for x := 1; x < Width-1; x++ {
			idx := y*Width + x
			if t.Depth[idx] >= 0.9999 {
				continue
			}
			// 3x3 Sobel on Depth
			d00 := t.Depth[(y-1)*Width+(x-1)]
			d01 := t.Depth[(y-1)*Width+x]
			d02 := t.Depth[(y-1)*Width+(x+1)]
			d10 := t.Depth[y*Width+(x-1)]
			d12 := t.Depth[y*Width+(x+1)]
			d20 := t.Depth[(y+1)*Width+(x-1)]
			d21 := t.Depth[(y+1)*Width+x]
			d22 := t.Depth[(y+1)*Width+(x+1)]

			gxD := (d02 + 2*d12 + d22) - (d00 + 2*d10 + d20)
			gyD := (d20 + 2*d21 + d22) - (d00 + 2*d01 + d02)
			magD := float32(math.Sqrt(float64(gxD*gxD + gyD*gyD)))

			// 3x3 Sobel on Normal components
			n00 := t.Normal[(y-1)*Width+(x-1)]
			n01 := t.Normal[(y-1)*Width+x]
			n02 := t.Normal[(y-1)*Width+(x+1)]
			n10 := t.Normal[y*Width+(x-1)]
			n12 := t.Normal[y*Width+(x+1)]
			n20 := t.Normal[(y+1)*Width+(x-1)]
			n21 := t.Normal[(y+1)*Width+x]
			n22 := t.Normal[(y+1)*Width+(x+1)]

			gxNx := (n02.X + 2*n12.X + n22.X) - (n00.X + 2*n10.X + n20.X)
			gyNx := (n20.X + 2*n21.X + n22.X) - (n00.X + 2*n01.X + n02.X)
			gxNy := (n02.Y + 2*n12.Y + n22.Y) - (n00.Y + 2*n10.Y + n20.Y)
			gyNy := (n20.Y + 2*n21.Y + n22.Y) - (n00.Y + 2*n01.Y + n02.Y)
			gxNz := (n02.Z + 2*n12.Z + n22.Z) - (n00.Z + 2*n10.Z + n20.Z)
			gyNz := (n20.Z + 2*n21.Z + n22.Z) - (n00.Z + 2*n01.Z + n02.Z)

			magN := gxNx*gxNx + gyNx*gyNx + gxNy*gxNy + gyNy*gyNy + gxNz*gxNz + gyNz*gyNz
			if magD > 0.045 || magN > 1.85 {
				t.EdgeMask[idx] = 1
			}
		}
	}

	ink := uint32((22 << 16) | (18 << 8) | 30)
	for i := 0; i < NumPix; i++ {
		if t.EdgeMask[i] != 0 {
			t.Color[i] = ink
			t.SobelEdges++
		}
	}
}

func min3(a, b, c float32) float32 {
	m := a
	if b < m {
		m = b
	}
	if c < m {
		m = c
	}
	return m
}

func max3(a, b, c float32) float32 {
	m := a
	if b > m {
		m = b
	}
	if c > m {
		m = c
	}
	return m
}
