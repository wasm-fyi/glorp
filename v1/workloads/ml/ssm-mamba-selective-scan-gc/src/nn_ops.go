package main

import (
	"encoding/binary"
	"math"
	"math/bits"
)

func sigmoid(x float64) float64 {
	if x >= 0 {
		return 1.0 / (1.0 + math.Exp(-x))
	}
	z := math.Exp(x)
	return z / (1.0 + z)
}

func silu(x float64) float64 {
	return x * sigmoid(x)
}

func softplus(x float64) float64 {
	if x > 20.0 {
		return x
	}
	if x < -20.0 {
		return math.Exp(x)
	}
	return math.Log1p(math.Exp(x))
}

// zohBeta computes (exp(x) - 1) / x accurately even when |x| is tiny.
func zohBeta(x float64) float64 {
	if math.Abs(x) < 1e-4 {
		return 1.0 + x*(0.5+x*(1.0/6.0+x*(1.0/24.0)))
	}
	return math.Expm1(x) / x
}

func rmsNormSeq(x, gamma, out []float64, seqLen, dim int, eps float64) {
	invDim := 1.0 / float64(dim)
	for t := 0; t < seqLen; t++ {
		off := t * dim
		var ss float64
		for d := 0; d < dim; d++ {
			v := x[off+d]
			ss += v * v
		}
		invRms := 1.0 / math.Sqrt(ss*invDim+eps)
		for d := 0; d < dim; d++ {
			out[off+d] = x[off+d] * invRms * gamma[d]
		}
	}
}

func linearProjSeq(x, w, bias, out []float64, seqLen, dIn, dOut int) {
	for t := 0; t < seqLen; t++ {
		xOff := t * dIn
		oOff := t * dOut
		for o := 0; o < dOut; o++ {
			var acc float64
			if bias != nil {
				acc = bias[o]
			}
			wOff := o * dIn
			for i := 0; i < dIn; i++ {
				acc += x[xOff+i] * w[wOff+i]
			}
			out[oOff+o] = acc
		}
	}
}

func causalConv1DSeq(x, w, bias, out []float64, seqLen, channels, kSize int) {
	for t := 0; t < seqLen; t++ {
		oOff := t * channels
		for c := 0; c < channels; c++ {
			acc := bias[c]
			wOff := c * kSize
			for k := 0; k < kSize; k++ {
				srcT := t - (kSize - 1 - k)
				if srcT >= 0 {
					acc += x[srcT*channels+c] * w[wOff+k]
				}
			}
			out[oOff+c] = silu(acc)
		}
	}
}

func softmaxLast(logits, probs []float64, n int) {
	mx := logits[0]
	for i := 1; i < n; i++ {
		if logits[i] > mx {
			mx = logits[i]
		}
	}
	var sum float64
	for i := 0; i < n; i++ {
		e := math.Exp(logits[i] - mx)
		probs[i] = e
		sum += e
	}
	inv := 1.0 / sum
	for i := 0; i < n; i++ {
		probs[i] *= inv
	}
}

func fnv1a64Float64(h uint64, x float64, scratch *[8]byte) uint64 {
	if x > 1e6 {
		x = 1e6
	} else if x < -1e6 {
		x = -1e6
	}
	q := uint64(int64(math.Round(x * 1048576.0)))
	binary.LittleEndian.PutUint64(scratch[:], q)
	for i := 0; i < 8; i++ {
		h ^= uint64(scratch[i])
		h *= 1099511628211
	}
	return bits.RotateLeft64(h, 5)
}
