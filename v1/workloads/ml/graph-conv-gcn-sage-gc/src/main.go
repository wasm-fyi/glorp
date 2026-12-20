package main

import (
	"encoding/binary"
	"math"
)

var (
	gTrainDS GraphDataset
	gIndDS   GraphDataset
	gGCN     GCNModel
	gSAGE    GraphSAGEModel
)

func fnv64U64(h uint64, v uint64) uint64 {
	var buf [8]byte
	binary.LittleEndian.PutUint64(buf[:], v)
	for i := 0; i < 8; i++ {
		h ^= uint64(buf[i])
		h *= 1099511628211
	}
	return h
}

func fnv64F64Quant(h uint64, v float64, scale float64) uint64 {
	if v > 1e9 {
		v = 1e9
	} else if v < -1e9 {
		v = -1e9
	}
	q := int64(math.Round(v * scale))
	return fnv64U64(h, uint64(q))
}

//go:wasmexport benchmark
func benchmark() uint64 {
	// 1. Transductive SBM graph (180 nodes: 72 labeled train, 108 unlabeled test)
	BuildSBMGraph(&gTrainDS, 180, 72, 0x6C4F_5A6E_0001_0001)
	if !gTrainDS.Graph.VerifySymmetricNorm() {
		return 0xDEAD0001
	}

	gGCN.InitWeights(0x6C4F_5A6E_0002_0002)
	h := uint64(14695981039346656037)

	var firstLoss, lastLoss float64
	for epoch := 0; epoch < 40; epoch++ {
		loss := gGCN.TrainStep(&gTrainDS.Graph, &gTrainDS.Features, gTrainDS.Labels[:], gTrainDS.TrainMask[:], 0.16, 1e-3)
		if epoch == 0 {
			firstLoss = loss
		}
		lastLoss = loss
		if (epoch % 8) == 7 {
			h = fnv64F64Quant(h, loss, 10000.0)
		}
	}
	if !(lastLoss < firstLoss*0.55) {
		return 0xDEAD0002
	}

	gGCN.Forward(&gTrainDS.Graph, &gTrainDS.Features)
	gcnTestAcc := gGCN.EvalAccuracy(&gTrainDS.Graph, gTrainDS.Labels[:], gTrainDS.TestMask[:])
	if gcnTestAcc < 0.85 {
		return 0xDEAD0003
	}
	h = fnv64F64Quant(h, gcnTestAcc, 10000.0)

	for u := 0; u < 180; u += 4 {
		lOff := u * NumClasses
		for c := 0; c < NumClasses; c++ {
			h = fnv64F64Quant(h, gGCN.Logits[lOff+c], 10000.0)
		}
	}

	// 2. Inductive unseen subgraph (220 nodes) evaluated via 2-hop GraphSAGE mean pooling
	BuildSBMGraph(&gIndDS, 220, 0, 0x6C4F_5A6E_0003_0003)
	if !gIndDS.Graph.VerifySymmetricNorm() {
		return 0xDEAD0004
	}
	gSAGE.InitFromGCN(&gGCN, 0x6C4F_5A6E_0004_0004)
	if !gSAGE.ForwardInductive(&gIndDS.Graph, &gIndDS.Features, 10) {
		return 0xDEAD0005
	}

	sageCorrect := 0
	for u := 0; u < 220; u++ {
		lOff := u * NumClasses
		bestC := 0
		bestV := gSAGE.Logits[lOff]
		for c := 1; c < NumClasses; c++ {
			if gSAGE.Logits[lOff+c] > bestV {
				bestV = gSAGE.Logits[lOff+c]
				bestC = c
			}
		}
		if int32(bestC) == gIndDS.Labels[u] {
			sageCorrect++
		}
		if (u % 5) == 0 {
			for c := 0; c < NumClasses; c++ {
				h = fnv64F64Quant(h, gSAGE.Logits[lOff+c], 10000.0)
			}
		}
	}
	sageAcc := float64(sageCorrect) / 220.0
	if sageAcc < 0.85 {
		return 0xDEAD0006
	}
	h = fnv64F64Quant(h, sageAcc, 10000.0)

	return h
}

func main() {}
