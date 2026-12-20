package main

import (
	"bytes"
	"hash/crc32"
	"sort"
	"strconv"
)

type FixFieldSlice []FixField

func (s FixFieldSlice) Len() int { return len(s) }
func (s FixFieldSlice) Less(i, j int) bool {
	if s[i].Tag != s[j].Tag {
		return s[i].Tag < s[j].Tag
	}
	return s[i].ValStart < s[j].ValStart
}
func (s FixFieldSlice) Swap(i, j int) { s[i], s[j] = s[j], s[i] }

type FixEncoderFn func(b *FixBuilder, idx int, delim byte) []byte

var (
	gBuilder FixBuilder
	gParsed  FixMessage
	gSorted  [maxFixFields]FixField
)

func buildNewOrderSingle(b *FixBuilder, idx int, delim byte) []byte {
	b.reset()
	symbols := [6]string{"AAPL", "NVDA", "MSFT", "TSM", "AMZN", "META"}
	sym := symbols[idx%len(symbols)]
	b.addStr(35, "D", delim)
	b.addStr(49, "GLORP_OMS", delim)
	b.addStr(56, "XNAS_CORE", delim)
	b.addInt(34, int64(1000+idx), delim)
	b.addStr(52, "20261218-17:58:00.123", delim)
	b.addInt(11, int64(900000+idx*13), delim)
	b.addStr(55, sym, delim)
	b.addInt(54, int64(1+(idx&1)), delim)
	b.addInt(38, int64(100+(idx%7)*25), delim)
	b.addPriceCents(44, int64(18525+(idx%19)*45), delim)
	b.addStr(40, "2", delim)
	b.addStr(59, "0", delim)
	return b.finalize(delim)
}

func buildMarketDataSnapshot(b *FixBuilder, idx int, delim byte) []byte {
	b.reset()
	b.addStr(35, "W", delim)
	b.addStr(49, "MDF_FEED_A", delim)
	b.addStr(56, "STRAT_ENGINE", delim)
	b.addInt(34, int64(5000+idx), delim)
	b.addStr(52, "20261218-17:58:01.456", delim)
	b.addStr(55, "ESH7", delim)
	levels := 6 + (idx % 5)
	b.addInt(268, int64(levels), delim)
	for lv := 0; lv < levels; lv++ {
		b.addInt(269, int64(lv&1), delim)
		b.addPriceCents(270, int64(598000+(lv*25)+(idx%9)*5), delim)
		b.addInt(271, int64(15+lv*10), delim)
	}
	return b.finalize(delim)
}

func buildExecutionReport(b *FixBuilder, idx int, delim byte) []byte {
	b.reset()
	b.addStr(35, "8", delim)
	b.addStr(49, "XNAS_CORE", delim)
	b.addStr(56, "GLORP_OMS", delim)
	b.addInt(34, int64(8000+idx), delim)
	b.addStr(52, "20261218-17:58:02.789", delim)
	b.addInt(37, int64(770000+idx), delim)
	b.addInt(11, int64(900000+idx*13), delim)
	b.addStr(17, "EX-"+strconv.Itoa(4000+idx), delim)
	b.addStr(150, "F", delim)
	b.addStr(39, "2", delim)
	b.addStr(55, "NVDA", delim)
	b.addInt(54, 1, delim)
	b.addInt(38, int64(250+(idx%5)*50), delim)
	b.addPriceCents(44, int64(14250+idx*10), delim)
	b.addInt(14, int64(250+(idx%5)*50), delim)
	b.addPriceCents(6, int64(14245+idx*10), delim)
	return b.finalize(delim)
}

func fnv64(h, v uint64) uint64 {
	return (h ^ v) * 1099511628211
}

//go:wasmexport benchmark
func benchmark() uint64 {
	var h uint64 = 14695981039346656037
	encoders := [3]FixEncoderFn{
		buildNewOrderSingle,
		buildMarketDataSnapshot,
		buildExecutionReport,
	}

	delims := [2]byte{sohByte, pipeByte}

	for dIdx := 0; dIdx < 2; dIdx++ {
		delim := delims[dIdx]
		for round := 0; round < 36; round++ {
			enc := encoders[round%3]
			wire := enc(&gBuilder, round+dIdx*100, delim)

			err := decodeAndVerifyFix(wire, delim, &gParsed)
			if err != FixOk {
				return 0xDEAD0000 | uint64(err)
			}

			// Canonical tag sort verification using stdlib sort.Sort
			nFields := gParsed.FieldCount
			copy(gSorted[:nFields], gParsed.Fields[:nFields])
			s := gSorted[:nFields]
			sort.Sort(FixFieldSlice(s))

			crc := crc32.ChecksumIEEE(wire)
			h = fnv64(h, uint64(crc))
			h = fnv64(h, uint64(gParsed.BodyLength))
			h = fnv64(h, uint64(gParsed.CheckSum))
			h = fnv64(h, uint64(gParsed.TotalPrice))
			h = fnv64(h, uint64(gParsed.TotalQty))
			h = fnv64(h, uint64(s[nFields-1].Tag))
		}
	}

	// Negative wire corruption tests (checksum mismatch, body length mismatch, bad BeginString)
	validMsg := buildNewOrderSingle(&gBuilder, 7, sohByte)
	var badBuf [512]byte
	n := copy(badBuf[:], validMsg)

	// 1. Corrupt CheckSum digit
	badBuf[n-2] ^= 1
	if decodeAndVerifyFix(badBuf[:n], sohByte, &gParsed) != FixErrBadCheckSum {
		return 0xDEAD0101
	}
	badBuf[n-2] ^= 1

	// 2. Corrupt BodyLength
	idx9 := bytes.Index(badBuf[:n], []byte("\x019="))
	if idx9 < 0 {
		return 0xDEAD0102
	}
	badBuf[idx9+3] = '9'
	if decodeAndVerifyFix(badBuf[:n], sohByte, &gParsed) != FixErrBadBodyLength {
		return 0xDEAD0103
	}

	// 3. Corrupt BeginString
	badBuf[2] = 'X'
	if decodeAndVerifyFix(badBuf[:n], sohByte, &gParsed) != FixErrBadBeginString {
		return 0xDEAD0104
	}

	h = fnv64(h, 0xF1440404)
	return h
}

func main() {}
