package main

import "math"

const (
	MaxDocs = 256
	MaxNNZ  = 16384
)

type SearchHit struct {
	DocID int32
	Score float64
}

func hitLess(a, b SearchHit) bool {
	if a.Score != b.Score {
		return a.Score > b.Score
	}
	return a.DocID < b.DocID
}

func sortHits(hits []SearchHit) {
	n := len(hits)
	if n <= 1 {
		return
	}
	// Shell sort (in-place, zero heap allocation)
	for gap := n / 2; gap > 0; gap /= 2 {
		for i := gap; i < n; i++ {
			tmp := hits[i]
			j := i
			for j >= gap && hitLess(tmp, hits[j-gap]) {
				hits[j] = hits[j-gap]
				j -= gap
			}
			hits[j] = tmp
		}
	}
}

type TfIdfIndex struct {
	vocab   VocabTable
	numDocs int32
	numNNZ  int32

	// CSR document-term matrix
	rowPtr [MaxDocs + 1]int32
	colIdx [MaxNNZ]int32
	rawTF  [MaxNNZ]uint32
	values [MaxNNZ]float64

	// Inverted posting list (CSC transpose)
	postPtr    [MaxTerms + 1]int32
	postCursor [MaxTerms]int32
	postDoc    [MaxNNZ]int32
	postWeight [MaxNNZ]float64

	// Reusable query accumulator workspace
	scores      [MaxDocs]float64
	touchedDocs [MaxDocs]int32
	seenStamp   [MaxDocs]uint32
	queryGen    uint32
	hitsBuf     [MaxDocs]SearchHit
	tokScratch  [128]DocTermTF
	qWeights    [128]float64
}

func (idx *TfIdfIndex) Reset() {
	idx.vocab.Reset()
	idx.numDocs = 0
	idx.numNNZ = 0
	idx.rowPtr[0] = 0
	idx.queryGen = 1
	for i := 0; i < MaxDocs; i++ {
		idx.seenStamp[i] = 0
		idx.scores[i] = 0
	}
}

func (idx *TfIdfIndex) AddDocument(text []byte) int32 {
	if idx.numDocs >= MaxDocs {
		return -1
	}
	docID := idx.numDocs
	cnt := tokenizeCount(text, &idx.vocab, true, &idx.tokScratch)

	// Sort doc terms by TermID for canonical CSR column ordering
	for i := 1; i < cnt; i++ {
		cur := idx.tokScratch[i]
		j := i
		for j > 0 && idx.tokScratch[j-1].TermID > cur.TermID {
			idx.tokScratch[j] = idx.tokScratch[j-1]
			j--
		}
		idx.tokScratch[j] = cur
	}

	start := idx.numNNZ
	idx.rowPtr[docID] = start
	for i := 0; i < cnt; i++ {
		if idx.numNNZ >= MaxNNZ {
			break
		}
		tid := idx.tokScratch[i].TermID
		idx.colIdx[idx.numNNZ] = tid
		idx.rawTF[idx.numNNZ] = idx.tokScratch[i].TF
		idx.numNNZ++
		idx.vocab.SlotOf(tid).df++
	}
	idx.numDocs++
	idx.rowPtr[idx.numDocs] = idx.numNNZ
	return docID
}

func (idx *TfIdfIndex) Finalize() {
	nDocs := float64(idx.numDocs)
	nTerms := idx.vocab.numTerms

	// 1. Compute smoothed IDF for every term
	for t := int32(0); t < nTerms; t++ {
		sl := idx.vocab.SlotOf(t)
		sl.idf = math.Log((nDocs+1.0)/float64(sl.df+1)) + 1.0
		idx.postPtr[t] = 0
	}
	idx.postPtr[nTerms] = 0

	// 2. Compute sublinear TF-IDF weights and L2-normalize each CSR document row
	for d := int32(0); d < idx.numDocs; d++ {
		s := idx.rowPtr[d]
		e := idx.rowPtr[d+1]
		normSq := 0.0
		for p := s; p < e; p++ {
			tid := idx.colIdx[p]
			tf := float64(idx.rawTF[p])
			w := (1.0 + math.Log(tf)) * idx.vocab.SlotOf(tid).idf
			idx.values[p] = w
			normSq += w * w
			idx.postPtr[tid+1]++
		}
		if normSq > 0 {
			invNorm := 1.0 / math.Sqrt(normSq)
			for p := s; p < e; p++ {
				idx.values[p] *= invNorm
			}
		}
	}

	// 3. Prefix sum for inverted posting offsets and scatter CSC entries
	for t := int32(0); t < nTerms; t++ {
		idx.postPtr[t+1] += idx.postPtr[t]
		idx.postCursor[t] = idx.postPtr[t]
	}
	for d := int32(0); d < idx.numDocs; d++ {
		s := idx.rowPtr[d]
		e := idx.rowPtr[d+1]
		for p := s; p < e; p++ {
			tid := idx.colIdx[p]
			pos := idx.postCursor[tid]
			idx.postCursor[tid] = pos + 1
			idx.postDoc[pos] = d
			idx.postWeight[pos] = idx.values[p]
		}
	}
}

func (idx *TfIdfIndex) buildQueryVec(query []byte) int {
	cnt := tokenizeCount(query, &idx.vocab, false, &idx.tokScratch)
	normSq := 0.0
	for i := 0; i < cnt; i++ {
		tid := idx.tokScratch[i].TermID
		tf := float64(idx.tokScratch[i].TF)
		w := (1.0 + math.Log(tf)) * idx.vocab.SlotOf(tid).idf
		idx.qWeights[i] = w
		normSq += w * w
	}
	if normSq > 0 {
		invNorm := 1.0 / math.Sqrt(normSq)
		for i := 0; i < cnt; i++ {
			idx.qWeights[i] *= invNorm
		}
	}
	return cnt
}

func (idx *TfIdfIndex) Search(query []byte, topK int, out *[16]SearchHit) int {
	cnt := idx.buildQueryVec(query)
	if cnt == 0 {
		return 0
	}

	idx.queryGen++
	gen := idx.queryGen
	touched := 0

	for i := 0; i < cnt; i++ {
		tid := idx.tokScratch[i].TermID
		qw := idx.qWeights[i]
		pStart := idx.postPtr[tid]
		pEnd := idx.postPtr[tid+1]
		for p := pStart; p < pEnd; p++ {
			d := idx.postDoc[p]
			if idx.seenStamp[d] != gen {
				idx.seenStamp[d] = gen
				idx.scores[d] = qw * idx.postWeight[p]
				idx.touchedDocs[touched] = d
				touched++
			} else {
				idx.scores[d] += qw * idx.postWeight[p]
			}
		}
	}

	if touched == 0 {
		return 0
	}
	for i := 0; i < touched; i++ {
		d := idx.touchedDocs[i]
		idx.hitsBuf[i] = SearchHit{DocID: d, Score: idx.scores[d]}
	}

	sortHits(idx.hitsBuf[:touched])
	n := touched
	if topK < n {
		n = topK
	}
	if n > len(out) {
		n = len(out)
	}
	for i := 0; i < n; i++ {
		out[i] = idx.hitsBuf[i]
	}
	return n
}

func (idx *TfIdfIndex) ScoreDocCSR(docID int32, query []byte) float64 {
	cnt := idx.buildQueryVec(query)
	if cnt == 0 || docID < 0 || docID >= idx.numDocs {
		return 0.0
	}
	s := idx.rowPtr[docID]
	e := idx.rowPtr[docID+1]
	dot := 0.0
	for i := 0; i < cnt; i++ {
		tid := idx.tokScratch[i].TermID
		for p := s; p < e; p++ {
			if idx.colIdx[p] == tid {
				dot += idx.qWeights[i] * idx.values[p]
				break
			}
		}
	}
	return dot
}
