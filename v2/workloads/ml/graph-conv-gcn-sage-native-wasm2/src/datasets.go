package main

import "math"

func splitmix64(state *uint64) uint64 {
	*state += 0x9e3779b97f4a7c15
	z := *state
	z = (z ^ (z >> 30)) * 0xbf58476d1ce4e5b9
	z = (z ^ (z >> 27)) * 0x94d049bb133111eb
	return z ^ (z >> 31)
}

func nextUniform(state *uint64) float64 {
	u := splitmix64(state) >> 11
	return (float64(u) + 0.5) * (1.0 / 9007199254740992.0)
}

func nextNormal(state *uint64) float64 {
	u1 := nextUniform(state)
	if u1 < 1e-12 {
		u1 = 1e-12
	}
	u2 := nextUniform(state)
	return math.Sqrt(-2.0*math.Log(u1)) * math.Cos(2.0*math.Pi*u2)
}

type GraphDataset struct {
	Graph     CSRGraph
	Features  [MaxNodes * FeatDim]float64
	Labels    [MaxNodes]int32
	TrainMask [MaxNodes]bool
	TestMask  [MaxNodes]bool
	EdgeBuf   [MaxEdges]EdgePair
}

func BuildSBMGraph(ds *GraphDataset, numNodes int, numTrain int, seed uint64) {
	rng := seed

	for u := 0; u < numNodes; u++ {
		cls := int32(u % NumClasses)
		ds.Labels[u] = cls
		ds.TrainMask[u] = u < numTrain
		ds.TestMask[u] = u >= numTrain

		off := u * FeatDim
		for f := 0; f < FeatDim; f++ {
			mu := 0.0
			if (f % NumClasses) == int(cls) {
				mu = 1.15
			}
			ds.Features[off+f] = mu + 0.65*nextNormal(&rng)
		}
	}

	edgeCnt := 0
	for u := 0; u < numNodes; u++ {
		for v := u + 1; v < numNodes; v++ {
			p := 0.025
			if ds.Labels[u] == ds.Labels[v] {
				p = 0.24
			}
			if nextUniform(&rng) < p && edgeCnt+2 <= MaxEdges {
				ds.EdgeBuf[edgeCnt] = EdgePair{U: int32(u), V: int32(v)}
				edgeCnt++
				ds.EdgeBuf[edgeCnt] = EdgePair{U: int32(v), V: int32(u)}
				edgeCnt++
			}
		}
	}

	ds.Graph.BuildFromEdges(numNodes, ds.EdgeBuf[:edgeCnt])
}
