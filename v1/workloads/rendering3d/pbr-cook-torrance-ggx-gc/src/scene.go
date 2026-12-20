package main

import "math"

const (
	ImgW   = 96
	ImgH   = 96
	Pixels = ImgW * ImgH
)

type PointLight struct {
	Pos   Vec3
	Color Vec3
	Power float64
}

type SphereObj struct {
	Center Vec3
	Radius float64
	Mat    PbrMaterial
}

var (
	gFb      [Pixels * 3]uint8
	gSpheres [9]SphereObj
	gLights  [3]PointLight
)

func initScene() {
	// 3x3 PBR Material showcase grid spanning metallic {0.0, 0.5, 1.0} and roughness {0.08, 0.45, 0.85}
	palettes := [9]Vec3{
		v3(0.85, 0.16, 0.14), // Crimson dielectric
		v3(0.18, 0.62, 0.34), // Emerald satin
		v3(0.16, 0.32, 0.78), // Cobalt matte
		v3(0.72, 0.68, 0.62), // Anodized titanium
		v3(0.95, 0.56, 0.38), // Brushed copper
		v3(0.82, 0.72, 0.44), // Raw bronze
		v3(0.98, 0.82, 0.32), // Polished gold
		v3(0.91, 0.92, 0.94), // Satin silver
		v3(0.45, 0.46, 0.49), // Rough cast iron
	}
	roughnessVals := [3]float64{0.08, 0.45, 0.85}
	metallicVals := [3]float64{0.0, 0.55, 1.0}

	idx := 0
	for r := 0; r < 3; r++ {
		for c := 0; c < 3; c++ {
			x := float64(c-1) * 1.45
			z := float64(r-1) * 1.45
			gSpheres[idx] = SphereObj{
				Center: v3(x, 0.55, z),
				Radius: 0.55,
				Mat: PbrMaterial{
					BaseColor:      palettes[idx],
					Metallic:       metallicVals[r],
					Roughness:      roughnessVals[c],
					Reflectance:    0.5,
					Clearcoat:      func() float64 { if r == 0 && c == 0 { return 1.0 }; return 0.0 }(),
					ClearcoatRough: 0.06,
				},
			}
			idx++
		}
	}

	gLights[0] = PointLight{Pos: v3(-2.6, 2.8, 2.2), Color: v3(1.0, 0.82, 0.65), Power: 18.0}
	gLights[1] = PointLight{Pos: v3(2.8, 2.4, 1.8), Color: v3(0.55, 0.82, 1.0), Power: 14.0}
	gLights[2] = PointLight{Pos: v3(0.0, 3.4, -2.5), Color: v3(0.95, 0.65, 0.92), Power: 12.0}
}

func renderPbrScene() {
	initScene()

	camPos := v3(0.0, 2.6, 4.9)
	forward := v3Norm(v3Sub(v3(0.0, 0.45, 0.0), camPos))
	right := v3Norm(v3(forward.Z, 0.0, -forward.X))
	// Cross(right, forward) = up
	up := v3(
		right.Y*forward.Z-right.Z*forward.Y,
		right.Z*forward.X-right.X*forward.Z,
		right.X*forward.Y-right.Y*forward.X,
	)
	right = v3Scale(right, -1.0)
	up = v3(
		forward.Y*right.Z-forward.Z*right.Y,
		forward.Z*right.X-forward.X*right.Z,
		forward.X*right.Y-forward.Y*right.X,
	)

	sunDir := v3Norm(v3(0.45, 0.75, 0.48))
	sunRad := v3(2.4, 2.2, 1.95)
	skyDir := v3(0.0, 1.0, 0.0)
	skyRad := v3(0.28, 0.40, 0.65)

	for y := 0; y < ImgH; y++ {
		ndcY := 1.0 - 2.0*(float64(y)+0.5)/float64(ImgH)
		for x := 0; x < ImgW; x++ {
			ndcX := 2.0*(float64(x)+0.5)/float64(ImgW) - 1.0
			rd := v3Norm(v3Add(forward, v3Add(v3Scale(right, ndcX*0.65), v3Scale(up, ndcY*0.65))))

			bestT := 1e9
			hitSphere := -1
			var hitP, hitN Vec3
			var mat PbrMaterial

			// Intersect 9 PBR spheres
			for si := 0; si < 9; si++ {
				sp := &gSpheres[si]
				oc := v3Sub(camPos, sp.Center)
				b := v3Dot(oc, rd)
				c := v3Dot(oc, oc) - sp.Radius*sp.Radius
				disc := b*b - c
				if disc >= 0.0 {
					t := -b - math.Sqrt(disc)
					if t > 0.01 && t < bestT {
						bestT = t
						hitSphere = si
						hitP = v3Add(camPos, v3Scale(rd, t))
						hitN = v3Norm(v3Sub(hitP, sp.Center))
						mat = sp.Mat
					}
				}
			}

			// Intersect procedural marble floor y = 0
			if rd.Y < -1e-4 {
				tFloor := -camPos.Y / rd.Y
				if tFloor > 0.01 && tFloor < bestT && math.Abs(camPos.X+rd.X*tFloor) < 6.0 && math.Abs(camPos.Z+rd.Z*tFloor) < 6.0 {
					bestT = tFloor
					hitSphere = 99
					hitP = v3Add(camPos, v3Scale(rd, tFloor))
					// Subtle procedural normal perturbation
					nx := 0.04 * math.Sin(hitP.X*4.0) * math.Cos(hitP.Z*4.0)
					nz := 0.04 * math.Cos(hitP.X*3.5) * math.Sin(hitP.Z*3.5)
					hitN = v3Norm(v3(nx, 1.0, nz))
					chk := (int(math.Floor(hitP.X*1.5)) + int(math.Floor(hitP.Z*1.5))) & 1
					base := v3(0.68, 0.66, 0.62)
					rough := 0.22
					if chk != 0 {
						base = v3(0.24, 0.26, 0.30)
						rough = 0.55
					}
					mat = PbrMaterial{
						BaseColor:      base,
						Metallic:       0.0,
						Roughness:      rough,
						Reflectance:    0.55,
						Clearcoat:      0.35,
						ClearcoatRough: 0.12,
					}
				}
			}

			var rad Vec3
			if hitSphere < 0 {
				// Gradient studio sky backdrop
				tSky := clamp01(0.5 + 0.5*rd.Y)
				rad = v3Lerp(v3(0.06, 0.07, 0.09), v3(0.22, 0.34, 0.54), tSky)
			} else {
				vDir := v3Scale(rd, -1.0)
				// Directional sun + sky fill
				rad = v3Add(rad, v3Mul(evalCookTorranceBRDF(&mat, hitN, vDir, sunDir, true), sunRad))
				rad = v3Add(rad, v3Mul(evalCookTorranceBRDF(&mat, hitN, vDir, skyDir, true), skyRad))

				// 3 colored point lights
				for li := 0; li < 3; li++ {
					lt := &gLights[li]
					toL := v3Sub(lt.Pos, hitP)
					d2 := v3Dot(toL, toL) + 0.25
					lDir := v3Scale(toL, 1.0/math.Sqrt(d2))
					atten := lt.Power / (4.0 * math.Pi * d2)
					liRad := v3Scale(lt.Color, atten)
					rad = v3Add(rad, v3Mul(evalCookTorranceBRDF(&mat, hitN, vDir, lDir, true), liRad))
				}

				// Subtle ambient hemisphere floor bounce
				rad = v3Add(rad, v3Scale(mat.BaseColor, 0.03*(1.0-mat.Metallic)))
			}

			tm := acesFilmic(rad)
			off := (y*ImgW + x) * 3
			gFb[off+0] = linearToSrgbByte(tm.X)
			gFb[off+1] = linearToSrgbByte(tm.Y)
			gFb[off+2] = linearToSrgbByte(tm.Z)
		}
	}
}
