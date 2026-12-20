package main

const (
	MR = 4
	NR = 8
	MC = 32
	KC = 64
	NC = 64
)

// PackPanelB packs a K x N row-major weight matrix B into 4x8-aligned contiguous panels
// ordered by (kcBlock, ncBlock, nrStrip, k4, kLocal, nLocal) for L1-tiled GEMM streaming.
// Since all MLP layer dimensions are multiples of 8 (and K is a multiple of 4), every 4x8
// sub-panel is densely packed without padding waste.
func PackPanelB(src []float32, K, N int, dst []float32) {
	dstIdx := 0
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
			for jr := 0; jr < nc; jr += NR {
				col := jc + jr
				// Pack KC x 8 strip in 4x8 chunks along K
				k := 0
				for ; k+4 <= kc; k += 4 {
					row0 := (pc + k) * N + col
					row1 := (pc + k + 1) * N + col
					row2 := (pc + k + 2) * N + col
					row3 := (pc + k + 3) * N + col
					copy(dst[dstIdx:dstIdx+8], src[row0:row0+8])
					copy(dst[dstIdx+8:dstIdx+16], src[row1:row1+8])
					copy(dst[dstIdx+16:dstIdx+24], src[row2:row2+8])
					copy(dst[dstIdx+24:dstIdx+32], src[row3:row3+8])
					dstIdx += 32
				}
				for ; k < kc; k++ {
					row := (pc + k) * N + col
					copy(dst[dstIdx:dstIdx+8], src[row:row+8])
					dstIdx += 8
				}
			}
		}
	}
}

// PackPanelA packs an mc x kc block of row-major matrix A into MR=4 row-interleaved strips
// so the 4x8 micro-kernel reads sequential A elements without row-stride jumps.
func PackPanelA(src []float32, lda, mc, kc int, dst []float32) {
	dstIdx := 0
	for ir := 0; ir < mc; ir += MR {
		rows := MR
		if ir+rows > mc {
			rows = mc - ir
		}
		if rows == 4 {
			r0 := (ir + 0) * lda
			r1 := (ir + 1) * lda
			r2 := (ir + 2) * lda
			r3 := (ir + 3) * lda
			for k := 0; k < kc; k++ {
				dst[dstIdx+0] = src[r0+k]
				dst[dstIdx+1] = src[r1+k]
				dst[dstIdx+2] = src[r2+k]
				dst[dstIdx+3] = src[r3+k]
				dstIdx += 4
			}
		} else {
			for k := 0; k < kc; k++ {
				for r := 0; r < rows; r++ {
					dst[dstIdx+r] = src[(ir+r)*lda+k]
				}
				for r := rows; r < 4; r++ {
					dst[dstIdx+r] = 0
				}
				dstIdx += 4
			}
		}
	}
}
