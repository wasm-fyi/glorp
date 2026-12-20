package main

import (
	"bytes"
	"hash/fnv"
)

var (
	gLut      AdapterLUT
	gStats    TrimStats
	gFastqBuf [32768]byte
	gSeqScratch [MaxReadLen]byte
	gQualScratch [MaxReadLen]byte
)

func nextRng(s *uint64) uint32 {
	*s = (*s)*6364136223846793005 + 1442695040888963407
	return uint32((*s) >> 32)
}

func appendU32Ascii(buf []byte, n int, v uint32) int {
	var tmp [12]byte
	k := 0
	if v == 0 {
		tmp[0] = '0'
		k = 1
	} else {
		for v > 0 {
			tmp[k] = byte('0' + (v % 10))
			v /= 10
			k++
		}
	}
	for i := k - 1; i >= 0; i-- {
		buf[n] = tmp[i]
		n++
	}
	return n
}

// synthesizeFastqBatch builds a deterministic 240-read FASTQ buffer exercising
// clean reads, 3' quality dropoffs, adapter read-through, poly-G tails, and poor reads.
func synthesizeFastqBatch(buf []byte) int {
	bases := [4]byte{'A', 'C', 'G', 'T'}
	rng := uint64(0x9E3779B97F4A7C15)
	pos := 0
	const numReads = 120

	for r := 0; r < numReads; r++ {
		// Line 1: @read_<idx>
		pos += copy(buf[pos:], "@read_")
		pos = appendU32Ascii(buf, pos, uint32(r))
		buf[pos] = '\n'
		pos++

		readLen := 100
		mode := r % 5
		for i := 0; i < readLen; i++ {
			gSeqScratch[i] = bases[nextRng(&rng)&3]
			// Default Phred+33 quality between Q30..Q38
			q := 30 + int(nextRng(&rng)%9)
			if i < 2 && mode == 2 {
				q = 8 // low-quality leading bases
			}
			if mode == 1 && i >= 62 {
				// Sharp 3' quality degradation -> triggers 4bp sliding window trim
				q = 6 + int(nextRng(&rng)%8)
			} else if mode == 4 && i >= 12 {
				// Overall low-quality read -> dropped by MINLEN
				q = 9 + int(nextRng(&rng)%7)
			}
			gQualScratch[i] = byte(33 + q)
		}

		if mode == 2 {
			// Inject Illumina TruSeq adapter read-through at position 76
			copy(gSeqScratch[76:], AdapterSeqStr)
		} else if mode == 3 {
			// Inject 14bp NextSeq poly-G tail artifact at 3' end
			for i := 86; i < readLen; i++ {
				gSeqScratch[i] = 'G'
			}
		}

		pos += copy(buf[pos:], gSeqScratch[:readLen])
		buf[pos] = '\n'
		pos++
		buf[pos] = '+'
		pos++
		buf[pos] = '\n'
		pos++
		pos += copy(buf[pos:], gQualScratch[:readLen])
		buf[pos] = '\n'
		pos++
	}
	return pos
}

func verifyKat(lut *AdapterLUT) bool {
	var st TrimStats

	// 1. Adapter trim + surviving read
	seq1 := []byte("ACGTACGTACGTACGTACGTACGTACGTACGTAGATCGGAAGAGCACA")
	qual1 := bytes.Repeat([]byte{'I'}, len(seq1))
	s, e, ok := trimRead(lut, seq1, qual1, &st)
	if !ok || s != 0 || e != 32 || st.AdapterTrimmed != 1 {
		return false
	}

	// 2. Poly-G clipping
	seq2 := []byte("TGCATGCATGCATGCATGCATGCATGCATGGGGGGGGGGG")
	qual2 := bytes.Repeat([]byte{'I'}, len(seq2))
	s, e, ok = trimRead(lut, seq2, qual2, &st)
	if !ok || s != 0 || e != 29 || st.PolyTrimmed != 1 {
		return false
	}

	// 3. Leading + 4bp sliding-window quality cut (Phred '!'=0, 'I'=40)
	seq3 := []byte("AAACGTACGTACGTACGTACGTACGTACGTACGTACGTACGT")
	qual3 := []byte("!!IIIIIIIIIIIIIIIIIIIIIIIIIIIIIIIIIIII!!!!")
	s, e, ok = trimRead(lut, seq3, qual3, &st)
	if !ok || s != 2 || e != 38 {
		return false
	}

	// 4. Too short after trimming -> dropped
	seq4 := []byte("ACGTACGTACGTGGGGGGGGGGGG")
	qual4 := bytes.Repeat([]byte{'I'}, len(seq4))
	_, _, ok = trimRead(lut, seq4, qual4, &st)
	if ok || st.DroppedReads != 1 {
		return false
	}

	return true
}

func hashUint64(h interface{ Write([]byte) (int, error) }, v uint64) {
	var b [8]byte
	for i := 0; i < 8; i++ {
		b[i] = byte(v >> uint(i*8))
	}
	_, _ = h.Write(b[:])
}

//go:wasmexport benchmark
func benchmark() uint64 {
	initAdapterLUT(&gLut)
	if !verifyKat(&gLut) {
		return 0xDEAD0001
	}

	gStats = TrimStats{}
	totalLen := synthesizeFastqBatch(gFastqBuf[:])
	data := gFastqBuf[:totalLen]

	h := fnv.New64a()

	// Process parsed FASTQ batch twice to simulate multi-lane stream throughput
	for pass := 0; pass < 2; pass++ {
		pos := 0
		for pos < len(data) {
			// Line 1: @header
			nl1 := bytes.IndexByte(data[pos:], '\n')
			if nl1 < 0 || data[pos] != '@' {
				return 0xDEAD0002
			}
			pos += nl1 + 1

			// Line 2: sequence
			nl2 := bytes.IndexByte(data[pos:], '\n')
			if nl2 < 0 {
				return 0xDEAD0003
			}
			seq := data[pos : pos+nl2]
			pos += nl2 + 1

			// Line 3: '+'
			nl3 := bytes.IndexByte(data[pos:], '\n')
			if nl3 < 0 || data[pos] != '+' {
				return 0xDEAD0004
			}
			pos += nl3 + 1

			// Line 4: quality
			nl4 := bytes.IndexByte(data[pos:], '\n')
			if nl4 < 0 {
				nl4 = len(data) - pos
			}
			qual := data[pos : pos+nl4]
			pos += nl4 + 1

			gStats.TotalReads++
			gStats.InputBases += uint64(len(seq))

			st, en, kept := trimRead(&gLut, seq, qual, &gStats)
			if kept {
				_, _ = h.Write(seq[st:en])
				_, _ = h.Write(qual[st:en])
				hashUint64(h, uint64(st))
				hashUint64(h, uint64(en))
			}
		}
	}

	hashUint64(h, uint64(gStats.TotalReads))
	hashUint64(h, uint64(gStats.KeptReads))
	hashUint64(h, uint64(gStats.DroppedReads))
	hashUint64(h, uint64(gStats.AdapterTrimmed))
	hashUint64(h, uint64(gStats.PolyTrimmed))
	hashUint64(h, gStats.InputBases)
	hashUint64(h, gStats.OutputBases)
	hashUint64(h, gStats.Q20Bases)
	hashUint64(h, gStats.Q30Bases)

	return h.Sum64()
}

func main() {}
