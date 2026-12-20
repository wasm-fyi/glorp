package main

import (
	"encoding/binary"
	"hash"
	"hash/fnv"
)

var gTM MultiTapeTM

func writeBinaryLSB(t *SparseTape, val uint64, width int) {
	t.Write(-1, '^')
	for i := 0; i < width; i++ {
		if ((val >> uint(i)) & 1) == 1 {
			t.Write(int32(i), '1')
		} else {
			t.Write(int32(i), '0')
		}
	}
}

func readBinaryLSB(t *SparseTape) uint64 {
	var out uint64
	var bit uint
	for pos := int32(0); pos < 64; pos++ {
		ch := t.Read(pos)
		if ch == '_' {
			break
		}
		if ch == '1' {
			out |= uint64(1) << bit
		}
		bit++
	}
	return out
}

func hashU64(h hash.Hash64, v uint64) {
	var buf [8]byte
	binary.LittleEndian.PutUint64(buf[:], v)
	_, _ = h.Write(buf[:])
}

//go:export benchmark
func benchmark() uint64 {
	h := fnv.New64a()

	// 1. 3-Tape Binary Multiplication tests
	buildBinaryMultiplier(&gTM)
	hashU64(h, uint64(gTM.ruleCount))

	type mulCase struct {
		a, b   uint64
		wa, wb int
	}
	mulCases := []mulCase{
		{13, 11, 4, 4},
		{29, 43, 5, 6},
		{197, 89, 8, 7},
		{423, 317, 9, 9},
		{1021, 509, 10, 9},
		{2741, 1619, 12, 11},
	}

	for _, tc := range mulCases {
		gTM.ResetRun(mulScanB, 500000)
		writeBinaryLSB(&gTM.tapes[0], tc.a, tc.wa)
		writeBinaryLSB(&gTM.tapes[1], tc.b, tc.wb)
		gTM.tapes[2].Write(-1, '^')

		st := gTM.Run()
		if st != StatusAccept {
			return 0xDEAD0001
		}
		got := readBinaryLSB(&gTM.tapes[2])
		if got != tc.a*tc.b {
			return 0xDEAD0002
		}
		hashU64(h, got)
		hashU64(h, gTM.steps)
		hashU64(h, uint64(gTM.tapes[0].numChunks+gTM.tapes[1].numChunks+gTM.tapes[2].numChunks))
	}

	// Step-limit accounting test on large multiplication with intentionally small budget
	gTM.ResetRun(mulScanB, 42)
	writeBinaryLSB(&gTM.tapes[0], 2741, 12)
	writeBinaryLSB(&gTM.tapes[1], 1619, 11)
	gTM.tapes[2].Write(-1, '^')
	if gTM.Run() != StatusStepLimit || gTM.steps != 42 {
		return 0xDEAD0003
	}
	hashU64(h, gTM.steps)

	// 2. 3-Tape Palindrome Verification tests
	buildPalindromeVerifier(&gTM)
	hashU64(h, uint64(gTM.ruleCount))

	type palCase struct {
		word   string
		accept bool
	}
	palCases := []palCase{
		{"", true},
		{"a", true},
		{"abba", true},
		{"0110110", true},
		{"ab010ba", true},
		{"01011010", true},
		{"ab0110baab0110ba", true},
		{"ab0101ab", false},
		{"0110100", false},
		{"aaabaa", false},
		{"10101010010101011", false},
	}

	for _, tc := range palCases {
		gTM.ResetRun(palCopy, 50000)
		gTM.tapes[0].Write(-1, '^')
		gTM.tapes[1].Write(-1, '^')
		gTM.tapes[0].WriteString(0, tc.word)

		st := gTM.Run()
		expected := StatusReject
		if tc.accept {
			expected = StatusAccept
		}
		if st != expected {
			return 0xDEAD0004
		}
		hashU64(h, uint64(st))
		hashU64(h, gTM.steps)
		hashU64(h, uint64(gTM.heads[2]))
	}

	return h.Sum64()
}

func main() {}
