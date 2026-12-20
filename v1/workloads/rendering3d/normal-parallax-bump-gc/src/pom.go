package main

import "math"

const (
	TexSize = 128
	TexMask = TexSize - 1
	FbW     = 96
	FbH     = 96
)

type Vec3 struct {
	X, Y, Z float64
}

type PomVertex struct {
	Pos     Vec3
	Normal  Vec3
	Tangent Vec3
	Bitang  Vec3
	U, V    float64
}

type PomScene struct {
	DepthTex  [TexSize * TexSize]float64 // 0 = top surface, 1 = deepest crevice
	NormTex   [TexSize * TexSize]Vec3
	AlbedoTex [TexSize * TexSize]Vec3
	FbRGBA    [FbW * FbH]uint32
	ZBuf      [FbW * FbH]float64
}

func vAdd(a, b Vec3) Vec3      { return Vec3{a.X + b.X, a.Y + b.Y, a.Z + b.Z} }
func vSub(a, b Vec3) Vec3      { return Vec3{a.X - b.X, a.Y - b.Y, a.Z - b.Z} }
func vScale(a Vec3, s float64) Vec3 { return Vec3{a.X * s, a.Y * s, a.Z * s} }
func vDot(a, b Vec3) float64   { return a.X*b.X + a.Y*b.Y + a.Z*b.Z }
func vCross(a, b Vec3) Vec3 {
	return Vec3{a.Y*b.Z - a.Z*b.Y, a.Z*b.X - a.X*b.Z, a.X*b.Y - a.Y*b.X}
}
func vNorm(a Vec3) Vec3 {
	l := math.Sqrt(vDot(a, a))
	if l < 1e-8 {
		return Vec3{0, 0, 1}
	}
	inv := 1.0 / l
	return Vec3{a.X * inv, a.Y * inv, a.Z * inv}
}

func clamp01(x float64) float64 {
	if x < 0.0 {
		return 0.0
	}
	if x > 1.0 {
		return 1.0
	}
	return x
}

func lerpF(a, b, t float64) float64 { return a + (b - a)*t }

func smoothstep(e0, e1, x float64) float64 {
	t := clamp01((x - e0) / (e1 - e0))
	return t * t * (3.0 - 2.0*t)
}

func buildStoneReliefTextures(s *PomScene) {
	// Synthesize chiseled masonry blocks with beveled mortar grooves & surface chiseling
	for y := 0; y < TexSize; y++ {
		v := float64(y) / float64(TexSize)
		for x := 0; x < TexSize; x++ {
			u := float64(x) / float64(TexSize)

			// 4 rows of staggered bricks
			row := int(math.Floor(v * 4.0))
			rowF := v*4.0 - float64(row)
			uShift := u*2.0 + float64(row&1)*0.5
			col := int(math.Floor(uShift))
			colF := uShift - float64(col)

			dx := math.Min(colF, 1.0-colF)
			dy := math.Min(rowF, 1.0-rowF) * 0.55
			edge := math.Min(dx, dy)

			brickH := smoothstep(0.03, 0.14, edge)
			grain := 0.08*math.Sin(u*32.0+v*18.0) + 0.05*math.Cos(u*64.0-v*44.0)
			// Central embossed diamond medallion per brick
			cx := (colF - 0.5) * 2.0
			cy := (rowF - 0.5) * 2.0
			med := 0.18 * (1.0 - smoothstep(0.25, 0.55, math.Abs(cx)+math.Abs(cy)))

			height := clamp01(brickH*0.78 + med + grain*brickH)
			idx := y*TexSize + x
			s.DepthTex[idx] = 1.0 - height

			// Albedo: warm limestone brick vs dark mortar
			mortar := 1.0 - brickH
			ar := lerpF(0.62+grain*0.4, 0.24, mortar)
			ag := lerpF(0.54+grain*0.35, 0.22, mortar)
			ab := lerpF(0.45+grain*0.25, 0.20, mortar)
			s.AlbedoTex[idx] = Vec3{clamp01(ar), clamp01(ag), clamp01(ab)}
		}
	}

	// Derive tangent-space normal map via Sobel gradients of height = (1 - depth)
	const strength = 6.5
	for y := 0; y < TexSize; y++ {
		ym := (y - 1) & TexMask
		yp := (y + 1) & TexMask
		for x := 0; x < TexSize; x++ {
			xm := (x - 1) & TexMask
			xp := (x + 1) & TexMask
			h := func(px, py int) float64 { return 1.0 - s.DepthTex[py*TexSize+px] }
			dhdx := (h(xp, ym) + 2.0*h(xp, y) + h(xp, yp)) - (h(xm, ym) + 2.0*h(xm, y) + h(xm, yp))
			dhdy := (h(xm, yp) + 2.0*h(x, yp) + h(xp, yp)) - (h(xm, ym) + 2.0*h(x, ym) + h(xp, ym))
			s.NormTex[y*TexSize+x] = vNorm(Vec3{-dhdx * strength, -dhdy * strength, 1.0})
		}
	}
}

func sampleDepthBilinear(s *PomScene, u, v float64) float64 {
	fu := (u - math.Floor(u)) * float64(TexSize)
	fv := (v - math.Floor(v)) * float64(TexSize)
	x0 := int(math.Floor(fu)) & TexMask
	y0 := int(math.Floor(fv)) & TexMask
	x1 := (x0 + 1) & TexMask
	y1 := (y0 + 1) & TexMask
	tx := fu - math.Floor(fu)
	ty := fv - math.Floor(fv)

	d00 := s.DepthTex[y0*TexSize+x0]
	d10 := s.DepthTex[y0*TexSize+x1]
	d01 := s.DepthTex[y1*TexSize+x0]
	d11 := s.DepthTex[y1*TexSize+x1]
	return lerpF(lerpF(d00, d10, tx), lerpF(d01, d11, tx), ty)
}

func sampleVec3Bilinear(arr *[TexSize * TexSize]Vec3, u, v float64) Vec3 {
	fu := (u - math.Floor(u)) * float64(TexSize)
	fv := (v - math.Floor(v)) * float64(TexSize)
	x0 := int(math.Floor(fu)) & TexMask
	y0 := int(math.Floor(fv)) & TexMask
	x1 := (x0 + 1) & TexMask
	y1 := (y0 + 1) & TexMask
	tx := fu - math.Floor(fu)
	ty := fv - math.Floor(fv)

	a := arr[y0*TexSize+x0]
	b := arr[y0*TexSize+x1]
	c := arr[y1*TexSize+x0]
	d := arr[y1*TexSize+x1]
	return Vec3{
		lerpF(lerpF(a.X, b.X, tx), lerpF(c.X, d.X, tx), ty),
		lerpF(lerpF(a.Y, b.Y, tx), lerpF(c.Y, d.Y, tx), ty),
		lerpF(lerpF(a.Z, b.Z, tx), lerpF(c.Z, d.Z, tx), ty),
	}
}

func steepParallaxOcclusion(s *PomScene, u, v float64, viewTS Vec3, heightScale float64) (float64, float64, float64) {
	vz := math.Abs(viewTS.Z)
	if vz < 0.15 {
		vz = 0.15
	}
	numLayers := lerpF(20.0, 8.0, clamp01(vz))
	layerDepth := 1.0 / numLayers
	du := (viewTS.X / vz) * heightScale / numLayers
	dv := (viewTS.Y / vz) * heightScale / numLayers

	curU, curV := u, v
	curLayerDepth := 0.0
	curTexDepth := sampleDepthBilinear(s, curU, curV)

	prevU, prevV := curU, curV
	prevLayerDepth := 0.0

	steps := int(math.Ceil(numLayers))
	for i := 0; i < steps; i++ {
		if curLayerDepth >= curTexDepth {
			break
		}
		prevU, prevV = curU, curV
		prevLayerDepth = curLayerDepth
		curU -= du
		curV -= dv
		curLayerDepth += layerDepth
		curTexDepth = sampleDepthBilinear(s, curU, curV)
	}

	// 5-step binary refinement between prev and cur
	loU, loV, loD := prevU, prevV, prevLayerDepth
	hiU, hiV, hiD := curU, curV, curTexDepth
	for b := 0; b < 5; b++ {
		midU := 0.5 * (loU + hiU)
		midV := 0.5 * (loV + hiV)
		midRayD := 0.5 * (loD + hiD)
		midTexD := sampleDepthBilinear(s, midU, midV)
		if midRayD < midTexD {
			loU, loV, loD = midU, midV, midRayD
		} else {
			hiU, hiV, hiD = midU, midV, midRayD
		}
	}
	finalU := 0.5 * (loU + hiU)
	finalV := 0.5 * (loV + hiV)
	finalD := sampleDepthBilinear(s, finalU, finalV)
	return finalU, finalV, finalD
}

func parallaxSelfShadow(s *PomScene, u, v, depth float64, lightTS Vec3, heightScale float64) float64 {
	if lightTS.Z <= 0.02 {
		return 0.0
	}
	const shadowSteps = 8
	layerStep := depth / float64(shadowSteps)
	du := (lightTS.X / lightTS.Z) * heightScale / float64(shadowSteps)
	dv := (lightTS.Y / lightTS.Z) * heightScale / float64(shadowSteps)

	curU := u + du
	curV := v + dv
	curD := depth - layerStep
	occ := 0.0
	for i := 1; i < shadowSteps; i++ {
		if curD <= 0.0 {
			break
		}
		texD := sampleDepthBilinear(s, curU, curV)
		if texD < curD {
			pen := (curD - texD) * (1.0 - float64(i)/float64(shadowSteps)) * 3.5
			if pen > occ {
				occ = pen
			}
		}
		curU += du
		curV += dv
		curD -= layerStep
	}
	return 1.0 - clamp01(occ)
}

func packRGBA(c Vec3) uint32 {
	r := uint32(clamp01(c.X)*255.0 + 0.5)
	g := uint32(clamp01(c.Y)*255.0 + 0.5)
	b := uint32(clamp01(c.Z)*255.0 + 0.5)
	return (0xFF << 24) | (b << 16) | (g << 8) | r
}

func edgeFn(ax, ay, bx, by, cx, cy float64) float64 {
	return (bx-ax)*(cy-ay) - (by-ay)*(cx-ax)
}

func renderPomQuad(s *PomScene, quad [4]PomVertex, camPos, lightPos Vec3) {
	// Simple perspective camera looking down -Z from camPos=(0,0,2.5)
	fovScale := 1.85
	halfW := 0.5 * float64(FbW)
	halfH := 0.5 * float64(FbH)

	tris := [2][3]int{{0, 1, 2}, {0, 2, 3}}
	for ti := 0; ti < 2; ti++ {
		v0 := quad[tris[ti][0]]
		v1 := quad[tris[ti][1]]
		v2 := quad[tris[ti][2]]

		proj := func(p Vec3) (float64, float64, float64, float64) {
			rel := vSub(p, camPos)
			z := -rel.Z
			iw := 1.0 / z
			sx := (rel.X*fovScale*iw + 1.0) * halfW
			sy := (1.0 - rel.Y*fovScale*iw) * halfH
			return sx, sy, z, iw
		}

		sx0, sy0, _, iw0 := proj(v0.Pos)
		sx1, sy1, _, iw1 := proj(v1.Pos)
		sx2, sy2, _, iw2 := proj(v2.Pos)

		area := edgeFn(sx0, sy0, sx1, sy1, sx2, sy2)
		if math.Abs(area) < 1e-4 {
			continue
		}
		invArea := 1.0 / area
		flip := 1.0
		if area < 0.0 {
			flip = -1.0
		}

		minX := int(math.Floor(math.Min(sx0, math.Min(sx1, sx2))))
		maxX := int(math.Floor(math.Max(sx0, math.Max(sx1, sx2)))) + 1
		minY := int(math.Floor(math.Min(sy0, math.Min(sy1, sy2))))
		maxY := int(math.Floor(math.Max(sy0, math.Max(sy1, sy2)))) + 1
		if maxX < 0 || minX >= FbW || maxY < 0 || minY >= FbH {
			continue
		}
		if minX < 0 {
			minX = 0
		}
		if maxX >= FbW {
			maxX = FbW - 1
		}
		if minY < 0 {
			minY = 0
		}
		if maxY >= FbH {
			maxY = FbH - 1
		}

		for py := minY; py <= maxY; py++ {
			fy := float64(py) + 0.5
			for px := minX; px <= maxX; px++ {
				fx := float64(px) + 0.5
				w0 := edgeFn(sx1, sy1, sx2, sy2, fx, fy) * flip
				w1 := edgeFn(sx2, sy2, sx0, sy0, fx, fy) * flip
				w2 := edgeFn(sx0, sy0, sx1, sy1, fx, fy) * flip
				if w0 < 0.0 || w1 < 0.0 || w2 < 0.0 {
					continue
				}

				b0 := (w0 * flip) * invArea
				b1 := (w1 * flip) * invArea
				b2 := (w2 * flip) * invArea

				w := 1.0 / (b0*iw0 + b1*iw1 + b2*iw2)
				pidx := py*FbW + px
				if w >= s.ZBuf[pidx] {
					continue
				}
				s.ZBuf[pidx] = w

				worldP := Vec3{
					(b0*v0.Pos.X*iw0 + b1*v1.Pos.X*iw1 + b2*v2.Pos.X*iw2) * w,
					(b0*v0.Pos.Y*iw0 + b1*v1.Pos.Y*iw1 + b2*v2.Pos.Y*iw2) * w,
					(b0*v0.Pos.Z*iw0 + b1*v1.Pos.Z*iw1 + b2*v2.Pos.Z*iw2) * w,
				}
				iu := (b0*v0.U*iw0 + b1*v1.U*iw1 + b2*v2.U*iw2) * w
				iv := (b0*v0.V*iw0 + b1*v1.V*iw1 + b2*v2.V*iw2) * w

				T := vNorm(v0.Tangent)
				B := vNorm(v0.Bitang)
				N := vNorm(v0.Normal)

				V := vNorm(vSub(camPos, worldP))
				L := vNorm(vSub(lightPos, worldP))
				Vts := vNorm(Vec3{vDot(V, T), vDot(V, B), vDot(V, N)})
				Lts := vNorm(Vec3{vDot(L, T), vDot(L, B), vDot(L, N)})

				pu, pv, pdepth := steepParallaxOcclusion(s, iu, iv, Vts, 0.075)
				nTS := vNorm(sampleVec3Bilinear(&s.NormTex, pu, pv))
				albedo := sampleVec3Bilinear(&s.AlbedoTex, pu, pv)

				shadow := parallaxSelfShadow(s, pu, pv, pdepth, Lts, 0.075)
				ndotl := math.Max(vDot(nTS, Lts), 0.0)
				Hts := vNorm(vAdd(Lts, Vts))
				spec := math.Pow(math.Max(vDot(nTS, Hts), 0.0), 32.0) * 0.28 * shadow

				ao := 1.0 - 0.35*pdepth
				col := Vec3{
					albedo.X*(0.22*ao+0.88*ndotl*shadow) + spec,
					albedo.Y*(0.22*ao+0.86*ndotl*shadow) + spec*0.95,
					albedo.Z*(0.24*ao+0.82*ndotl*shadow) + spec*0.88,
				}
				s.FbRGBA[pidx] = packRGBA(col)
			}
		}
	}
}
