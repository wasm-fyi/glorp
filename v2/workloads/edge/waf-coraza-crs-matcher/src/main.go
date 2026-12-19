package main

import (
	"encoding/binary"
	"hash/crc32"
	"hash/fnv"
	"html"
	_ "unsafe"
)

//go:linkname tinygoInit _initialize
func tinygoInit()

var (
	gInitialized bool
	gEngine      WAFEngine
	gCorpus      []HTTPTransaction
	gScratchBuf  [128]byte
)

func ensureInit() {
	if gInitialized {
		return
	}
	tinygoInit()
	gEngine.Rules = compileCRSRuleSet()
	gCorpus = buildCorpus()
	gInitialized = true
}

//export benchmark
func benchmark() uint64 {
	ensureInit()
	// Reset scratch generation so every invocation starts in identical state
	gEngine.RxScratch.gen = 0
	for i := range gEngine.RxScratch.mark {
		gEngine.RxScratch.mark[i] = 0
	}

	h := fnv.New64a()
	var totalBlocked uint32
	var totalInboundScore int64
	var totalOutboundScore int64
	var totalOpEvals uint64
	var totalTransformOps uint64
	var crcAcc uint32

	// Cross-check Go stdlib html.UnescapeString consistency on an encoded XSS sample
	unesc := html.UnescapeString("&lt;svg onload=&quot;alert(1)&quot;&gt;")
	crcAcc ^= crc32.ChecksumIEEE([]byte(unesc))

	// Evaluate the full 128-transaction corpus across Paranoia Levels 1..4
	paranoiaLevels := [4]uint8{1, 2, 3, 4}
	for _, pl := range paranoiaLevels {
		for i := range gCorpus {
			audit := gEngine.ProcessTransaction(&gCorpus[i], pl)

			if audit.BlockedPhase != 0 {
				totalBlocked++
			}
			totalInboundScore += int64(audit.InboundScore)
			totalOutboundScore += int64(audit.OutboundScore)
			totalOpEvals += uint64(audit.OperatorEvals)
			totalTransformOps += uint64(audit.TransformOps)

			// Fold structured per-transaction verdict into FNV-1a & CRC-32
			binary.LittleEndian.PutUint32(gScratchBuf[0:4], uint32(audit.InboundScore))
			binary.LittleEndian.PutUint32(gScratchBuf[4:8], uint32(audit.OutboundScore))
			binary.LittleEndian.PutUint16(gScratchBuf[8:10], audit.TagMask)
			gScratchBuf[10] = audit.BlockedPhase
			gScratchBuf[11] = pl
			binary.LittleEndian.PutUint64(gScratchBuf[12:20], audit.MatchOffsetsSum)
			off := 20
			for m := 0; m < audit.MatchedCount && off+4 <= len(gScratchBuf); m++ {
				binary.LittleEndian.PutUint32(gScratchBuf[off:off+4], uint32(audit.MatchedRules[m]))
				off += 4
			}
			h.Write(gScratchBuf[:off])
			crcAcc = crc32.Update(crcAcc, crc32.IEEETable, gScratchBuf[:off])
		}
	}

	// Fold global aggregates
	binary.LittleEndian.PutUint32(gScratchBuf[0:4], totalBlocked)
	binary.LittleEndian.PutUint32(gScratchBuf[4:8], crcAcc)
	binary.LittleEndian.PutUint64(gScratchBuf[8:16], uint64(totalInboundScore))
	binary.LittleEndian.PutUint64(gScratchBuf[16:24], uint64(totalOutboundScore))
	binary.LittleEndian.PutUint64(gScratchBuf[24:32], totalOpEvals)
	binary.LittleEndian.PutUint64(gScratchBuf[32:40], totalTransformOps)
	h.Write(gScratchBuf[:40])

	return h.Sum64() ^ (uint64(crcAcc) << 32) ^ uint64(totalBlocked)
}

func main() {}
