package main

import "math"

type Vec3 [3]float64
type Mat3 [9]float64
type SpatialVec [6]float64
type SpatialMat [36]float64

type PluckerXform struct {
	E Mat3
	R Vec3
}

func v3Cross(a, b Vec3) Vec3 {
	return Vec3{
		a[1]*b[2] - a[2]*b[1],
		a[2]*b[0] - a[0]*b[2],
		a[0]*b[1] - a[1]*b[0],
	}
}

func m3MulVec(m *Mat3, v Vec3) Vec3 {
	return Vec3{
		m[0]*v[0] + m[1]*v[1] + m[2]*v[2],
		m[3]*v[0] + m[4]*v[1] + m[5]*v[2],
		m[6]*v[0] + m[7]*v[1] + m[8]*v[2],
	}
}

func m3TmulVec(m *Mat3, v Vec3) Vec3 {
	return Vec3{
		m[0]*v[0] + m[3]*v[1] + m[6]*v[2],
		m[1]*v[0] + m[4]*v[1] + m[7]*v[2],
		m[2]*v[0] + m[5]*v[1] + m[8]*v[2],
	}
}

func m3Mul(a, b *Mat3, out *Mat3) {
	for r := 0; r < 3; r++ {
		for c := 0; c < 3; c++ {
			out[r*3+c] = a[r*3+0]*b[0*3+c] + a[r*3+1]*b[1*3+c] + a[r*3+2]*b[2*3+c]
		}
	}
}

func m3RotX(q float64, out *Mat3) {
	s, c := math.Sincos(q)
	out[0], out[1], out[2] = 1, 0, 0
	out[3], out[4], out[5] = 0, c, s
	out[6], out[7], out[8] = 0, -s, c
}

func m3RotY(q float64, out *Mat3) {
	s, c := math.Sincos(q)
	out[0], out[1], out[2] = c, 0, -s
	out[3], out[4], out[5] = 0, 1, 0
	out[6], out[7], out[8] = s, 0, c
}

func m3RotZ(q float64, out *Mat3) {
	s, c := math.Sincos(q)
	out[0], out[1], out[2] = c, s, 0
	out[3], out[4], out[5] = -s, c, 0
	out[6], out[7], out[8] = 0, 0, 1
}

func m3SetIdentity(out *Mat3) {
	out[0], out[1], out[2] = 1, 0, 0
	out[3], out[4], out[5] = 0, 1, 0
	out[6], out[7], out[8] = 0, 0, 1
}

func setSkew(v Vec3, out *Mat3) {
	out[0], out[1], out[2] = 0, -v[2], v[1]
	out[3], out[4], out[5] = v[2], 0, -v[0]
	out[6], out[7], out[8] = -v[1], v[0], 0
}

func buildSpatialInertia(mass float64, c Vec3, icom *Mat3, out *SpatialMat) {
	for k := 0; k < 36; k++ {
		out[k] = 0.0
	}
	c2 := c[0]*c[0] + c[1]*c[1] + c[2]*c[2]
	var i0 Mat3
	for r := 0; r < 3; r++ {
		for col := 0; col < 3; col++ {
			diag := 0.0
			if r == col {
				diag = c2
			}
			i0[r*3+col] = icom[r*3+col] + mass*(diag-c[r]*c[col])
		}
	}

	var hSkew Mat3
	setSkew(Vec3{mass * c[0], mass * c[1], mass * c[2]}, &hSkew)

	for r := 0; r < 3; r++ {
		for col := 0; col < 3; col++ {
			out[r*6+col] = i0[r*3+col]
			out[r*6+(col+3)] = hSkew[r*3+col]
			out[(r+3)*6+col] = hSkew[col*3+r]
			if r == col {
				out[(r+3)*6+(col+3)] = mass
			}
		}
	}
}

func spatialDot(a, b *SpatialVec) float64 {
	return a[0]*b[0] + a[1]*b[1] + a[2]*b[2] + a[3]*b[3] + a[4]*b[4] + a[5]*b[5]
}

func spatialMatMulVec(m *SpatialMat, v *SpatialVec, out *SpatialVec) {
	for r := 0; r < 6; r++ {
		row := r * 6
		out[r] = m[row+0]*v[0] + m[row+1]*v[1] + m[row+2]*v[2] +
			m[row+3]*v[3] + m[row+4]*v[4] + m[row+5]*v[5]
	}
}

func spatialCrossMotion(v, u *SpatialVec, out *SpatialVec) {
	wv := Vec3{v[0], v[1], v[2]}
	vv := Vec3{v[3], v[4], v[5]}
	wu := Vec3{u[0], u[1], u[2]}
	vu := Vec3{u[3], u[4], u[5]}
	top := v3Cross(wv, wu)
	bot1 := v3Cross(wv, vu)
	bot2 := v3Cross(vv, wu)
	out[0], out[1], out[2] = top[0], top[1], top[2]
	out[3], out[4], out[5] = bot1[0]+bot2[0], bot1[1]+bot2[1], bot1[2]+bot2[2]
}

func spatialCrossForce(v, f *SpatialVec, out *SpatialVec) {
	wv := Vec3{v[0], v[1], v[2]}
	vv := Vec3{v[3], v[4], v[5]}
	nf := Vec3{f[0], f[1], f[2]}
	ff := Vec3{f[3], f[4], f[5]}
	top1 := v3Cross(wv, nf)
	top2 := v3Cross(vv, ff)
	bot := v3Cross(wv, ff)
	out[0], out[1], out[2] = top1[0]+top2[0], top1[1]+top2[1], top1[2]+top2[2]
	out[3], out[4], out[5] = bot[0], bot[1], bot[2]
}

func applyMotionXform(x *PluckerXform, vp *SpatialVec, out *SpatialVec) {
	wp := Vec3{vp[0], vp[1], vp[2]}
	vlin := Vec3{vp[3], vp[4], vp[5]}
	rxw := v3Cross(x.R, wp)
	shifted := Vec3{vlin[0] - rxw[0], vlin[1] - rxw[1], vlin[2] - rxw[2]}
	wc := m3MulVec(&x.E, wp)
	vc := m3MulVec(&x.E, shifted)
	out[0], out[1], out[2] = wc[0], wc[1], wc[2]
	out[3], out[4], out[5] = vc[0], vc[1], vc[2]
}

func applyForceXformTranspose(x *PluckerXform, fc *SpatialVec, out *SpatialVec) {
	nc := Vec3{fc[0], fc[1], fc[2]}
	fcLin := Vec3{fc[3], fc[4], fc[5]}
	fp := m3TmulVec(&x.E, fcLin)
	etn := m3TmulVec(&x.E, nc)
	rxf := v3Cross(x.R, fp)
	out[0], out[1], out[2] = etn[0]+rxf[0], etn[1]+rxf[1], etn[2]+rxf[2]
	out[3], out[4], out[5] = fp[0], fp[1], fp[2]
}

// accumulateInertiaBack performs Ic_parent += X^T * Ic_child * X using caller-provided scratch matrices.
func accumulateInertiaBack(x *PluckerXform, icChild *SpatialMat, icParent *SpatialMat, xMat, tmp *SpatialMat) {
	var rSkew, er Mat3
	setSkew(x.R, &rSkew)
	m3Mul(&x.E, &rSkew, &er)

	for k := 0; k < 36; k++ {
		xMat[k] = 0.0
	}
	for r := 0; r < 3; r++ {
		for c := 0; c < 3; c++ {
			xMat[r*6+c] = x.E[r*3+c]
			xMat[(r+3)*6+c] = -er[r*3+c]
			xMat[(r+3)*6+(c+3)] = x.E[r*3+c]
		}
	}

	for r := 0; r < 6; r++ {
		for c := 0; c < 6; c++ {
			sum := 0.0
			for k := 0; k < 6; k++ {
				sum += icChild[r*6+k] * xMat[k*6+c]
			}
			tmp[r*6+c] = sum
		}
	}

	for r := 0; r < 6; r++ {
		for c := r; c < 6; c++ {
			sum := 0.0
			for k := 0; k < 6; k++ {
				sum += xMat[k*6+r] * tmp[k*6+c]
			}
			icParent[r*6+c] += sum
			if r != c {
				icParent[c*6+r] += sum
			}
		}
	}
}
