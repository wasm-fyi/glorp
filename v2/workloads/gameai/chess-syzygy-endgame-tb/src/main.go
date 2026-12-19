package main

import _ "unsafe"

//go:linkname tinygoInit _initialize
func tinygoInit()

var (
	gInitDone bool
	gTable    CompressedTable
)

func fnv1a64(h, v uint64) uint64 {
	h ^= v
	h *= 1099511628211
	return h
}

func sq(fileChar, rankChar byte) int {
	return int(rankChar-'1')*8 + int(fileChar-'a')
}

//export benchmark
func benchmark() uint64 {
	if !gInitDone {
		tinygoInit()
		initChessTables()
		gInitDone = true
	}

	var hash uint64 = 14695981039346656037

	endgames := [2]int{PieceRook, PieceQueen}
	for _, piece := range endgames {
		stats := buildRetrogradeTable(piece)
		packAndCompressTable(&gTable)

		hash = fnv1a64(hash, uint64(stats.ValidStates))
		hash = fnv1a64(hash, uint64(stats.WhiteWinCount))
		hash = fnv1a64(hash, uint64(stats.BlackLossCount))
		hash = fnv1a64(hash, uint64(stats.DrawCount))
		hash = fnv1a64(hash, uint64(stats.Checkmates))
		hash = fnv1a64(hash, uint64(stats.Stalemates))
		hash = fnv1a64(hash, uint64(stats.MaxDTM))
		hash = fnv1a64(hash, uint64(stats.LongestIdx))
		hash = fnv1a64(hash, uint64(gTable.UnpackedCRC))
		hash = fnv1a64(hash, uint64(gTable.CRC32))
		hash = fnv1a64(hash, uint64(gTable.CompLen))

		symHash := verifySymmetryInvariance(&gTable)
		if (symHash & 0xFFFF0000) == 0xDEAD0000 {
			return symHash
		}
		hash = fnv1a64(hash, symHash)

		// Probe the longest mate position discovered by retrograde BFS plus classic positions.
		_, lwk, lbk, lwp := decodeState(stats.LongestIdx)
		lstm, _, _, _ := decodeState(stats.LongestIdx)
		probes := [5][4]int{
			{lstm, lwk, lbk, lwp},
			{SideWhite, sq('a', '1'), sq('e', '5'), sq('h', '1')},
			{SideWhite, sq('d', '4'), sq('h', '8'), sq('b', '2')},
			{SideBlack, sq('c', '3'), sq('a', '1'), sq('h', '2')},
			{SideWhite, sq('e', '1'), sq('e', '8'), sq('a', '1')},
		}
		for p := 0; p < len(probes); p++ {
			tr := probeOptimalLine(&gTable, piece, probes[p][0], probes[p][1], probes[p][2], probes[p][3])
			if p == 0 && (!tr.ReachedMate || tr.PliesPlayed != int(stats.MaxDTM)) {
				return 0xDEAD2000 | uint64(piece<<8) | uint64(tr.PliesPlayed)
			}
			hash = fnv1a64(hash, uint64(tr.InitialWDL))
			hash = fnv1a64(hash, uint64(tr.InitialDTM))
			hash = fnv1a64(hash, uint64(tr.PliesPlayed))
			if tr.ReachedMate {
				hash = fnv1a64(hash, 1)
			} else {
				hash = fnv1a64(hash, 0)
			}
			hash = fnv1a64(hash, tr.MoveHash)
		}
	}

	return hash
}

func main() {}
