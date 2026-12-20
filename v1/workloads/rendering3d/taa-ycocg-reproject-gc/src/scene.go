package main

import "math"

const (
	ImgW      = 96
	ImgH      = 72
	NumPixels = ImgW * ImgH
	NumFrames = 8
)

type Vec3 struct {
	X, Y, Z float32
}

type FrameGBuf struct {
	Color [NumPixels][3]float32
	Depth [NumPixels]float32
	Vel   [NumPixels][2]float32
}

func halton(idx int, base int) float32 {
	f := float32(1.0)
	r := float32(0.0)
	i := idx + 1
	for i > 0 {
		f /= float32(base)
		r += f * float32(i%base)
		i /= base
	}
	return r - 0.5
}

func haltonJitter(frame int) (float32, float32) {
	return halton(frame, 2), halton(frame, 3)
}

func dot3(a, b Vec3) float32 {
	return a.X*b.X + a.Y*b.Y + a.Z*b.Z
}

func norm3(a Vec3) Vec3 {
	l2 := dot3(a, a)
	if l2 <= 1e-18 {
		return Vec3{0, 1, 0}
	}
	inv := float32(1.0 / math.Sqrt(float64(l2)))
	return Vec3{a.X * inv, a.Y * inv, a.Z * inv}
}

func sphereCenter(frame int) Vec3 {
	t := float64(frame) * 0.22
	return Vec3{
		X: float32(0.55 * math.Sin(t)),
		Y: float32(0.05 + 0.14*math.Cos(t*1.5)),
		Z: -2.4,
	}
}

func projectUV(p Vec3) (float32, float32) {
	const tanHalfY = float32(0.52)
	const aspect = float32(ImgW) / float32(ImgH)
	z := -p.Z
	if z < 0.05 {
		z = 0.05
	}
	ndcX := p.X / (z * tanHalfY * aspect)
	ndcY := p.Y / (z * tanHalfY)
	return 0.5 * (ndcX + 1.0), 0.5 * (1.0 - ndcY)
}

func renderJitteredFrame(frame int, gb *FrameGBuf) {
	jx, jy := haltonJitter(frame)
	prevJx, prevJy := haltonJitter(frame - 1)
	if frame == 0 {
		prevJx, prevJy = jx, jy
	}

	curC := sphereCenter(frame)
	prevC := sphereCenter(frame - 1)
	if frame == 0 {
		prevC = curC
	}

	const radius = float32(0.54)
	const tanHalfY = float32(0.52)
	const aspect = float32(ImgW) / float32(ImgH)
	lightDir := norm3(Vec3{0.55, 0.72, 0.42})

	for y := 0; y < ImgH; y++ {
		for x := 0; x < ImgW; x++ {
			u := (float32(x) + 0.5 + jx) / float32(ImgW)
			v := (float32(y) + 0.5 + jy) / float32(ImgH)
			ndcX := 2.0*u - 1.0
			ndcY := 1.0 - 2.0*v

			rd := norm3(Vec3{ndcX * tanHalfY * aspect, ndcY * tanHalfY, -1.0})
			ro := Vec3{0, 0.12, 0}

			bestT := float32(1e9)
			col := [3]float32{0.08, 0.11, 0.18}
			vel := [2]float32{0, 0}

			// 1. Moving metallic sphere
			oc := Vec3{ro.X - curC.X, ro.Y - curC.Y, ro.Z - curC.Z}
			b := dot3(oc, rd)
			c := dot3(oc, oc) - radius*radius
			disc := b*b - c
			if disc > 0 {
				t := -b - float32(math.Sqrt(float64(disc)))
				if t > 0.05 && t < bestT {
					bestT = t
					p := Vec3{ro.X + rd.X*t, ro.Y + rd.Y*t, ro.Z + rd.Z*t}
					n := norm3(Vec3{p.X - curC.X, p.Y - curC.Y, p.Z - curC.Z})
					ndotl := dot3(n, lightDir)
					if ndotl < 0 {
						ndotl = 0
					}
					// Fine stripe pattern on sphere to exercise subpixel TAA stability
					band := float32(1.0)
					if int(math.Floor(float64((p.Y-curC.Y)*14.0)))&1 == 0 {
						band = 0.45
					}
					col = [3]float32{
						(0.85*ndotl + 0.12) * band,
						(0.42*ndotl + 0.10) * band,
						(0.18*ndotl + 0.08) * band,
					}
					// Previous frame world pos on moving sphere
					pPrev := Vec3{p.X - curC.X + prevC.X, p.Y - curC.Y + prevC.Y, p.Z - curC.Z + prevC.Z}
					pu, pv := projectUV(pPrev)
					cu, cv := projectUV(p)
					vel = [2]float32{
						(cu - pu) + (jx-prevJx)/float32(ImgW),
						(cv - pv) + (jy-prevJy)/float32(ImgH),
					}
				}
			}

			// 2. High-frequency checkerboard floor plane y = -0.55
			if rd.Y < -1e-4 {
				tf := (-0.55 - ro.Y) / rd.Y
				if tf > 0.05 && tf < 18.0 && tf < bestT {
					bestT = tf
					p := Vec3{ro.X + rd.X*tf, ro.Y + rd.Y*tf, ro.Z + rd.Z*tf}
					ix := int(math.Floor(float64(p.X * 5.0)))
					iz := int(math.Floor(float64(p.Z * 5.0)))
					if (ix+iz)&1 == 0 {
						col = [3]float32{0.82, 0.80, 0.76}
					} else {
						col = [3]float32{0.16, 0.22, 0.30}
					}
					// Static floor only has jitter delta velocity
					vel = [2]float32{(jx - prevJx) / float32(ImgW), (jy - prevJy) / float32(ImgH)}
				}
			}

			// 3. Diagonal high-contrast thin bar in background (aliasing stress)
			if rd.Z < -1e-4 {
				tb := (-3.8 - ro.Z) / rd.Z
				if tb > 0.05 && tb < bestT {
					p := Vec3{ro.X + rd.X*tb, ro.Y + rd.Y*tb, ro.Z + rd.Z*tb}
					diag := math.Abs(float64(p.X*0.65 - p.Y + 0.15))
					if diag < 0.035 {
						bestT = tb
						col = [3]float32{0.20, 0.95, 0.85}
						vel = [2]float32{(jx - prevJx) / float32(ImgW), (jy - prevJy) / float32(ImgH)}
					}
				}
			}

			idx := y*ImgW + x
			gb.Color[idx] = col
			gb.Depth[idx] = bestT
			gb.Vel[idx] = vel
		}
	}
}
