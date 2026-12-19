package main

import "math"

// VerifyAttentionRow computes exact materialized softmax attention for a single (head, queryPos)
// and returns the maximum absolute error against the tiled FlashAttention output and LSE.
func (ws *AttentionWorkspace) VerifyAttentionRow(cfg AttentionConfig, qh, qPos int) float64 {
	var scores [SeqLen]float64
	groupSize := cfg.NumQHeads / cfg.NumKVHeads
	kvh := qh / groupSize
	qBase := qOffset(qh, qPos, 0)
	d := cfg.HeadDim

	maxScore := -1e30
	for kPos := 0; kPos < cfg.SeqLen; kPos++ {
		if (cfg.Causal && kPos > qPos) || (cfg.WindowSize > 0 && qPos-kPos >= cfg.WindowSize) {
			scores[kPos] = -1e30
			continue
		}
		kBase := kvOffset(kvh, kPos, 0)
		var dot float64
		for k := 0; k < d; k++ {
			dot += float64(ws.Q[qBase+k]) * float64(ws.K[kBase+k])
		}
		s := dot * float64(cfg.Scale)
		scores[kPos] = s
		if s > maxScore {
			maxScore = s
		}
	}

	var sumExp float64
	for kPos := 0; kPos < cfg.SeqLen; kPos++ {
		if scores[kPos] <= -1e20 {
			scores[kPos] = 0
		} else {
			w := math.Exp(scores[kPos] - maxScore)
			scores[kPos] = w
			sumExp += w
		}
	}

	var refOut [HeadDim]float64
	for kPos := 0; kPos < cfg.SeqLen; kPos++ {
		w := scores[kPos]
		if w == 0 {
			continue
		}
		p := w / sumExp
		vBase := kvOffset(kvh, kPos, 0)
		for k := 0; k < d; k++ {
			refOut[k] += p * float64(ws.V[vBase+k])
		}
	}

	oBase := qOffset(qh, qPos, 0)
	maxErr := 0.0
	for k := 0; k < d; k++ {
		diff := math.Abs(float64(ws.O[oBase+k]) - refOut[k])
		if diff > maxErr {
			maxErr = diff
		}
	}

	refLSE := maxScore + math.Log(sumExp)
	lseDiff := math.Abs(float64(ws.LSE[lseOffset(qh, qPos)]) - refLSE)
	if lseDiff > maxErr {
		maxErr = lseDiff
	}
	return maxErr
}
