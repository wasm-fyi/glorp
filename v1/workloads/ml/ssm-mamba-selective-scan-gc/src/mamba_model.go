package main

import "math"

type MambaModel struct {
	Embed     [VocabSize * DModel]float64
	Layers    [NumLayers]MambaBlockWeights
	FinalNorm [DModel]float64
	LMHead    [VocabSize * DModel]float64
}

type Rng64 struct {
	state uint64
}

func (r *Rng64) Next() uint64 {
	r.state += 0x9e3779b97f4a7c15
	z := r.state
	z = (z ^ (z >> 30)) * 0xbf58476d1ce4e5b9
	z = (z ^ (z >> 27)) * 0x94d049bb133111eb
	return z ^ (z >> 31)
}

func (r *Rng64) UniformSigned(scale float64) float64 {
	u := float64(r.Next()&0xFFFFFF) / 16777216.0
	return (u - 0.5) * 2.0 * scale
}

func initMambaModel(m *MambaModel, seed uint64) {
	rng := Rng64{state: seed}

	for i := range m.Embed {
		m.Embed[i] = rng.UniformSigned(0.35)
	}
	for i := range m.FinalNorm {
		m.FinalNorm[i] = 1.0 + rng.UniformSigned(0.05)
	}
	for i := range m.LMHead {
		m.LMHead[i] = rng.UniformSigned(0.18)
	}

	for l := 0; l < NumLayers; l++ {
		w := &m.Layers[l]
		for i := range w.NormWeight {
			w.NormWeight[i] = 1.0 + rng.UniformSigned(0.05)
		}
		for i := range w.InProjW {
			w.InProjW[i] = rng.UniformSigned(0.14)
		}
		for i := range w.ConvW {
			w.ConvW[i] = rng.UniformSigned(0.25)
		}
		for i := range w.ConvBias {
			w.ConvBias[i] = rng.UniformSigned(0.05)
		}
		for i := range w.XProjW {
			w.XProjW[i] = rng.UniformSigned(0.14)
		}
		for i := range w.DtProjW {
			w.DtProjW[i] = rng.UniformSigned(0.20)
		}
		for i := range w.DtProjBias {
			w.DtProjBias[i] = -1.2 + rng.UniformSigned(0.4)
		}
		// S4D/Mamba diagonal initialization: A_n = -(n + 1) => A_log = log(n + 1)
		for d := 0; d < DInner; d++ {
			for n := 0; n < DState; n++ {
				w.ALog[d*DState+n] = math.Log(float64(n+1)) + rng.UniformSigned(0.05)
			}
		}
		for i := range w.DSkip {
			w.DSkip[i] = 1.0 + rng.UniformSigned(0.1)
		}
		for i := range w.OutProjW {
			w.OutProjW[i] = rng.UniformSigned(0.12)
		}
	}
}
