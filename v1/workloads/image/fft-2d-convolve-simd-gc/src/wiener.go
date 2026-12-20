package main

// ComplexMultiplyPlanes computes dst = a * b across aligned 4096-element split planes
// unrolled in 4-element chunks for SIMD128 vectorization.
func ComplexMultiplyPlanes(
	aRe, aIm *[Total]float32,
	bRe, bIm *[Total]float32,
	dstRe, dstIm *[Total]float32,
) {
	for i := 0; i < Total; i += 4 {
		ar0, ai0 := aRe[i+0], aIm[i+0]
		br0, bi0 := bRe[i+0], bIm[i+0]
		dstRe[i+0] = ar0*br0 - ai0*bi0
		dstIm[i+0] = ar0*bi0 + ai0*br0

		ar1, ai1 := aRe[i+1], aIm[i+1]
		br1, bi1 := bRe[i+1], bIm[i+1]
		dstRe[i+1] = ar1*br1 - ai1*bi1
		dstIm[i+1] = ar1*bi1 + ai1*br1

		ar2, ai2 := aRe[i+2], aIm[i+2]
		br2, bi2 := bRe[i+2], bIm[i+2]
		dstRe[i+2] = ar2*br2 - ai2*bi2
		dstIm[i+2] = ar2*bi2 + ai2*br2

		ar3, ai3 := aRe[i+3], aIm[i+3]
		br3, bi3 := bRe[i+3], bIm[i+3]
		dstRe[i+3] = ar3*br3 - ai3*bi3
		dstIm[i+3] = ar3*bi3 + ai3*br3
	}
}

// WienerDeconvolve applies frequency-domain Wiener filtering:
//   X_hat(u,v) = Y(u,v) * conj(H(u,v)) / (|H(u,v)|^2 + nsr)
func WienerDeconvolve(
	obsRe, obsIm *[Total]float32,
	psfRe, psfIm *[Total]float32,
	dstRe, dstIm *[Total]float32,
	nsr float32,
) {
	for i := 0; i < Total; i += 4 {
		for lane := 0; lane < 4; lane++ {
			idx := i + lane
			hr := psfRe[idx]
			hi := psfIm[idx]
			mag2 := hr*hr + hi*hi
			invDen := float32(1.0) / (mag2 + nsr)
			yr := obsRe[idx]
			yi := obsIm[idx]
			// Y * conj(H) = (yr + i*yi)*(hr - i*hi)
			dstRe[idx] = (yr*hr + yi*hi) * invDen
			dstIm[idx] = (yi*hr - yr*hi) * invDen
		}
	}
}
