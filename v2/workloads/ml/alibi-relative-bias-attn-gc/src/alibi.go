package main

import (
	"math"
	"math/bits"
)

const (
	MaxSeq   = 64
	MaxHeads = 16
	MaxDim   = 32
	MaxModel = 256 // MaxHeads * MaxDim upper bound used per config: 8*32=256, 12*20=240, 16*16=256
)

type AlibiWorkspace struct {
	Slopes  [MaxHeads]float64
	X       [MaxSeq * MaxModel]float64
	Q       [MaxSeq * MaxModel]float64
	K       [MaxSeq * MaxModel]float64
	V       [MaxSeq * MaxModel]float64
	Out     [MaxSeq * MaxModel]float64
	AttnOut [MaxSeq * MaxModel]float64
	Logits  [MaxSeq]float64
	Probs   [MaxSeq]float64
	KvStepQ [MaxModel]float64
	KvStepO [MaxModel]float64
}

func ResetWorkspace(ws *AlibiWorkspace) {
	clear(ws.Slopes[:])
	clear(ws.X[:])
	clear(ws.Q[:])
	clear(ws.K[:])
	clear(ws.V[:])
	clear(ws.Out[:])
	clear(ws.AttnOut[:])
}

// ComputeAlibiSlopes computes the Press et al. (2022) geometric ALiBi slopes for any H >= 1.
// For H = 2^k, m_h = 2^(-8*(h+1)/H). For non-power-of-2 H, combines closest power of 2
// with interleaved half-step slopes from 2*closestPow2.
func ComputeAlibiSlopes(numHeads int, out []float64) {
	if numHeads <= 0 {
		return
	}
	u := uint(numHeads)
	pow2 := 1 << (bits.Len(u) - 1)
	if pow2 == numHeads {
		base := math.Pow(2.0, -8.0/float64(numHeads))
		cur := base
		for i := 0; i < numHeads; i++ {
			out[i] = cur
			cur *= base
		}
		return
	}

	// Closest smaller power of 2
	base := math.Pow(2.0, -8.0/float64(pow2))
	cur := base
	for i := 0; i < pow2; i++ {
		out[i] = cur
		cur *= base
	}

	// Remaining heads take every other exponent from 2*pow2
	extraBase := math.Pow(2.0, -8.0/float64(2*pow2))
	extraStep := extraBase * extraBase
	curExtra := extraBase
	for i := pow2; i < numHeads; i++ {
		out[i] = curExtra
		curExtra *= extraStep
	}
}

// ProjectQKV computes deterministic orthogonal-inspired Q, K, V projections from X.
func ProjectQKV(ws *AlibiWorkspace, seqLen, dModel int, seed uint64) {
	invSqrtM := 1.0 / math.Sqrt(float64(dModel))
	for t := 0; t < seqLen; t++ {
		xOff := t * dModel
		for c := 0; c < dModel; c++ {
			var sq, sk, sv float64
			// Strided structured Hadamard-like mixing across 8 taps for rich cross-feature coupling
			for k := 0; k < 8; k++ {
				j := (c*5 + k*(dModel/8+1) + int(seed&7)) % dModel
				xv := ws.X[xOff+j]
				ang := float64((c+1)*(k+1)+int(seed&15)) * 0.37
				sq += xv * math.Sin(ang)
				sk += xv * math.Cos(ang*1.13+0.5)
				sv += xv * math.Sin(ang*0.79-0.4)
			}
			ws.Q[xOff+c] = sq * invSqrtM * 1.4
			ws.K[xOff+c] = sk * invSqrtM * 1.4
			ws.V[xOff+c] = sv * invSqrtM
		}
	}
}

// CausalSoftMaxRow computes causal softmax over logits[0..rowIdx] with max subtraction.
func CausalSoftMaxRow(logits []float64, probs []float64, rowIdx int) float64 {
	maxVal := logits[0]
	for j := 1; j <= rowIdx; j++ {
		if logits[j] > maxVal {
			maxVal = logits[j]
		}
	}
	var sum float64
	for j := 0; j <= rowIdx; j++ {
		e := math.Exp(logits[j] - maxVal)
		probs[j] = e
		sum += e
	}
	invSum := 1.0 / sum
	for j := 0; j <= rowIdx; j++ {
		probs[j] *= invSum
	}
	return sum
}

// ForwardCausalAlibi runs multi-head ALiBi causal attention + residual RMSNorm.
// Returns max causal softmax row-sum deviation from 1.0.
func ForwardCausalAlibi(ws *AlibiWorkspace, seqLen, nHeads, headDim int) float64 {
	dModel := nHeads * headDim
	invSqrtD := 1.0 / math.Sqrt(float64(headDim))
	ComputeAlibiSlopes(nHeads, ws.Slopes[:nHeads])

	maxRowErr := 0.0
	for h := 0; h < nHeads; h++ {
		slope := ws.Slopes[h]
		hOff := h * headDim
		for i := 0; i < seqLen; i++ {
			qiBase := i*dModel + hOff
			// Compute pre-softmax logits with ALiBi linear distance penalty: -slope * (i - j)
			for j := 0; j <= i; j++ {
				kjBase := j*dModel + hOff
				var dot float64
				for d := 0; d < headDim; d++ {
					dot += ws.Q[qiBase+d] * ws.K[kjBase+d]
				}
				dist := float64(i - j)
				ws.Logits[j] = dot*invSqrtD - slope*dist
			}

			CausalSoftMaxRow(ws.Logits[:], ws.Probs[:], i)

			var pSum float64
			for j := 0; j <= i; j++ {
				pSum += ws.Probs[j]
			}
			err := math.Abs(pSum - 1.0)
			if err > maxRowErr {
				maxRowErr = err
			}

			// Weighted sum of V[0..i]
			oiBase := i*dModel + hOff
			for d := 0; d < headDim; d++ {
				ws.AttnOut[oiBase+d] = 0.0
			}
			for j := 0; j <= i; j++ {
				p := ws.Probs[j]
				vjBase := j*dModel + hOff
				for d := 0; d < headDim; d++ {
					ws.AttnOut[oiBase+d] += p * ws.V[vjBase+d]
				}
			}
		}
	}

	// Output projection + residual + RMSNorm
	for i := 0; i < seqLen; i++ {
		off := i * dModel
		var sqSum float64
		for c := 0; c < dModel; c++ {
			cNext := (c + 1) % dModel
			proj := 0.85*ws.AttnOut[off+c] + 0.15*ws.AttnOut[off+cNext]
			val := ws.X[off+c] + proj
			ws.Out[off+c] = val
			sqSum += val * val
		}
		rms := 1.0 / math.Sqrt(sqSum/float64(dModel)+1e-6)
		for c := 0; c < dModel; c++ {
			ws.Out[off+c] *= rms
		}
	}

	return maxRowErr
}

// StepKVCacheAlibi computes causal ALiBi attention for a single query position `pos`
// attending to cached keys/values `0..pos`, verifying incremental decoding equivalence.
func StepKVCacheAlibi(ws *AlibiWorkspace, pos, nHeads, headDim int) {
	dModel := nHeads * headDim
	invSqrtD := 1.0 / math.Sqrt(float64(headDim))

	for h := 0; h < nHeads; h++ {
		slope := ws.Slopes[h]
		hOff := h * headDim
		qBase := pos*dModel + hOff

		for j := 0; j <= pos; j++ {
			kjBase := j*dModel + hOff
			var dot float64
			for d := 0; d < headDim; d++ {
				dot += ws.Q[qBase+d] * ws.K[kjBase+d]
			}
			ws.Logits[j] = dot*invSqrtD - slope*float64(pos-j)
		}

		CausalSoftMaxRow(ws.Logits[:], ws.Probs[:], pos)

		for d := 0; d < headDim; d++ {
			ws.KvStepO[hOff+d] = 0.0
		}
		for j := 0; j <= pos; j++ {
			p := ws.Probs[j]
			vjBase := j*dModel + hOff
			for d := 0; d < headDim; d++ {
				ws.KvStepO[hOff+d] += p * ws.V[vjBase+d]
			}
		}
	}
}
