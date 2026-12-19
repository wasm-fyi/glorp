package main

import "math"

// FlashAttentionForward computes exact tiled FlashAttention-2 forward with online softmax
// rescaling, causal masking, optional sliding-window masking, and Grouped-Query Attention (GQA).
func (ws *AttentionWorkspace) FlashAttentionForward(cfg AttentionConfig) {
	sc := &ws.Scratch
	n := cfg.SeqLen
	d := cfg.HeadDim
	scale := cfg.Scale
	groupSize := cfg.NumQHeads / cfg.NumKVHeads

	for qh := 0; qh < cfg.NumQHeads; qh++ {
		kvh := qh / groupSize

		for qStart := 0; qStart < n; qStart += Br {
			qRows := Br
			if qStart+qRows > n {
				qRows = n - qStart
			}

			// 1. Load Q tile [qRows x d] into SRAM & initialize running statistics (m, l, O_tile)
			for r := 0; r < qRows; r++ {
				srcBase := qOffset(qh, qStart+r, 0)
				copy(sc.Q[r][:d], ws.Q[srcBase:srcBase+d])
				for k := 0; k < d; k++ {
					sc.O[r][k] = 0
				}
				sc.M[r] = NegInf
				sc.L[r] = 0
			}

			// Determine active K/V block range for causal / sliding-window bounds
			kMin := 0
			if cfg.WindowSize > 0 && qStart-cfg.WindowSize+1 > 0 {
				kMin = ((qStart - cfg.WindowSize + 1) / Bc) * Bc
			}
			kMax := n
			if cfg.Causal {
				maxQueryRow := qStart + qRows - 1
				if maxQueryRow+1 < kMax {
					kMax = maxQueryRow + 1
				}
			}

			// 2. Inner loop over K/V blocks [Bc x d]
			for kStart := kMin; kStart < kMax; kStart += Bc {
				kCols := Bc
				if kStart+kCols > kMax {
					kCols = kMax - kStart
				}

				// Load K and V tiles into SRAM
				for c := 0; c < kCols; c++ {
					kvBase := kvOffset(kvh, kStart+c, 0)
					copy(sc.K[c][:d], ws.K[kvBase:kvBase+d])
					copy(sc.V[c][:d], ws.V[kvBase:kvBase+d])
				}

				// Compute scaled attention scores S = (Q_tile * K_tile^T) * scale with masking
				for r := 0; r < qRows; r++ {
					qPos := qStart + r
					qRow := &sc.Q[r]
					for c := 0; c < kCols; c++ {
						kPos := kStart + c
						if (cfg.Causal && kPos > qPos) || (cfg.WindowSize > 0 && qPos-kPos >= cfg.WindowSize) {
							sc.S[r][c] = NegInf
							continue
						}
						kRow := &sc.K[c]
						var dot float32
						for k := 0; k < d; k += 4 {
							dot += qRow[k]*kRow[k] +
								qRow[k+1]*kRow[k+1] +
								qRow[k+2]*kRow[k+2] +
								qRow[k+3]*kRow[k+3]
						}
						sc.S[r][c] = dot * scale
					}
				}

				// Online softmax update & unnormalized O rescaling (FlashAttention-2)
				for r := 0; r < qRows; r++ {
					mBlock := NegInf
					for c := 0; c < kCols; c++ {
						if sc.S[r][c] > mBlock {
							mBlock = sc.S[r][c]
						}
					}

					// Skip completely masked rows in this K/V block
					if mBlock <= -1e20 {
						continue
					}

					mPrev := sc.M[r]
					mNew := mPrev
					if mBlock > mNew {
						mNew = mBlock
					}

					var alpha float32
					if mPrev <= -1e20 {
						alpha = 0
					} else {
						alpha = float32(math.Exp(float64(mPrev - mNew)))
					}

					var lBlock float32
					for c := 0; c < kCols; c++ {
						s := sc.S[r][c]
						if s <= -1e20 {
							sc.P[r][c] = 0
						} else {
							p := float32(math.Exp(float64(s - mNew)))
							sc.P[r][c] = p
							lBlock += p
						}
					}

					// Rescale previous accumulator O_tile by alpha
					oRow := &sc.O[r]
					if alpha == 0 {
						for k := 0; k < d; k++ {
							oRow[k] = 0
						}
					} else if alpha != 1 {
						for k := 0; k < d; k++ {
							oRow[k] *= alpha
						}
					}

					// Accumulate P_tile[r] * V_tile
					for c := 0; c < kCols; c++ {
						p := sc.P[r][c]
						if p == 0 {
							continue
						}
						vRow := &sc.V[c]
						for k := 0; k < d; k += 4 {
							oRow[k] += p * vRow[k]
							oRow[k+1] += p * vRow[k+1]
							oRow[k+2] += p * vRow[k+2]
							oRow[k+3] += p * vRow[k+3]
						}
					}

					sc.L[r] = alpha*sc.L[r] + lBlock
					sc.M[r] = mNew
				}
			}

			// 3. Epilogue: normalize O_tile by l[r] and store O + LogSumExp to global memory
			for r := 0; r < qRows; r++ {
				invL := float32(0)
				lse := NegInf
				if sc.L[r] > 0 {
					invL = float32(1.0 / float64(sc.L[r]))
					lse = sc.M[r] + float32(math.Log(float64(sc.L[r])))
				}
				dstBase := qOffset(qh, qStart+r, 0)
				oRow := &sc.O[r]
				for k := 0; k < d; k++ {
					ws.O[dstBase+k] = oRow[k] * invL
				}
				ws.LSE[lseOffset(qh, qStart+r)] = lse
			}
		}
	}
}
