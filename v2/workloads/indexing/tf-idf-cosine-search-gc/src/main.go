package main

import "math"

var (
	gIdx    TfIdfIndex
	gDocBuf [512]byte
	gQBuf   [256]byte
	gTmp    [128]byte
	gHits   [16]SearchHit
	gRng    uint64
)

func splitmix64(state *uint64) uint64 {
	*state += 0x9e3779b97f4a7c15
	z := *state
	z = (z ^ (z >> 30)) * 0xbf58476d1ce4e5b9
	z = (z ^ (z >> 27)) * 0x94d049bb133111eb
	return z ^ (z >> 31)
}

func fnv1a64(h, v uint64) uint64 {
	h ^= v
	h *= 1099511628211
	return h
}

func strToBuf(s string, dst []byte) int {
	n := len(s)
	if n > len(dst) {
		n = len(dst)
	}
	for i := 0; i < n; i++ {
		dst[i] = s[i]
	}
	return n
}

func verifyKAT() bool {
	gIdx.Reset()
	gIdx.AddDocument(gTmp[:strToBuf("sparse matrix vector cosine search index", gTmp[:])])
	gIdx.AddDocument(gTmp[:strToBuf("binary wavelet tree rank select quantile", gTmp[:])])
	gIdx.AddDocument(gTmp[:strToBuf("suffix array induced sorting longest common prefix", gTmp[:])])
	gIdx.AddDocument(gTmp[:strToBuf("sparse vector cosine similarity ranking matrix", gTmp[:])])
	gIdx.AddDocument(gTmp[:strToBuf("raft consensus leader election quorum log", gTmp[:])])
	gIdx.Finalize()

	qn := strToBuf("sparse matrix vector cosine search index", gTmp[:])
	n := gIdx.Search(gTmp[:qn], 5, &gHits)
	if n < 2 || gHits[0].DocID != 0 || math.Abs(gHits[0].Score-1.0) > 1e-9 {
		return false
	}

	qn = strToBuf("sparse cosine matrix ranking", gTmp[:])
	n = gIdx.Search(gTmp[:qn], 5, &gHits)
	if n < 2 || gHits[0].DocID != 3 {
		return false
	}
	for i := 0; i < n; i++ {
		csrScore := gIdx.ScoreDocCSR(gHits[i].DocID, gTmp[:qn])
		if math.Abs(csrScore-gHits[i].Score) > 1e-12 {
			return false
		}
	}

	qn = strToBuf("nonexistent token alpha", gTmp[:])
	if gIdx.Search(gTmp[:qn], 5, &gHits) != 0 {
		return false
	}
	return true
}

//go:wasmexport benchmark
func benchmark() uint64 {
	if !verifyKAT() {
		return 0xDEAD0001
	}

	gIdx.Reset()
	gRng = 0x202612187F1DF004

	for d := 0; d < 220; d++ {
		dLen := generateCorpusDoc(d, &gRng, &gDocBuf)
		if gIdx.AddDocument(gDocBuf[:dLen]) < 0 {
			return 0xDEAD0002
		}
	}
	gIdx.Finalize()

	var acc uint64 = 14695981039346656037
	acc = fnv1a64(acc, uint64(gIdx.numDocs))
	acc = fnv1a64(acc, uint64(gIdx.vocab.numTerms))
	acc = fnv1a64(acc, uint64(gIdx.numNNZ))

	for q := 0; q < 160; q++ {
		qLen := generateQuery(q, &gRng, &gQBuf)
		n := gIdx.Search(gQBuf[:qLen], 10, &gHits)
		acc = fnv1a64(acc, uint64(n))
		for i := 0; i < n; i++ {
			qScore := uint64(math.Round(gHits[i].Score * 1e9))
			acc = fnv1a64(acc, (uint64(uint32(gHits[i].DocID))<<32)^qScore)
		}
	}

	return acc
}

func main() {}
