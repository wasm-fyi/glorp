package main

import (
	"math"
	"sort"
)

type ParticleWorkspace struct {
	particles [maxParticles][maxStateDim]float64
	scratch   [maxParticles][maxStateDim]float64
	logW      [maxParticles]float64
	weights   [maxParticles]float64
	ancestors [maxParticles]int
	sortedX0  [maxParticles]float64
}

var gWorkspace ParticleWorkspace

type SMCResult struct {
	LogMarginalLik float64
	RMSE           float64
	MeanNeff       float64
	ResampleCount  int
	FinalQ05       float64
	FinalQ50       float64
	FinalQ95       float64
	FinalMean      [maxStateDim]float64
}

func RunBootstrapSMC(d *StateSpaceData, seed uint64) SMCResult {
	gWorkspace = ParticleWorkspace{}
	var rng SMCPRNG
	rng.Seed(seed)

	n := d.NPart
	dim := d.Dim
	initLogW := -math.Log(float64(n))

	// Initialize prior particle cloud at t = 0
	for i := 0; i < n; i++ {
		gWorkspace.logW[i] = initLogW
		switch d.Kind {
		case ModelKitagawa1D:
			gWorkspace.particles[i][0] = math.Sqrt(5.0) * rng.Normal01()
		case ModelBearingsOnly2D:
			gWorkspace.particles[i][0] = -12.0 + 3.0*rng.Normal01()
			gWorkspace.particles[i][1] = 18.0 + 3.0*rng.Normal01()
			gWorkspace.particles[i][2] = 0.4 + 0.25*rng.Normal01()
			gWorkspace.particles[i][3] = 0.2 + 0.25*rng.Normal01()
		case ModelStochVol1D:
			gWorkspace.particles[i][0] = -0.6 + 0.8*rng.Normal01()
		}
	}

	var res SMCResult
	seSum := 0.0
	neffSum := 0.0

	for t := 0; t < d.Steps; t++ {
		if t > 0 {
			for i := 0; i < n; i++ {
				PropagateParticle(d, t, &gWorkspace.particles[i], &rng)
			}
		}

		for i := 0; i < n; i++ {
			gWorkspace.logW[i] += LogLikelihoodParticle(d, t, &gWorkspace.particles[i])
		}

		logInc, neff := NormalizeLogWeights(gWorkspace.logW[:n], gWorkspace.weights[:n], n)
		res.LogMarginalLik += logInc
		neffSum += neff

		// Compute weighted posterior mean
		var mean [maxStateDim]float64
		for i := 0; i < n; i++ {
			wi := gWorkspace.weights[i]
			for j := 0; j < dim; j++ {
				mean[j] += wi * gWorkspace.particles[i][j]
			}
		}
		for j := 0; j < dim; j++ {
			err := mean[j] - d.Truth[t][j]
			seSum += err * err
			res.FinalMean[j] = mean[j]
		}

		// Adaptive systematic resampling when Neff drops below N/2
		if neff < 0.5*float64(n) && t < d.Steps-1 {
			SystematicResample(gWorkspace.weights[:n], n, rng.Uniform01(), gWorkspace.ancestors[:n])
			// Compute empirical std for Liu-West / roughening jitter
			var std [maxStateDim]float64
			for i := 0; i < n; i++ {
				wi := gWorkspace.weights[i]
				for j := 0; j < dim; j++ {
					diff := gWorkspace.particles[i][j] - mean[j]
					std[j] += wi * diff * diff
				}
			}
			jitterScale := 0.12 * math.Pow(float64(n), -1.0/float64(dim+2))
			for j := 0; j < dim; j++ {
				std[j] = math.Sqrt(std[j]) * jitterScale
			}
			for i := 0; i < n; i++ {
				a := gWorkspace.ancestors[i]
				for j := 0; j < dim; j++ {
					gWorkspace.scratch[i][j] = gWorkspace.particles[a][j] + std[j]*rng.Normal01()
				}
				gWorkspace.logW[i] = initLogW
			}
			for i := 0; i < n; i++ {
				gWorkspace.particles[i] = gWorkspace.scratch[i]
			}
			res.ResampleCount++
		}
	}

	res.RMSE = math.Sqrt(seSum / float64(d.Steps*dim))
	res.MeanNeff = neffSum / float64(d.Steps)

	// Sort final x[0] particle coordinates for credible interval diagnostics
	for i := 0; i < n; i++ {
		gWorkspace.sortedX0[i] = gWorkspace.particles[i][0]
	}
	sort.Float64s(gWorkspace.sortedX0[:n])
	res.FinalQ05 = gWorkspace.sortedX0[n*5/100]
	res.FinalQ50 = gWorkspace.sortedX0[n/2]
	res.FinalQ95 = gWorkspace.sortedX0[n*95/100]
	return res
}
