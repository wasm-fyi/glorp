package main

import "math"

var (
	gModel     MambaModel
	gWorkspace S6Workspace
	gHidden    [SeqLen * DModel]float64
	gNormFinal [SeqLen * DModel]float64
	gLogits    [SeqLen * VocabSize]float64
	gProbs     [VocabSize]float64
)

func verifyZohTaylorContinuity() bool {
	// Compare 4-term Taylor formula vs Expm1(x)/x at x = -1.05e-4
	x := -1.05e-4
	taylor := 1.0 + x*(0.5+x*(1.0/6.0+x*(1.0/24.0)))
	exact := zohBeta(x)
	if math.Abs(taylor-exact) > 1e-11 {
		return false
	}
	if math.Abs(zohBeta(0.0)-1.0) > 1e-12 {
		return false
	}
	return true
}

//go:wasmexport benchmark
func benchmark() uint64 {
	if !verifyZohTaylorContinuity() {
		return 0xDEAD0001
	}

	initMambaModel(&gModel, 0x4D616D6261533631)

	// Synthesize deterministic token prompt of length SeqLen
	for t := 0; t < SeqLen; t++ {
		tok := (t*13 + 7) % VocabSize
		src := tok * DModel
		dst := t * DModel
		for d := 0; d < DModel; d++ {
			gHidden[dst+d] = gModel.Embed[src+d]
		}
	}

	// Execute 4-layer Mamba S6 stack; verify sequential vs parallel associative scan on layers 0 & 3
	for l := 0; l < NumLayers; l++ {
		checkPar := (l == 0 || l == NumLayers-1)
		if !runMambaBlock(gHidden[:], &gModel.Layers[l], &gWorkspace, checkPar) {
			return 0xDEAD0002
		}
	}

	// Final RMSNorm + LM Head logits projection
	rmsNormSeq(gHidden[:], gModel.FinalNorm[:], gNormFinal[:], SeqLen, DModel, 1e-5)
	linearProjSeq(gNormFinal[:], gModel.LMHead[:], nil, gLogits[:], SeqLen, DModel, VocabSize)

	// Softmax over last token logits
	lastOff := (SeqLen - 1) * VocabSize
	softmaxLast(gLogits[lastOff:lastOff+VocabSize], gProbs[:], VocabSize)

	var pSum float64
	for i := 0; i < VocabSize; i++ {
		pSum += gProbs[i]
	}
	if math.Abs(pSum-1.0) > 1e-6 {
		return 0xDEAD0003
	}

	var scratch [8]byte
	var h uint64 = 14695981039346656037
	for t := 0; t < SeqLen; t++ {
		for d := 0; d < 8; d++ {
			h = fnv1a64Float64(h, gHidden[t*DModel+d], &scratch)
		}
	}
	for i := 0; i < VocabSize; i++ {
		h = fnv1a64Float64(h, gLogits[lastOff+i], &scratch)
		h = fnv1a64Float64(h, gProbs[i], &scratch)
	}
	return h
}

func main() {}
