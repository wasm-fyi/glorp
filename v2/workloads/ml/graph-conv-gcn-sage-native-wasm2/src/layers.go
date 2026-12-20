package main

import "math"

const (
	FeatDim    = 16
	HiddenDim  = 24
	NumClasses = 4
)

type GCNModel struct {
	W1 [FeatDim * HiddenDim]float64
	B1 [HiddenDim]float64
	W2 [HiddenDim * NumClasses]float64
	B2 [NumClasses]float64

	// Scratch buffers for forward & backward passes
	AX1    [MaxNodes * FeatDim]float64
	Z1     [MaxNodes * HiddenDim]float64
	H1     [MaxNodes * HiddenDim]float64
	AH1    [MaxNodes * HiddenDim]float64
	Logits [MaxNodes * NumClasses]float64

	DLogits [MaxNodes * NumClasses]float64
	DAH1    [MaxNodes * HiddenDim]float64
	DH1     [MaxNodes * HiddenDim]float64
	DZ1     [MaxNodes * HiddenDim]float64

	GW1 [FeatDim * HiddenDim]float64
	GB1 [HiddenDim]float64
	GW2 [HiddenDim * NumClasses]float64
	GB2 [NumClasses]float64
}

type GraphSAGEModel struct {
	// Layer 1: [2*FeatDim -> HiddenDim]
	W1 [2 * FeatDim * HiddenDim]float64
	B1 [HiddenDim]float64
	// Layer 2: [2*HiddenDim -> NumClasses]
	W2 [2 * HiddenDim * NumClasses]float64
	B2 [NumClasses]float64

	H1     [MaxNodes * HiddenDim]float64
	Logits [MaxNodes * NumClasses]float64
}

func (m *GCNModel) InitWeights(seed uint64) {
	rng := seed
	s1 := math.Sqrt(2.0 / float64(FeatDim+HiddenDim))
	for i := 0; i < len(m.W1); i++ {
		m.W1[i] = (nextUniform(&rng)*2.0 - 1.0) * s1
	}
	for i := 0; i < HiddenDim; i++ {
		m.B1[i] = 0.0
	}
	s2 := math.Sqrt(2.0 / float64(HiddenDim+NumClasses))
	for i := 0; i < len(m.W2); i++ {
		m.W2[i] = (nextUniform(&rng)*2.0 - 1.0) * s2
	}
	for i := 0; i < NumClasses; i++ {
		m.B2[i] = 0.0
	}
}

func (m *GCNModel) Forward(g *CSRGraph, x *[MaxNodes * FeatDim]float64) {
	n := g.NumNodes

	// 1. AX1 = A_hat * X
	for u := 0; u < n; u++ {
		outOff := u * FeatDim
		for f := 0; f < FeatDim; f++ {
			m.AX1[outOff+f] = 0.0
		}
		s := int(g.RowPtr[u])
		e := int(g.RowPtr[u+1])
		for k := s; k < e; k++ {
			v := int(g.ColIdx[k])
			w := g.NormW[k]
			inOff := v * FeatDim
			for f := 0; f < FeatDim; f++ {
				m.AX1[outOff+f] += w * x[inOff+f]
			}
		}
	}

	// 2. Z1 = AX1 * W1 + B1, H1 = ReLU(Z1)
	for u := 0; u < n; u++ {
		xOff := u * FeatDim
		hOff := u * HiddenDim
		for h := 0; h < HiddenDim; h++ {
			acc := m.B1[h]
			for f := 0; f < FeatDim; f++ {
				acc += m.AX1[xOff+f] * m.W1[f*HiddenDim+h]
			}
			m.Z1[hOff+h] = acc
			if acc > 0.0 {
				m.H1[hOff+h] = acc
			} else {
				m.H1[hOff+h] = 0.0
			}
		}
	}

	// 3. AH1 = A_hat * H1
	for u := 0; u < n; u++ {
		outOff := u * HiddenDim
		for h := 0; h < HiddenDim; h++ {
			m.AH1[outOff+h] = 0.0
		}
		s := int(g.RowPtr[u])
		e := int(g.RowPtr[u+1])
		for k := s; k < e; k++ {
			v := int(g.ColIdx[k])
			w := g.NormW[k]
			inOff := v * HiddenDim
			for h := 0; h < HiddenDim; h++ {
				m.AH1[outOff+h] += w * m.H1[inOff+h]
			}
		}
	}

	// 4. Logits = AH1 * W2 + B2
	for u := 0; u < n; u++ {
		hOff := u * HiddenDim
		lOff := u * NumClasses
		for c := 0; c < NumClasses; c++ {
			acc := m.B2[c]
			for h := 0; h < HiddenDim; h++ {
				acc += m.AH1[hOff+h] * m.W2[h*NumClasses+c]
			}
			m.Logits[lOff+c] = acc
		}
	}
}

func (m *GCNModel) TrainStep(g *CSRGraph, x *[MaxNodes * FeatDim]float64, labels []int32, trainMask []bool, lr float64, l2 float64) float64 {
	m.Forward(g, x)
	n := g.NumNodes

	trainCount := 0
	for u := 0; u < n; u++ {
		if trainMask[u] {
			trainCount++
		}
	}
	invN := 1.0 / float64(trainCount)
	loss := 0.0

	for u := 0; u < n; u++ {
		lOff := u * NumClasses
		if !trainMask[u] {
			for c := 0; c < NumClasses; c++ {
				m.DLogits[lOff+c] = 0.0
			}
			continue
		}
		maxL := m.Logits[lOff]
		for c := 1; c < NumClasses; c++ {
			if m.Logits[lOff+c] > maxL {
				maxL = m.Logits[lOff+c]
			}
		}
		var probs [NumClasses]float64
		sumE := 0.0
		for c := 0; c < NumClasses; c++ {
			probs[c] = math.Exp(m.Logits[lOff+c] - maxL)
			sumE += probs[c]
		}
		invS := 1.0 / sumE
		y := int(labels[u])
		for c := 0; c < NumClasses; c++ {
			p := probs[c] * invS
			if c == y {
				loss -= math.Log(math.Max(p, 1e-12))
				m.DLogits[lOff+c] = (p - 1.0) * invN
			} else {
				m.DLogits[lOff+c] = p * invN
			}
		}
	}
	loss *= invN

	// Gradients for Layer 2: GW2 = AH1^T * DLogits, GB2, DAH1 = DLogits * W2^T
	for i := 0; i < len(m.GW2); i++ {
		m.GW2[i] = l2 * m.W2[i]
	}
	for c := 0; c < NumClasses; c++ {
		m.GB2[c] = 0.0
	}
	for u := 0; u < n; u++ {
		lOff := u * NumClasses
		hOff := u * HiddenDim
		for c := 0; c < NumClasses; c++ {
			dl := m.DLogits[lOff+c]
			m.GB2[c] += dl
			for h := 0; h < HiddenDim; h++ {
				m.GW2[h*NumClasses+c] += m.AH1[hOff+h] * dl
			}
		}
		for h := 0; h < HiddenDim; h++ {
			acc := 0.0
			for c := 0; c < NumClasses; c++ {
				acc += m.DLogits[lOff+c] * m.W2[h*NumClasses+c]
			}
			m.DAH1[hOff+h] = acc
		}
	}

	// Propagate back through symmetric A_hat: DH1 = A_hat * DAH1
	for u := 0; u < n; u++ {
		outOff := u * HiddenDim
		for h := 0; h < HiddenDim; h++ {
			m.DH1[outOff+h] = 0.0
		}
		s := int(g.RowPtr[u])
		e := int(g.RowPtr[u+1])
		for k := s; k < e; k++ {
			v := int(g.ColIdx[k])
			w := g.NormW[k]
			inOff := v * HiddenDim
			for h := 0; h < HiddenDim; h++ {
				m.DH1[outOff+h] += w * m.DAH1[inOff+h]
			}
		}
		for h := 0; h < HiddenDim; h++ {
			if m.Z1[outOff+h] > 0.0 {
				m.DZ1[outOff+h] = m.DH1[outOff+h]
			} else {
				m.DZ1[outOff+h] = 0.0
			}
		}
	}

	// Gradients for Layer 1: GW1 = AX1^T * DZ1, GB1
	for i := 0; i < len(m.GW1); i++ {
		m.GW1[i] = l2 * m.W1[i]
	}
	for h := 0; h < HiddenDim; h++ {
		m.GB1[h] = 0.0
	}
	for u := 0; u < n; u++ {
		xOff := u * FeatDim
		hOff := u * HiddenDim
		for h := 0; h < HiddenDim; h++ {
			dz := m.DZ1[hOff+h]
			m.GB1[h] += dz
			for f := 0; f < FeatDim; f++ {
				m.GW1[f*HiddenDim+h] += m.AX1[xOff+f] * dz
			}
		}
	}

	// SGD parameter update
	for i := 0; i < len(m.W1); i++ {
		m.W1[i] -= lr * m.GW1[i]
	}
	for i := 0; i < HiddenDim; i++ {
		m.B1[i] -= lr * m.GB1[i]
	}
	for i := 0; i < len(m.W2); i++ {
		m.W2[i] -= lr * m.GW2[i]
	}
	for i := 0; i < NumClasses; i++ {
		m.B2[i] -= lr * m.GB2[i]
	}

	return loss
}

func (m *GCNModel) EvalAccuracy(g *CSRGraph, labels []int32, mask []bool) float64 {
	correct := 0
	total := 0
	for u := 0; u < g.NumNodes; u++ {
		if !mask[u] {
			continue
		}
		total++
		lOff := u * NumClasses
		bestC := 0
		bestV := m.Logits[lOff]
		for c := 1; c < NumClasses; c++ {
			if m.Logits[lOff+c] > bestV {
				bestV = m.Logits[lOff+c]
				bestC = c
			}
		}
		if int32(bestC) == labels[u] {
			correct++
		}
	}
	if total == 0 {
		return 0.0
	}
	return float64(correct) / float64(total)
}

func (s *GraphSAGEModel) InitFromGCN(gcn *GCNModel, seed uint64) {
	// Transfer learned self/neighbor feature subspaces + deterministic perturbations
	rng := seed
	for f := 0; f < FeatDim; f++ {
		for h := 0; h < HiddenDim; h++ {
			w := gcn.W1[f*HiddenDim+h]
			s.W1[f*HiddenDim+h] = 0.65 * w
			s.W1[(FeatDim+f)*HiddenDim+h] = 0.85 * w + 0.02*(nextUniform(&rng)*2.0-1.0)
		}
	}
	for h := 0; h < HiddenDim; h++ {
		s.B1[h] = gcn.B1[h]
		for c := 0; c < NumClasses; c++ {
			w := gcn.W2[h*NumClasses+c]
			s.W2[h*NumClasses+c] = 0.75 * w
			s.W2[(HiddenDim+h)*NumClasses+c] = 0.75 * w
		}
	}
	for c := 0; c < NumClasses; c++ {
		s.B2[c] = gcn.B2[c]
	}
}

// ForwardInductive runs 2-hop GraphSAGE mean-pooling with deterministic neighbor sampling (sampleK).
func (s *GraphSAGEModel) ForwardInductive(g *CSRGraph, x *[MaxNodes * FeatDim]float64, sampleK int) bool {
	n := g.NumNodes
	var agg1 [FeatDim]float64

	// Hop 1: [x_u || MEAN_{v in S(u)} x_v] -> ReLU -> L2 normalize
	for u := 0; u < n; u++ {
		start := int(g.RowPtr[u])
		end := int(g.RowPtr[u+1])
		deg := end - start
		for f := 0; f < FeatDim; f++ {
			agg1[f] = 0.0
		}
		cnt := 0
		if deg <= sampleK {
			for k := start; k < end; k++ {
				v := int(g.ColIdx[k])
				vOff := v * FeatDim
				for f := 0; f < FeatDim; f++ {
					agg1[f] += x[vOff+f]
				}
				cnt++
			}
		} else {
			// Deterministic strided neighbor sampling
			for i := 0; i < sampleK; i++ {
				idx := start + (i*deg)/sampleK
				v := int(g.ColIdx[idx])
				vOff := v * FeatDim
				for f := 0; f < FeatDim; f++ {
					agg1[f] += x[vOff+f]
				}
				cnt++
			}
		}
		invC := 1.0 / float64(cnt)
		for f := 0; f < FeatDim; f++ {
			agg1[f] *= invC
		}

		uOff := u * FeatDim
		hOff := u * HiddenDim
		sqNorm := 0.0
		for h := 0; h < HiddenDim; h++ {
			acc := s.B1[h]
			for f := 0; f < FeatDim; f++ {
				acc += x[uOff+f]*s.W1[f*HiddenDim+h] + agg1[f]*s.W1[(FeatDim+f)*HiddenDim+h]
			}
			if acc < 0.0 {
				acc = 0.0
			}
			s.H1[hOff+h] = acc
			sqNorm += acc * acc
		}
		norm := math.Sqrt(math.Max(sqNorm, 1e-12))
		invNorm := 1.0 / norm
		for h := 0; h < HiddenDim; h++ {
			s.H1[hOff+h] *= invNorm
		}
		if sqNorm > 1e-6 {
			checkNorm := 0.0
			for h := 0; h < HiddenDim; h++ {
				checkNorm += s.H1[hOff+h] * s.H1[hOff+h]
			}
			if math.Abs(checkNorm-1.0) > 1e-6 {
				return false
			}
		}
	}

	// Hop 2: [h1_u || MEAN_{v in S(u)} h1_v] -> Logits
	var agg2 [HiddenDim]float64
	for u := 0; u < n; u++ {
		start := int(g.RowPtr[u])
		end := int(g.RowPtr[u+1])
		deg := end - start
		for h := 0; h < HiddenDim; h++ {
			agg2[h] = 0.0
		}
		cnt := 0
		if deg <= sampleK {
			for k := start; k < end; k++ {
				v := int(g.ColIdx[k])
				vOff := v * HiddenDim
				for h := 0; h < HiddenDim; h++ {
					agg2[h] += s.H1[vOff+h]
				}
				cnt++
			}
		} else {
			for i := 0; i < sampleK; i++ {
				idx := start + (i*deg)/sampleK
				v := int(g.ColIdx[idx])
				vOff := v * HiddenDim
				for h := 0; h < HiddenDim; h++ {
					agg2[h] += s.H1[vOff+h]
				}
				cnt++
			}
		}
		invC := 1.0 / float64(cnt)
		for h := 0; h < HiddenDim; h++ {
			agg2[h] *= invC
		}

		uOff := u * HiddenDim
		lOff := u * NumClasses
		for c := 0; c < NumClasses; c++ {
			acc := s.B2[c]
			for h := 0; h < HiddenDim; h++ {
				acc += s.H1[uOff+h]*s.W2[h*NumClasses+c] + agg2[h]*s.W2[(HiddenDim+h)*NumClasses+c]
			}
			s.Logits[lOff+c] = acc
		}
	}
	return true
}
