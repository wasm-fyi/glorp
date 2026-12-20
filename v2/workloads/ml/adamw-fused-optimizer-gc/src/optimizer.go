package main

import "math"

type AdamWConfig struct {
	BaseLR      float64
	MinLR       float64
	Beta1       float64
	Beta2       float64
	Eps         float64
	WeightDecay float64
	MaxGradNorm float64
	WarmupSteps int
	TotalSteps  int
}

// CosineWarmupLR computes linear warmup followed by cosine annealing decay.
func CosineWarmupLR(step, warmupSteps, totalSteps int, baseLR, minLR float64) float64 {
	if step <= warmupSteps {
		return baseLR * float64(step) / float64(warmupSteps)
	}
	if step >= totalSteps {
		return minLR
	}
	progress := float64(step-warmupSteps) / float64(totalSteps-warmupSteps)
	cosine := 0.5 * (1.0 + math.Cos(math.Pi*progress))
	return minLR + (baseLR-minLR)*cosine
}

// GlobalGradNormClip reduces the global L2 norm across parameter tensors and returns clip scale.
func GlobalGradNormClip(grads []float32, maxNorm float64) (float64, float64) {
	var sumSq float64
	for i := 0; i < len(grads); i++ {
		g := float64(grads[i])
		sumSq += g * g
	}
	norm := math.Sqrt(sumSq)
	if norm > maxNorm && norm > 0.0 {
		return norm, maxNorm / (norm + 1e-6)
	}
	return norm, 1.0
}

// FusedAdamWStep performs gradient clipping, moment updates, bias correction,
// decoupled weight decay (for decayCount weights only; biases/norms excluded),
// and parameter update in a single fused sweep.
func FusedAdamWStep(
	params, grads, m, v []float32,
	decayCount int,
	step int,
	cfg AdamWConfig,
) (lr float64, gradNorm float64, clipScale float64) {
	lr = CosineWarmupLR(step, cfg.WarmupSteps, cfg.TotalSteps, cfg.BaseLR, cfg.MinLR)
	gradNorm, clipScale = GlobalGradNormClip(grads, cfg.MaxGradNorm)

	bc1 := 1.0 - math.Pow(cfg.Beta1, float64(step))
	bc2 := 1.0 - math.Pow(cfg.Beta2, float64(step))
	oneMinusB1 := 1.0 - cfg.Beta1
	oneMinusB2 := 1.0 - cfg.Beta2
	decayFactor := lr * cfg.WeightDecay

	for i := 0; i < len(params); i++ {
		g := float64(grads[i]) * clipScale
		mi := cfg.Beta1*float64(m[i]) + oneMinusB1*g
		vi := cfg.Beta2*float64(v[i]) + oneMinusB2*g*g

		m[i] = float32(mi)
		v[i] = float32(vi)

		mHat := mi / bc1
		vHat := vi / bc2

		p := float64(params[i])
		if i < decayCount {
			p -= decayFactor * p
		}
		p -= lr * mHat / (math.Sqrt(vHat) + cfg.Eps)
		params[i] = float32(p)
	}
	return lr, gradNorm, clipScale
}
