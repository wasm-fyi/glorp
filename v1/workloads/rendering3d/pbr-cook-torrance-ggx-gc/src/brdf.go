package main

import "math"

const invPi = 1.0 / math.Pi

type Vec3 struct {
	X, Y, Z float64
}

func v3(x, y, z float64) Vec3        { return Vec3{x, y, z} }
func v3Add(a, b Vec3) Vec3           { return Vec3{a.X + b.X, a.Y + b.Y, a.Z + b.Z} }
func v3Sub(a, b Vec3) Vec3           { return Vec3{a.X - b.X, a.Y - b.Y, a.Z - b.Z} }
func v3Mul(a, b Vec3) Vec3           { return Vec3{a.X * b.X, a.Y * b.Y, a.Z * b.Z} }
func v3Scale(a Vec3, s float64) Vec3 { return Vec3{a.X * s, a.Y * s, a.Z * s} }
func v3Dot(a, b Vec3) float64        { return a.X*b.X + a.Y*b.Y + a.Z*b.Z }

func v3Lerp(a, b Vec3, t float64) Vec3 {
	return Vec3{
		a.X + (b.X-a.X)*t,
		a.Y + (b.Y-a.Y)*t,
		a.Z + (b.Z-a.Z)*t,
	}
}

func v3Norm(a Vec3) Vec3 {
	l2 := v3Dot(a, a)
	if l2 <= 1e-24 {
		return Vec3{0, 1, 0}
	}
	inv := 1.0 / math.Sqrt(l2)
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

type PbrMaterial struct {
	BaseColor      Vec3
	Metallic       float64
	Roughness      float64
	Reflectance    float64
	Clearcoat      float64
	ClearcoatRough float64
}

// Trowbridge-Reitz GGX Normal Distribution Function
func dGGX(ndoth, alpha float64) float64 {
	a2 := alpha * alpha
	f := (ndoth*a2-ndoth)*ndoth + 1.0
	return a2 / (math.Pi*f*f + 1e-12)
}

// Height-Correlated Smith GGX Visibility G / (4 * ndotv * ndotl)
func vSmithGGXCorrelated(ndotv, ndotl, alpha float64) float64 {
	a2 := alpha * alpha
	lambdaV := ndotl * math.Sqrt((ndotv-ndotv*a2)*ndotv+a2)
	lambdaL := ndotv * math.Sqrt((ndotl-ndotl*a2)*ndotl+a2)
	return 0.5 / (lambdaV + lambdaL + 1e-7)
}

func fresnelSchlick(vdoth float64, f0 Vec3, f90 float64) Vec3 {
	t := 1.0 - clamp01(vdoth)
	t5 := t * t * t * t * t
	return Vec3{
		f0.X + (f90-f0.X)*t5,
		f0.Y + (f90-f0.Y)*t5,
		f0.Z + (f90-f0.Z)*t5,
	}
}

func fresnelSchlickScalar(vdoth, f0, f90 float64) float64 {
	t := 1.0 - clamp01(vdoth)
	t5 := t * t * t * t * t
	return f0 + (f90-f0)*t5
}

// Burley / Disney diffuse term with grazing retroreflection
func fdBurley(ndotv, ndotl, ldoth, roughness float64) float64 {
	f90 := 0.5 + 2.0*roughness*ldoth*ldoth
	lightScatter := fresnelSchlickScalar(ndotl, 1.0, f90)
	viewScatter := fresnelSchlickScalar(ndotv, 1.0, f90)
	return lightScatter * viewScatter * invPi
}

// Analytical Karis / Lazarov directional albedo E(ndotv, roughness) for Turquin energy compensation
func directionalAlbedoGGX(ndotv, roughness float64) float64 {
	// Fitted polynomial for integral of single-scatter GGX with F=1 over hemisphere
	r := clamp01(roughness)
	c0 := 1.0 - 0.56*r + 0.14*r*r
	k := 0.42*r + 0.28*r*r
	return clamp01(c0 + (1.0-c0)*(1.0-math.Pow(1.0-ndotv, 1.0+2.0*(1.0-r))) - k*(1.0-ndotv)*r)
}

func evalCookTorranceBRDF(mat *PbrMaterial, n, v, l Vec3, useEnergyComp bool) Vec3 {
	ndotl := clamp01(v3Dot(n, l))
	if ndotl <= 0.0 {
		return Vec3{}
	}
	ndotv := math.Max(1e-4, v3Dot(n, v))
	h := v3Norm(v3Add(v, l))
	ndoth := clamp01(v3Dot(n, h))
	ldoth := clamp01(v3Dot(l, h))
	vdoth := ldoth

	perceptualRough := math.Max(0.045, clamp01(mat.Roughness))
	alpha := perceptualRough * perceptualRough

	// F0 dielectric/metallic mix
	dielectricF0 := 0.16 * mat.Reflectance * mat.Reflectance
	f0 := v3Lerp(v3(dielectricF0, dielectricF0, dielectricF0), mat.BaseColor, mat.Metallic)
	f90 := clamp01(50.0 * f0.Y)
	if f90 < 1.0 && mat.Metallic < 0.5 {
		f90 = 1.0
	}

	// Single-scatter Cook-Torrance specular
	D := dGGX(ndoth, alpha)
	V := vSmithGGXCorrelated(ndotv, ndotl, alpha)
	F := fresnelSchlick(vdoth, f0, f90)
	frSingle := v3Scale(F, D*V)

	// Turquin / Fdez-Aguera multi-scattering energy compensation for rough surfaces & metals
	fr := frSingle
	if useEnergyComp {
		ess := math.Max(0.05, directionalAlbedoGGX(ndotv, perceptualRough))
		compScale := (1.0 / ess) - 1.0
		fr = v3Add(frSingle, v3Mul(frSingle, v3Scale(f0, compScale)))
	}

	// Diffuse lobe (attenuated by metallic and Fresnel transmission)
	diffColor := v3Scale(mat.BaseColor, 1.0-mat.Metallic)
	fd := v3Scale(diffColor, fdBurley(ndotv, ndotl, ldoth, perceptualRough))

	total := v3Add(fd, fr)

	// Optional Clearcoat dielectric GGX lobe (IOR 1.5 -> F0 = 0.04)
	if mat.Clearcoat > 0.0 {
		ccRough := math.Max(0.045, clamp01(mat.ClearcoatRough))
		ccAlpha := ccRough * ccRough
		dc := dGGX(ndoth, ccAlpha)
		vc := vSmithGGXCorrelated(ndotv, ndotl, ccAlpha)
		fc := fresnelSchlickScalar(vdoth, 0.04, 1.0) * mat.Clearcoat
		total = v3Add(v3Scale(total, 1.0-fc), v3(dc*vc*fc, dc*vc*fc, dc*vc*fc))
	}

	return v3Scale(total, ndotl)
}

func acesFilmic(c Vec3) Vec3 {
	mapCh := func(x float64) float64 {
		a := 2.51
		b := 0.03
		cc := 2.43
		d := 0.59
		e := 0.14
		return clamp01((x * (a*x + b)) / (x*(cc*x+d) + e))
	}
	return Vec3{mapCh(c.X), mapCh(c.Y), mapCh(c.Z)}
}

func linearToSrgbByte(x float64) uint8 {
	x = clamp01(x)
	var s float64
	if x <= 0.0031308 {
		s = x * 12.92
	} else {
		s = 1.055*math.Pow(x, 1.0/2.4) - 0.055
	}
	v := int(s*255.0 + 0.5)
	if v < 0 {
		return 0
	}
	if v > 255 {
		return 255
	}
	return uint8(v)
}
