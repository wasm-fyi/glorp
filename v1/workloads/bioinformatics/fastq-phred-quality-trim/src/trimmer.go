package main

import (
	"bytes"
)

const (
	MaxReadLen    = 160
	AdapterSeqStr = "AGATCGGAAGAGCACA"
	WindowSize    = 4
	WindowMinQual = 20 // mean Phred >= 20 -> rolling sum >= 80
	LeadMinQual   = 15
	TrailMinQual  = 15
	MinKeepLen    = 25
)

type AdapterLUT struct {
	adapter [16]byte
	seed4   [256]int8 // 4-mer prefix hash -> position in adapter (-1 if absent)
}

type TrimStats struct {
	TotalReads     uint32
	KeptReads      uint32
	DroppedReads   uint32
	AdapterTrimmed uint32
	PolyTrimmed    uint32
	InputBases     uint64
	OutputBases    uint64
	Q20Bases       uint64
	Q30Bases       uint64
}

func baseCode(b byte) int {
	switch b {
	case 'A':
		return 0
	case 'C':
		return 1
	case 'G':
		return 2
	case 'T':
		return 3
	default:
		return -1
	}
}

func initAdapterLUT(lut *AdapterLUT) {
	for i := 0; i < 256; i++ {
		lut.seed4[i] = -1
	}
	for i := 0; i < len(AdapterSeqStr); i++ {
		lut.adapter[i] = AdapterSeqStr[i]
	}
	for p := 0; p <= len(AdapterSeqStr)-4; p++ {
		c0 := baseCode(lut.adapter[p])
		c1 := baseCode(lut.adapter[p+1])
		c2 := baseCode(lut.adapter[p+2])
		c3 := baseCode(lut.adapter[p+3])
		if c0 >= 0 && c1 >= 0 && c2 >= 0 && c3 >= 0 {
			code := (c0 << 6) | (c1 << 4) | (c2 << 2) | c3
			if lut.seed4[code] < 0 {
				lut.seed4[code] = int8(p)
			}
		}
	}
}

// findAdapterStart searches for 3' read-through into the Illumina adapter prefix
// using the 4-mer seed LUT plus direct suffix overlap alignment.
func findAdapterStart(lut *AdapterLUT, seq []byte) int {
	n := len(seq)
	if n < 4 {
		return n
	}

	// Fast 4-mer seed lookup for full internal adapter hits (>= 6bp overlap)
	for i := 0; i <= n-6; i++ {
		c0 := baseCode(seq[i])
		c1 := baseCode(seq[i+1])
		c2 := baseCode(seq[i+2])
		c3 := baseCode(seq[i+3])
		if c0 < 0 || c1 < 0 || c2 < 0 || c3 < 0 {
			continue
		}
		seedPos := lut.seed4[(c0<<6)|(c1<<4)|(c2<<2)|c3]
		if seedPos == 0 {
			overlap := n - i
			if overlap > len(lut.adapter) {
				overlap = len(lut.adapter)
			}
			mm := 0
			for k := 0; k < overlap; k++ {
				if seq[i+k] != lut.adapter[k] {
					mm++
					if mm > 1 {
						break
					}
				}
			}
			if mm <= 1 && overlap >= 6 {
				return i
			}
		}
	}

	// Exact suffix-prefix overlap at 3' tail (4..5bp adapter stub)
	for ov := 5; ov >= 4; ov-- {
		if n >= ov && bytes.Equal(seq[n-ov:], lut.adapter[:ov]) {
			return n - ov
		}
	}
	return n
}

func trimPolyTail(seq []byte) (int, bool) {
	n := len(seq)
	if n < 6 {
		return n, false
	}
	// Poly-G tail (NextSeq/NovaSeq two-color dark cycles) or Poly-A tail
	for _, target := range [2]byte{'G', 'A'} {
		i := n
		for i > 0 && seq[i-1] == target {
			i--
		}
		if n-i >= 6 {
			return i, true
		}
	}
	return n, false
}

// trimRead applies 3' adapter clipping, poly-tail trimming, LEADING, TRAILING,
// and Trimmomatic-style 4bp SLIDINGWINDOW:4:20 on Phred+33 qualities.
func trimRead(lut *AdapterLUT, seq, qual []byte, stats *TrimStats) (int, int, bool) {
	n := len(seq)
	if n == 0 || len(qual) != n {
		return 0, 0, false
	}

	end := findAdapterStart(lut, seq)
	if end < n {
		stats.AdapterTrimmed++
	}

	polyEnd, didPoly := trimPolyTail(seq[:end])
	if didPoly {
		end = polyEnd
		stats.PolyTrimmed++
	}

	start := 0
	for start < end && int(qual[start])-33 < LeadMinQual {
		start++
	}
	for end > start && int(qual[end-1])-33 < TrailMinQual {
		end--
	}

	if end-start >= WindowSize {
		// Rolling 4bp Phred+33 sum
		winSum := 0
		for k := 0; k < WindowSize; k++ {
			winSum += int(qual[start+k]) - 33
		}
		thresh := WindowSize * WindowMinQual
		if winSum < thresh {
			end = start
		} else {
			cutEnd := end
			for pos := start + WindowSize; pos < end; pos++ {
				winSum += int(qual[pos]) - 33
				winSum -= int(qual[pos-WindowSize]) - 33
				if winSum < thresh {
					// Cut at start of failing window, then trim trailing bases < WindowMinQual
					cutEnd = pos - WindowSize + 1
					for cutEnd > start && int(qual[cutEnd-1])-33 < WindowMinQual {
						cutEnd--
					}
					break
				}
			}
			end = cutEnd
		}
	}

	if end-start < MinKeepLen {
		stats.DroppedReads++
		return 0, 0, false
	}

	stats.KeptReads++
	kept := end - start
	stats.OutputBases += uint64(kept)
	for i := start; i < end; i++ {
		q := int(qual[i]) - 33
		if q >= 20 {
			stats.Q20Bases++
			if q >= 30 {
				stats.Q30Bases++
			}
		}
	}
	return start, end, true
}
