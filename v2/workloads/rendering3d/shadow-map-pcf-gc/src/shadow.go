package main

import "math"

const (
	ShadowW = 128
	ShadowH = 128
	FbW     = 96
	FbH     = 72
)

var (
	gShadowMap [ShadowW * ShadowH]float32
	gDepthBuf  [FbW * FbH]float32
	gColorBuf  [FbW * FbH * 4]byte
)

type RenderStats struct {
	ShadowPixels uint32
	MainPixels   uint32
	PcfLitSum    uint64
}

func edgeFn(ax, ay, bx, by, cx, cy float32) float32 {
	return (cx-ax)*(by-ay) - (cy-ay)*(bx-ax)
}

func min3f(a, b, c float32) float32 {
	m := a
	if b < m {
		m = b
	}
	if c < m {
		m = c
	}
	return m
}

func max3f(a, b, c float32) float32 {
	m := a
	if b > m {
		m = b
	}
	if c > m {
		m = c
	}
	return m
}

func mini(a, b int) int {
	if a < b {
		return a
	}
	return b
}

func maxi(a, b int) int {
	if a > b {
		return a
	}
	return b
}

// Pass 1: Orthographic depth-only rasterization from light viewpoint
func renderShadowPass(mesh *SceneMesh, lightVP Mat4, stats *RenderStats) {
	for i := 0; i < len(gShadowMap); i++ {
		gShadowMap[i] = 1.0
	}

	fw := float32(ShadowW)
	fh := float32(ShadowH)

	for ti := 0; ti < mesh.NumTris; ti++ {
		tri := &mesh.Tris[ti]
		var sx, sy, sz [3]float32
		for k := 0; k < 3; k++ {
			p := tri.V[k]
			c := mat4MulVec4(lightVP, Vec4{p.X, p.Y, p.Z, 1.0})
			invW := float32(1.0)
			if c.W != 0 {
				invW = 1.0 / c.W
			}
			ndcX := c.X * invW
			ndcY := c.Y * invW
			ndcZ := c.Z * invW
			sx[k] = (ndcX*0.5 + 0.5) * fw
			sy[k] = (0.5 - ndcY*0.5) * fh
			sz[k] = ndcZ
		}

		area := edgeFn(sx[0], sy[0], sx[1], sy[1], sx[2], sy[2])
		if math.Abs(float64(area)) < 1e-4 {
			continue
		}
		invArea := 1.0 / area

		minX := maxi(0, int(math.Floor(float64(min3f(sx[0], sx[1], sx[2])))))
		maxX := mini(ShadowW-1, int(math.Ceil(float64(max3f(sx[0], sx[1], sx[2])))))
		minY := maxi(0, int(math.Floor(float64(min3f(sy[0], sy[1], sy[2])))))
		maxY := mini(ShadowH-1, int(math.Ceil(float64(max3f(sy[0], sy[1], sy[2])))))

		for y := minY; y <= maxY; y++ {
			py := float32(y) + 0.5
			for x := minX; x <= maxX; x++ {
				px := float32(x) + 0.5
				w0 := edgeFn(sx[1], sy[1], sx[2], sy[2], px, py) * invArea
				w1 := edgeFn(sx[2], sy[2], sx[0], sy[0], px, py) * invArea
				w2 := edgeFn(sx[0], sy[0], sx[1], sy[1], px, py) * invArea

				if w0 >= -1e-4 && w1 >= -1e-4 && w2 >= -1e-4 {
					z := w0*sz[0] + w1*sz[1] + w2*sz[2]
					if z >= 0.0 && z <= 1.0 {
						idx := y*ShadowW + x
						if z < gShadowMap[idx] {
							gShadowMap[idx] = z
							stats.ShadowPixels++
						}
					}
				}
			}
		}
	}
}

// 9-tap 3x3 PCF filter with clamped slope-scale depth bias
func sampleShadowPCF(lightVP Mat4, worldPos Vec3, ndotl float32) float32 {
	lc := mat4MulVec4(lightVP, Vec4{worldPos.X, worldPos.Y, worldPos.Z, 1.0})
	if lc.W <= 1e-5 {
		return 1.0
	}
	invW := 1.0 / lc.W
	u := (lc.X*invW)*0.5 + 0.5
	v := 0.5 - (lc.Y*invW)*0.5
	z := lc.Z * invW

	if u < 0.0 || u > 1.0 || v < 0.0 || v > 1.0 || z > 1.0 {
		return 1.0
	}

	// Bias-clamped slope-scale offset
	bias := clampf(0.006*(1.0-ndotl)+0.0025, 0.0025, 0.018)
	zRef := z - bias

	cx := int(u * float32(ShadowW))
	cy := int(v * float32(ShadowH))

	lit := float32(0.0)
	for dy := -1; dy <= 1; dy++ {
		sy := cy + dy
		if sy < 0 {
			sy = 0
		} else if sy >= ShadowH {
			sy = ShadowH - 1
		}
		for dx := -1; dx <= 1; dx++ {
			sx := cx + dx
			if sx < 0 {
				sx = 0
			} else if sx >= ShadowW {
				sx = ShadowW - 1
			}
			if zRef <= gShadowMap[sy*ShadowW+sx] {
				lit += 1.0
			}
		}
	}
	return lit / 9.0
}

func quantByte(v float32) byte {
	c := clampf(v, 0.0, 1.0)
	return byte(math.Sqrt(float64(c))*255.0 + 0.5)
}

// Pass 2: Main camera pass evaluating 3x3 PCF shadow mapping
func renderMainPassPCF(mesh *SceneMesh, camPos Vec3, camVP, lightVP Mat4, lightDir Vec3, stats *RenderStats) {
	for y := 0; y < FbH; y++ {
		t := float32(y) / float32(FbH-1)
		r := quantByte(0.14 + 0.35*t)
		g := quantByte(0.20 + 0.42*t)
		b := quantByte(0.32 + 0.48*t)
		for x := 0; x < FbW; x++ {
			idx := y*FbW + x
			gDepthBuf[idx] = 1.0
			p := idx * 4
			gColorBuf[p+0] = r
			gColorBuf[p+1] = g
			gColorBuf[p+2] = b
			gColorBuf[p+3] = 255
		}
	}

	fw := float32(FbW)
	fh := float32(FbH)

	for ti := 0; ti < mesh.NumTris; ti++ {
		tri := &mesh.Tris[ti]
		var sx, sy, sz, invW [3]float32
		var culled bool
		for k := 0; k < 3; k++ {
			p := tri.V[k]
			c := mat4MulVec4(camVP, Vec4{p.X, p.Y, p.Z, 1.0})
			if c.W <= 0.1 {
				culled = true
				break
			}
			iw := 1.0 / c.W
			invW[k] = iw
			sx[k] = ((c.X*iw)*0.5 + 0.5) * fw
			sy[k] = (0.5 - (c.Y*iw)*0.5) * fh
			sz[k] = c.Z * iw
		}
		if culled {
			continue
		}

		area := edgeFn(sx[0], sy[0], sx[1], sy[1], sx[2], sy[2])
		if area >= -1e-4 {
			// Backface cull (CCW front faces have negative screen area with Y-down)
			continue
		}
		invArea := 1.0 / area

		minX := maxi(0, int(math.Floor(float64(min3f(sx[0], sx[1], sx[2])))))
		maxX := mini(FbW-1, int(math.Ceil(float64(max3f(sx[0], sx[1], sx[2])))))
		minY := maxi(0, int(math.Floor(float64(min3f(sy[0], sy[1], sy[2])))))
		maxY := mini(FbH-1, int(math.Ceil(float64(max3f(sy[0], sy[1], sy[2])))))

		n := tri.Normal
		ndotl := v3Dot(n, lightDir)
		if ndotl < 0 {
			ndotl = 0
		}

		for y := minY; y <= maxY; y++ {
			py := float32(y) + 0.5
			for x := minX; x <= maxX; x++ {
				px := float32(x) + 0.5
				b0 := edgeFn(sx[1], sy[1], sx[2], sy[2], px, py) * invArea
				b1 := edgeFn(sx[2], sy[2], sx[0], sy[0], px, py) * invArea
				b2 := edgeFn(sx[0], sy[0], sx[1], sy[1], px, py) * invArea

				if b0 >= 0 && b1 >= 0 && b2 >= 0 {
					// Perspective-correct weights
					pw0 := b0 * invW[0]
					pw1 := b1 * invW[1]
					pw2 := b2 * invW[2]
					pwSum := pw0 + pw1 + pw2
					if pwSum <= 1e-8 {
						continue
					}
					invSum := 1.0 / pwSum
					w0 := pw0 * invSum
					w1 := pw1 * invSum
					w2 := pw2 * invSum

					depth := b0*sz[0] + b1*sz[1] + b2*sz[2]
					idx := y*FbW + x
					if depth >= 0.0 && depth < gDepthBuf[idx] {
						gDepthBuf[idx] = depth
						stats.MainPixels++

						worldPos := Vec3{
							tri.V[0].X*w0 + tri.V[1].X*w1 + tri.V[2].X*w2,
							tri.V[0].Y*w0 + tri.V[1].Y*w1 + tri.V[2].Y*w2,
							tri.V[0].Z*w0 + tri.V[1].Z*w1 + tri.V[2].Z*w2,
						}

						pcf := float32(0.0)
						if ndotl > 0 {
							pcf = sampleShadowPCF(lightVP, worldPos, ndotl)
						}
						stats.PcfLitSum += uint64(pcf * 255.0)

						viewDir := v3Norm(v3Sub(camPos, worldPos))
						halfV := v3Norm(v3Add(lightDir, viewDir))
						spec := float32(math.Pow(float64(clampf(v3Dot(n, halfV), 0, 1)), 24.0)) * 0.35 * pcf

						amb := float32(0.22)
						lit := amb + ndotl*pcf*0.88
						r := tri.Color.X*lit + spec
						g := tri.Color.Y*lit + spec*0.95
						b := tri.Color.Z*lit + spec*0.85

						p := idx * 4
						gColorBuf[p+0] = quantByte(r)
						gColorBuf[p+1] = quantByte(g)
						gColorBuf[p+2] = quantByte(b)
						gColorBuf[p+3] = 255
					}
				}
			}
		}
	}
}
