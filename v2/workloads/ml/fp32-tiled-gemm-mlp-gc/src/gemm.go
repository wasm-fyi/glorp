package main

import "math"

// microKernel4x8 updates a 4x8 tile of C using packed 4-row strips of A and 4x8 packed panels of B.
func microKernel4x8(kc int, packedA []float32, packedB []float32, C []float32, ldc int, accumulate bool) {
	var c0, c1, c2, c3 [8]float32
	if accumulate {
		copy(c0[:], C[0*ldc:0*ldc+8])
		copy(c1[:], C[1*ldc:1*ldc+8])
		copy(c2[:], C[2*ldc:2*ldc+8])
		copy(c3[:], C[3*ldc:3*ldc+8])
	}

	aIdx := 0
	bIdx := 0
	for k := 0; k < kc; k++ {
		a0 := packedA[aIdx+0]
		a1 := packedA[aIdx+1]
		a2 := packedA[aIdx+2]
		a3 := packedA[aIdx+3]
		aIdx += 4

		b0 := packedB[bIdx+0]
		b1 := packedB[bIdx+1]
		b2 := packedB[bIdx+2]
		b3 := packedB[bIdx+3]
		b4 := packedB[bIdx+4]
		b5 := packedB[bIdx+5]
		b6 := packedB[bIdx+6]
		b7 := packedB[bIdx+7]
		bIdx += 8

		c0[0] += a0 * b0
		c0[1] += a0 * b1
		c0[2] += a0 * b2
		c0[3] += a0 * b3
		c0[4] += a0 * b4
		c0[5] += a0 * b5
		c0[6] += a0 * b6
		c0[7] += a0 * b7

		c1[0] += a1 * b0
		c1[1] += a1 * b1
		c1[2] += a1 * b2
		c1[3] += a1 * b3
		c1[4] += a1 * b4
		c1[5] += a1 * b5
		c1[6] += a1 * b6
		c1[7] += a1 * b7

		c2[0] += a2 * b0
		c2[1] += a2 * b1
		c2[2] += a2 * b2
		c2[3] += a2 * b3
		c2[4] += a2 * b4
		c2[5] += a2 * b5
		c2[6] += a2 * b6
		c2[7] += a2 * b7

		c3[0] += a3 * b0
		c3[1] += a3 * b1
		c3[2] += a3 * b2
		c3[3] += a3 * b3
		c3[4] += a3 * b4
		c3[5] += a3 * b5
		c3[6] += a3 * b6
		c3[7] += a3 * b7
	}

	copy(C[0*ldc:0*ldc+8], c0[:])
	copy(C[1*ldc:1*ldc+8], c1[:])
	copy(C[2*ldc:2*ldc+8], c2[:])
	copy(C[3*ldc:3*ldc+8], c3[:])
}

// geluTanh computes the standard Hendrycks & Gimpel tanh-approximated GELU activation:
//   0.5 * x * (1 + tanh(sqrt(2/pi) * (x + 0.044715 * x^3)))
func geluTanh(x float32) float32 {
	const sqrt2OverPi = 0.7978845608028654
	const coeff = 0.044715
	xf := float64(x)
	inner := sqrt2OverPi * (xf + coeff*xf*xf*xf)
	return float32(0.5 * xf * (1.0 + math.Tanh(inner)))
}

// TiledGEMMLayer evaluates C = act(A * B_packed + bias) where A is M x K,
// B_packed is pre-packed into 4x8 panels, and C is M x N.
func TiledGEMMLayer(
	M, K, N int,
	A []float32,
	packedB []float32,
	bias []float32,
	C []float32,
	packABuf []float32,
	applyGelu bool,
	residual []float32,
) {
	bPanelOffset := 0
	for jc := 0; jc < N; jc += NC {
		nc := NC
		if jc+nc > N {
			nc = N - jc
		}
		for pc := 0; pc < K; pc += KC {
			kc := KC
			if pc+kc > K {
				kc = K - pc
			}
			accumulate := pc > 0

			for ic := 0; ic < M; ic += MC {
				mc := MC
				if ic+mc > M {
					mc = M - ic
				}
				PackPanelA(A[ic*K+pc:], K, mc, kc, packABuf)

				panelB := bPanelOffset
				for jr := 0; jr < nc; jr += NR {
					stripStride := kc * NR
					for ir := 0; ir < mc; ir += MR {
						aOff := (ir / MR) * (MR * kc)
						cOff := (ic+ir)*N + (jc + jr)
						microKernel4x8(
							kc,
							packABuf[aOff:aOff+MR*kc],
							packedB[panelB:panelB+stripStride],
							C[cOff:],
							N,
							accumulate,
						)
					}
					panelB += stripStride
				}
			}
			bPanelOffset += (nc / NR) * kc * NR
		}
	}

	// Fused epilogue: bias + optional residual + optional tanh-GELU
	for m := 0; m < M; m++ {
		row := C[m*N : (m+1)*N]
		if residual != nil {
			resRow := residual[m*N : (m+1)*N]
			for n := 0; n < N; n++ {
				v := row[n] + bias[n] + resRow[n]
				if applyGelu {
					v = geluTanh(v)
				}
				row[n] = v
			}
		} else {
			for n := 0; n < N; n++ {
				v := row[n] + bias[n]
				if applyGelu {
					v = geluTanh(v)
				}
				row[n] = v
			}
		}
	}
}

// VerifyLayerRow checks one row of TiledGEMMLayer against a direct scalar GEMM + epilogue.
func VerifyLayerRow(
	rowIdx, K, N int,
	A, rawB, bias, actualC, residual []float32,
	applyGelu bool,
) float64 {
	maxErr := 0.0
	for n := 0; n < N; n++ {
		var acc float64
		for k := 0; k < K; k++ {
			acc += float64(A[rowIdx*K+k]) * float64(rawB[k*N+n])
		}
		v := float32(acc) + bias[n]
		if residual != nil {
			v += residual[rowIdx*N+n]
		}
		if applyGelu {
			v = geluTanh(v)
		}
		diff := math.Abs(float64(actualC[rowIdx*N+n]) - float64(v))
		if diff > maxErr {
			maxErr = diff
		}
	}
	return maxErr
}
