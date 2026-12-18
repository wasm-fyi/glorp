package main

// JacPoint represents a NIST P-256 curve point in Jacobian coordinates (X, Y, Z)
// corresponding to affine (X/Z^2, Y/Z^3), with Z == 0 representing the point at infinity.
type JacPoint struct {
	X Fe
	Y Fe
	Z Fe
}

func jacInfinity() JacPoint {
	return JacPoint{X: pOne, Y: pOne, Z: Fe{}}
}

func jacFromAffine(p AffinePoint) JacPoint {
	return JacPoint{X: p.X, Y: p.Y, Z: pOne}
}

func jacSelect(a, b JacPoint, mask uint32) JacPoint {
	return JacPoint{
		X: feSelect(a.X, b.X, mask),
		Y: feSelect(a.Y, b.Y, mask),
		Z: feSelect(a.Z, b.Z, mask),
	}
}

func affineSelect(a, b AffinePoint, mask uint32) AffinePoint {
	return AffinePoint{
		X: feSelect(a.X, b.X, mask),
		Y: feSelect(a.Y, b.Y, mask),
	}
}

// Constant-time 16-entry affine table lookup (entries 1..15)
func selectAffineCT(tbl *[16]AffinePoint, idx uint32) AffinePoint {
	var acc AffinePoint
	for i := uint32(1); i < 16; i++ {
		mask := ctEq32(idx, i)
		acc = affineSelect(tbl[i], acc, mask)
	}
	return acc
}

// Constant-time 16-entry Jacobian table lookup (entries 0..15)
func selectJacCT(tbl *[16]JacPoint, idx uint32) JacPoint {
	acc := tbl[0]
	for i := uint32(1); i < 16; i++ {
		mask := ctEq32(idx, i)
		acc = jacSelect(tbl[i], acc, mask)
	}
	return acc
}

// Point doubling on NIST P-256 (a = -3) in Jacobian coordinates.
// Uses dbl-2001-b formula (3M + 5S). Preserves point at infinity (Z == 0 -> Z3 == 0).
func jacDouble(p JacPoint) JacPoint {
	delta := feSqr(p.Z)
	gamma := feSqr(p.Y)
	beta := feMul(p.X, gamma)

	// alpha = 3 * (X1 - delta) * (X1 + delta)
	t1 := feSub(p.X, delta)
	t2 := feAdd(p.X, delta)
	prod := feMul(t1, t2)
	alpha := feAdd(feDouble(prod), prod)

	// X3 = alpha^2 - 8*beta
	beta2 := feDouble(beta)
	beta4 := feDouble(beta2)
	beta8 := feDouble(beta4)
	x3 := feSub(feSqr(alpha), beta8)

	// Z3 = (Y1 + Z1)^2 - gamma - delta = 2*Y1*Z1
	yz := feAdd(p.Y, p.Z)
	z3 := feSub(feSub(feSqr(yz), gamma), delta)

	// Y3 = alpha * (4*beta - X3) - 8*gamma^2
	gamma2 := feSqr(gamma)
	gamma8 := feDouble(feDouble(feDouble(gamma2)))
	y3 := feSub(feMul(alpha, feSub(beta4, x3)), gamma8)

	return JacPoint{X: x3, Y: y3, Z: z3}
}

// Complete constant-time mixed Jacobian-Affine addition: P + Q (when qMask == 0xFFFFFFFF).
// Handles P == inf, Q == inf (qMask == 0), P == Q (selects double), and P == -Q (Z3 == 0).
func jacAddMixedCT(p JacPoint, q AffinePoint, qMask uint32) JacPoint {
	pInf := feIsZero(p.Z)

	z1z1 := feSqr(p.Z)
	u2 := feMul(q.X, z1z1)
	s2 := feMul(feMul(q.Y, p.Z), z1z1)

	h := feSub(u2, p.X)
	r := feDouble(feSub(s2, p.Y))

	hZero := feIsZero(h)
	rZero := feIsZero(r)

	hh := feSqr(h)
	i := feDouble(feDouble(hh)) // 4*H^2
	j := feMul(h, i)            // 4*H^3
	v := feMul(p.X, i)          // 4*X1*H^2

	x3 := feSub(feSub(feSqr(r), j), feDouble(v))
	y3 := feSub(feMul(r, feSub(v, x3)), feDouble(feMul(p.Y, j)))
	// Z3 = (Z1 + H)^2 - Z1^2 - H^2 = 2*Z1*H
	z3 := feSub(feSub(feSqr(feAdd(p.Z, h)), z1z1), hh)

	res := JacPoint{X: x3, Y: y3, Z: z3}

	// If P == Q (h == 0 && r == 0 && P != inf), select 2*P
	samePt := hZero & rZero & ^pInf
	dbl := jacDouble(p)
	res = jacSelect(dbl, res, samePt)

	// If P == inf, select Q
	qJac := jacFromAffine(q)
	res = jacSelect(qJac, res, pInf)

	// If Q is not active (qMask == 0), keep P
	return jacSelect(res, p, qMask)
}

// Complete constant-time Jacobian-Jacobian point addition: P + Q.
func jacAddCT(p, q JacPoint) JacPoint {
	pInf := feIsZero(p.Z)
	qInf := feIsZero(q.Z)

	z1z1 := feSqr(p.Z)
	z2z2 := feSqr(q.Z)
	u1 := feMul(p.X, z2z2)
	u2 := feMul(q.X, z1z1)
	s1 := feMul(feMul(p.Y, q.Z), z2z2)
	s2 := feMul(feMul(q.Y, p.Z), z1z1)

	h := feSub(u2, u1)
	r := feDouble(feSub(s2, s1))

	hZero := feIsZero(h)
	rZero := feIsZero(r)

	hh := feSqr(h)
	i := feDouble(feDouble(hh))
	j := feMul(h, i)
	v := feMul(u1, i)

	x3 := feSub(feSub(feSqr(r), j), feDouble(v))
	y3 := feSub(feMul(r, feSub(v, x3)), feDouble(feMul(s1, j)))
	z3 := feMul(feSub(feSub(feSqr(feAdd(p.Z, q.Z)), z1z1), z2z2), h)

	res := JacPoint{X: x3, Y: y3, Z: z3}

	// P == Q (both finite) -> double P
	samePt := hZero & rZero & ^pInf & ^qInf
	dbl := jacDouble(p)
	res = jacSelect(dbl, res, samePt)

	// P == inf -> Q; Q == inf -> P
	res = jacSelect(q, res, pInf)
	res = jacSelect(p, res, qInf)
	return res
}

// Convert Jacobian point to affine coordinates (returns false if point at infinity).
func jacToAffine(p JacPoint) (AffinePoint, bool) {
	if feIsZero(p.Z) != 0 {
		return AffinePoint{}, false
	}
	zInv := feInv(p.Z)
	zInv2 := feSqr(zInv)
	zInv3 := feMul(zInv2, zInv)
	return AffinePoint{
		X: feMul(p.X, zInv2),
		Y: feMul(p.Y, zInv3),
	}, true
}

// Verify affine point lies on NIST P-256: y^2 == x^3 - 3x + b (mod p).
func affineOnCurve(p AffinePoint) bool {
	lhs := feSqr(p.Y)
	x2 := feSqr(p.X)
	x3 := feMul(x2, p.X)
	threeX := feAdd(feDouble(p.X), p.X)
	rhs := feAdd(feSub(x3, threeX), pBMont)
	return feEqual(lhs, rhs) != 0
}

// Constant-time base-point scalar multiplication k * G using precomputed 2-table 4-bit comb.
// Requires only 32 doublings and 64 constant-time mixed additions.
func scalarBaseMultCT(k Scalar) JacPoint {
	acc := jacInfinity()
	for r := 31; r >= 0; r-- {
		acc = jacDouble(acc)

		idx1 := scBit(k, r+32) |
			(scBit(k, r+96) << 1) |
			(scBit(k, r+160) << 2) |
			(scBit(k, r+224) << 3)
		q1 := selectAffineCT(&baseCombT1, idx1)
		acc = jacAddMixedCT(acc, q1, ^ctEqZero32(idx1))

		idx0 := scBit(k, r) |
			(scBit(k, r+64) << 1) |
			(scBit(k, r+128) << 2) |
			(scBit(k, r+192) << 3)
		q0 := selectAffineCT(&baseCombT0, idx0)
		acc = jacAddMixedCT(acc, q0, ^ctEqZero32(idx0))
	}
	return acc
}

// Static scratch table for constant-time 4-bit fixed-window arbitrary-point multiplication
// (overwritten on every call; avoids heap escape under TinyGo -gc=leaking).
var scalarWindowTbl [16]JacPoint

// Constant-time arbitrary-point scalar multiplication k * P using 4-bit fixed window.
func scalarMultCT(p AffinePoint, k Scalar) JacPoint {
	scalarWindowTbl[0] = jacInfinity()
	scalarWindowTbl[1] = jacFromAffine(p)
	scalarWindowTbl[2] = jacDouble(scalarWindowTbl[1])
	for i := 3; i < 16; i++ {
		scalarWindowTbl[i] = jacAddMixedCT(scalarWindowTbl[i-1], p, 0xffffffff)
	}

	acc := jacInfinity()
	for limb := 7; limb >= 0; limb-- {
		w := k[limb]
		for shift := 28; shift >= 0; shift -= 4 {
			acc = jacDouble(acc)
			acc = jacDouble(acc)
			acc = jacDouble(acc)
			acc = jacDouble(acc)
			nib := (w >> uint(shift)) & 0xF
			q := selectJacCT(&scalarWindowTbl, nib)
			acc = jacAddCT(acc, q)
		}
	}
	return acc
}

// Simultaneous multi-scalar multiplication u1*G + u2*Q for ECDSA verification
// (uses precomputed comb for u1*G and 4-bit window for u2*Q, then combines).
func multiScalarVerify(u1, u2 Scalar, q AffinePoint) JacPoint {
	p1 := scalarBaseMultCT(u1)
	p2 := scalarMultCT(q, u2)
	return jacAddCT(p1, p2)
}
