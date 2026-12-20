package main

import (
	"encoding/binary"
	"hash/crc32"
	_ "unsafe"
)

//go:linkname tinygoInit _initialize
func tinygoInit()

var (
	gInitDone bool
	gBoard    HexBoard
)

func fnv1a64(h, v uint64) uint64 {
	h ^= v
	h *= 1099511628211
	return h
}

func sqHex(r, c int) int {
	return r*HexN + c
}

//export benchmark
func benchmark() uint64 {
	if !gInitDone {
		tinygoInit()
		initHexTopology()
		gInitDone = true
	}

	var hash uint64 = 14695981039346656037

	// Suite of 6 deterministic 11x11 Hex midgame positions testing bridges,
	// swap openings, and edge connections.
	type HexCase struct {
		red    [][2]int
		blue   [][2]int
		toMove uint8
		sims   int
		seed   uint64
	}

	cases := [6]HexCase{
		// 1. Center opening + bridge battle
		{
			red:    [][2]int{{5, 5}, {3, 6}, {7, 4}},
			blue:   [][2]int{{5, 4}, {4, 6}, {6, 5}},
			toMove: PlayerRed,
			sims:   420,
			seed:   0x4E48202600000001,
		},
		// 2. Red spanning virtual bridge chain vs Blue intrusion
		{
			red:    [][2]int{{1, 5}, {3, 4}, {5, 3}, {7, 2}},
			blue:   [][2]int{{2, 4}, {4, 4}, {6, 3}, {5, 6}},
			toMove: PlayerRed,
			sims:   420,
			seed:   0x4E48202600000002,
		},
		// 3. Blue diagonal counter-attack with bridge carriers under pressure
		{
			red:    [][2]int{{2, 5}, {4, 5}, {6, 4}, {5, 4}, {8, 3}},
			blue:   [][2]int{{5, 2}, {4, 4}, {3, 6}, {5, 7}, {6, 8}},
			toMove: PlayerBlu,
			sims:   420,
			seed:   0x4E48202600000003,
		},
		// 4. Swap-rule evaluation after single center-adjacent stone
		{
			red:    [][2]int{{5, 5}},
			blue:   [][2]int{{3, 7}},
			toMove: PlayerRed,
			sims:   380,
			seed:   0x4E48202600000004,
		},
		// 5. Dense tactical endgame (20 stones placed)
		{
			red:    [][2]int{{1, 6}, {2, 5}, {3, 5}, {5, 4}, {6, 4}, {7, 3}, {8, 4}, {9, 3}, {4, 7}, {6, 6}},
			blue:   [][2]int{{4, 1}, {4, 2}, {5, 3}, {5, 5}, {6, 5}, {4, 6}, {3, 8}, {5, 8}, {7, 6}, {8, 2}},
			toMove: PlayerRed,
			sims:   450,
			seed:   0x4E48202600000005,
		},
		// 6. Dual-bridge squeeze near bottom-right corner
		{
			red:    [][2]int{{2, 7}, {4, 6}, {6, 5}, {8, 4}, {7, 7}, {9, 6}},
			blue:   [][2]int{{5, 3}, {5, 5}, {6, 6}, {7, 5}, {6, 8}, {8, 7}},
			toMove: PlayerBlu,
			sims:   450,
			seed:   0x4E48202600000006,
		},
	}

	crc := crc32.NewIEEE()
	var pkt [24]byte

	for i := 0; i < len(cases); i++ {
		c := cases[i]
		gBoard.Reset()
		for k := 0; k < len(c.red); k++ {
			gBoard.Play(sqHex(c.red[k][0], c.red[k][1]), PlayerRed)
		}
		for k := 0; k < len(c.blue); k++ {
			gBoard.Play(sqHex(c.blue[k][0], c.blue[k][1]), PlayerBlu)
		}
		if gBoard.Winner() != CellEmpty {
			return 0xDEAD0000 | uint64(i)
		}

		distRed := gBoard.evalShortestBridgeDist(PlayerRed)
		distBlu := gBoard.evalShortestBridgeDist(PlayerBlu)
		res := runMCTS(&gBoard, c.toMove, c.sims, c.seed)
		if res.BestMove < 0 || res.BestMove >= HexCells {
			return 0xDEAD1000 | uint64(i)
		}

		binary.LittleEndian.PutUint32(pkt[0:4], uint32(res.BestMove))
		binary.LittleEndian.PutUint32(pkt[4:8], res.BestVisits)
		binary.LittleEndian.PutUint32(pkt[8:12], res.WinRateMilli)
		binary.LittleEndian.PutUint32(pkt[12:16], uint32(res.TotalNodes))
		binary.LittleEndian.PutUint32(pkt[16:20], res.BridgeSaves)
		binary.LittleEndian.PutUint32(pkt[20:24], uint32((distRed<<16)|distBlu))
		_, _ = crc.Write(pkt[:])

		hash = fnv1a64(hash, uint64(res.BestMove))
		hash = fnv1a64(hash, uint64(res.BestVisits))
		hash = fnv1a64(hash, uint64(res.WinRateMilli))
		hash = fnv1a64(hash, uint64(res.BridgeSaves))
		hash = fnv1a64(hash, uint64(distRed))
		hash = fnv1a64(hash, uint64(distBlu))
	}

	hash = fnv1a64(hash, uint64(crc.Sum32()))
	return hash
}

func main() {}
