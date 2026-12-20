package main

import "math"

const (
	SeqLen    = 48
	DModel    = 32
	Expand    = 2
	DInner    = DModel * Expand // 64
	DState    = 16
	DtRank    = 8
	ConvK     = 4
	NumLayers = 4
	VocabSize = 64
)

type MambaBlockWeights struct {
	NormWeight [DModel]float64
	InProjW    [2 * DInner * DModel]float64
	ConvW      [DInner * ConvK]float64
	ConvBias   [DInner]float64
	XProjW     [(DtRank + 2*DState) * DInner]float64
	DtProjW    [DInner * DtRank]float64
	DtProjBias [DInner]float64
	ALog       [DInner * DState]float64
	DSkip      [DInner]float64
	OutProjW   [DModel * DInner]float64
}

type S6Workspace struct {
	Normed     [SeqLen * DModel]float64
	XZProj     [SeqLen * 2 * DInner]float64
	XBranch    [SeqLen * DInner]float64
	ZBranch    [SeqLen * DInner]float64
	ConvOut    [SeqLen * DInner]float64
	XProjOut   [SeqLen * (DtRank + 2*DState)]float64
	DtRaw      [SeqLen * DtRank]float64
	Dt         [SeqLen * DInner]float64
	B          [SeqLen * DState]float64
	C          [SeqLen * DState]float64
	YSeq       [SeqLen * DInner]float64
	YPar       [SeqLen * DInner]float64
	BlockOut   [SeqLen * DModel]float64
	ABar       [SeqLen * DState]float64
	BBarX      [SeqLen * DState]float64
	ScanA      [SeqLen * DState]float64
	ScanB      [SeqLen * DState]float64
	SeqState   [DState]float64
}

func runSequentialChannelScan(
	xConv, dt, bMat, cMat, aLog, dSkip []float64,
	yOut []float64,
	ws *S6Workspace,
) {
	for d := 0; d < DInner; d++ {
		for n := 0; n < DState; n++ {
			ws.SeqState[n] = 0.0
		}
		dVal := dSkip[d]
		for t := 0; t < SeqLen; t++ {
			dtVal := dt[t*DInner+d]
			xt := xConv[t*DInner+d]
			bOff := t * DState
			cOff := t * DState
			var yt float64
			for n := 0; n < DState; n++ {
				a := -math.Exp(aLog[d*DState+n])
				da := dtVal * a
				aBar := math.Exp(da)
				bBar := zohBeta(da) * dtVal * bMat[bOff+n]
				h := aBar*ws.SeqState[n] + bBar*xt
				ws.SeqState[n] = h
				yt += cMat[cOff+n] * h
			}
			yOut[t*DInner+d] = yt + dVal*xt
		}
	}
}

// runParallelPrefixChannelScan computes the exact same selective recurrence via
// a Blelloch work-efficient associative prefix scan over affine operators (a, b):
// (a1, b1) o (a2, b2) = (a2 * a1, a2 * b1 + b2).
func runParallelPrefixChannelScan(
	xConv, dt, bMat, cMat, aLog, dSkip []float64,
	yOut []float64,
	ws *S6Workspace,
) {
	// Pad size to next power of 2 >= SeqLen (64 for SeqLen=48)
	const pow2 = 64
	var pA [pow2]float64
	var pB [pow2]float64

	for d := 0; d < DInner; d++ {
		dVal := dSkip[d]
		for t := 0; t < SeqLen; t++ {
			yOut[t*DInner+d] = dVal * xConv[t*DInner+d]
		}
		for n := 0; n < DState; n++ {
			a := -math.Exp(aLog[d*DState+n])
			for t := 0; t < SeqLen; t++ {
				dtVal := dt[t*DInner+d]
				xt := xConv[t*DInner+d]
				da := dtVal * a
				pA[t] = math.Exp(da)
				pB[t] = zohBeta(da) * dtVal * bMat[t*DState+n] * xt
			}
			for t := SeqLen; t < pow2; t++ {
				pA[t] = 1.0
				pB[t] = 0.0
			}

			// Hillis-Steele / associative doubling inclusive prefix scan (exact for affine composition)
			for stride := 1; stride < pow2; stride <<= 1 {
				for t := pow2 - 1; t >= stride; t-- {
					prev := t - stride
					a2 := pA[t]
					b2 := pB[t]
					pA[t] = a2 * pA[prev]
					pB[t] = a2*pB[prev] + b2
				}
			}

			for t := 0; t < SeqLen; t++ {
				yOut[t*DInner+d] += cMat[t*DState+n] * pB[t]
			}
		}
	}
}

func runMambaBlock(xIn []float64, w *MambaBlockWeights, ws *S6Workspace, verifyParallel bool) bool {
	// 1. Pre-norm
	rmsNormSeq(xIn, w.NormWeight[:], ws.Normed[:], SeqLen, DModel, 1e-5)

	// 2. Input projection -> split into X (SSM branch) and Z (SiLU gate branch)
	linearProjSeq(ws.Normed[:], w.InProjW[:], nil, ws.XZProj[:], SeqLen, DModel, 2*DInner)
	for t := 0; t < SeqLen; t++ {
		src := t * 2 * DInner
		dst := t * DInner
		for d := 0; d < DInner; d++ {
			ws.XBranch[dst+d] = ws.XZProj[src+d]
			ws.ZBranch[dst+d] = ws.XZProj[src+DInner+d]
		}
	}

	// 3. Causal 1D depthwise convolution + SiLU activation
	causalConv1DSeq(ws.XBranch[:], w.ConvW[:], w.ConvBias[:], ws.ConvOut[:], SeqLen, DInner, ConvK)

	// 4. Input-dependent delta, B, C projections (S6 selective mechanism)
	projDim := DtRank + 2*DState
	linearProjSeq(ws.ConvOut[:], w.XProjW[:], nil, ws.XProjOut[:], SeqLen, DInner, projDim)
	for t := 0; t < SeqLen; t++ {
		src := t * projDim
		for r := 0; r < DtRank; r++ {
			ws.DtRaw[t*DtRank+r] = ws.XProjOut[src+r]
		}
		for n := 0; n < DState; n++ {
			ws.B[t*DState+n] = ws.XProjOut[src+DtRank+n]
			ws.C[t*DState+n] = ws.XProjOut[src+DtRank+DState+n]
		}
	}

	// 5. dt = softplus(dt_proj(dt_raw) + dt_bias)
	linearProjSeq(ws.DtRaw[:], w.DtProjW[:], w.DtProjBias[:], ws.Dt[:], SeqLen, DtRank, DInner)
	for i := 0; i < SeqLen*DInner; i++ {
		ws.Dt[i] = softplus(ws.Dt[i])
	}

	// 6. Selective state scan (sequential + optional parallel prefix verification)
	runSequentialChannelScan(ws.ConvOut[:], ws.Dt[:], ws.B[:], ws.C[:], w.ALog[:], w.DSkip[:], ws.YSeq[:], ws)
	if verifyParallel {
		runParallelPrefixChannelScan(ws.ConvOut[:], ws.Dt[:], ws.B[:], ws.C[:], w.ALog[:], w.DSkip[:], ws.YPar[:], ws)
		for i := 0; i < SeqLen*DInner; i++ {
			if math.Abs(ws.YSeq[i]-ws.YPar[i]) > 1e-8 {
				return false
			}
		}
	}

	// 7. Multiplicative SiLU gating & output projection
	for i := 0; i < SeqLen*DInner; i++ {
		ws.YSeq[i] *= silu(ws.ZBranch[i])
	}
	linearProjSeq(ws.YSeq[:], w.OutProjW[:], nil, ws.BlockOut[:], SeqLen, DInner, DModel)

	// 8. Residual connection in-place on xIn
	for i := 0; i < SeqLen*DModel; i++ {
		xIn[i] += ws.BlockOut[i]
	}
	return true
}
