package main

import (
	"encoding/binary"
	"hash/crc32"
	"hash/fnv"
	"math"
)

var gWS AttentionWorkspace

func digestWorkspace(ws *AttentionWorkspace, h64 uint64, crc uint32) (uint64, uint32) {
	hasher := fnv.New64a()
	var buf [8]byte
	binary.LittleEndian.PutUint64(buf[:], h64)
	_, _ = hasher.Write(buf[:])

	// Quantize to fixed-point milli-units and raw float bits for cross-engine reproducibility
	var chunk [256]byte
	idx := 0
	for i := 0; i < len(ws.O); i += 4 {
		// Sample stride 4 for compact hashing across full tensor + all LSE values
		q := int32(math.Round(float64(ws.O[i]) * 100000.0))
		binary.LittleEndian.PutUint32(chunk[idx:idx+4], uint32(q))
		idx += 4
		if idx == len(chunk) {
			_, _ = hasher.Write(chunk[:])
			crc = crc32.Update(crc, crc32.IEEETable, chunk[:])
			idx = 0
		}
	}
	for i := 0; i < len(ws.LSE); i++ {
		q := int32(math.Round(float64(ws.LSE[i]) * 100000.0))
		binary.LittleEndian.PutUint32(chunk[idx:idx+4], uint32(q))
		idx += 4
		if idx == len(chunk) {
			_, _ = hasher.Write(chunk[:])
			crc = crc32.Update(crc, crc32.IEEETable, chunk[:])
			idx = 0
		}
	}
	if idx > 0 {
		_, _ = hasher.Write(chunk[:idx])
		crc = crc32.Update(crc, crc32.IEEETable, chunk[:idx])
	}
	return hasher.Sum64(), crc
}

//export benchmark
func benchmark() uint64 {
	gWS.InitTensors(0x464C415348415454)

	scale := float32(1.0 / math.Sqrt(float64(HeadDim)))

	// Pass 1: Full causal GQA attention (8 query heads, 2 KV heads, N=256, D=64)
	causalCfg := AttentionConfig{
		SeqLen:     SeqLen,
		HeadDim:    HeadDim,
		NumQHeads:  NumQHeads,
		NumKVHeads: NumKVHeads,
		Scale:      scale,
		Causal:     true,
		WindowSize: 0,
	}
	gWS.FlashAttentionForward(causalCfg)

	// Verify exact equivalence against materialized attention on representative rows
	checkRows := [4][2]int{{0, 0}, {2, 63}, {5, 137}, {7, 255}}
	for _, pair := range checkRows {
		if gWS.VerifyAttentionRow(causalCfg, pair[0], pair[1]) > 1e-4 {
			return 0xDEAD0001
		}
	}

	h64, crc := digestWorkspace(&gWS, 0x123456789ABCDEF0, 0)

	// Pass 2: Sliding-window causal GQA attention (window=64)
	swCfg := AttentionConfig{
		SeqLen:     SeqLen,
		HeadDim:    HeadDim,
		NumQHeads:  NumQHeads,
		NumKVHeads: NumKVHeads,
		Scale:      scale,
		Causal:     true,
		WindowSize: 64,
	}
	gWS.FlashAttentionForward(swCfg)
	for _, pair := range checkRows {
		if gWS.VerifyAttentionRow(swCfg, pair[0], pair[1]) > 1e-4 {
			return 0xDEAD0002
		}
	}
	h64, crc = digestWorkspace(&gWS, h64, crc)

	// Pass 3: Bidirectional non-causal GQA encoder attention
	bidirCfg := AttentionConfig{
		SeqLen:     SeqLen,
		HeadDim:    HeadDim,
		NumQHeads:  NumQHeads,
		NumKVHeads: NumKVHeads,
		Scale:      scale,
		Causal:     false,
		WindowSize: 0,
	}
	gWS.FlashAttentionForward(bidirCfg)
	if gWS.VerifyAttentionRow(bidirCfg, 3, 128) > 1e-4 {
		return 0xDEAD0003
	}
	h64, crc = digestWorkspace(&gWS, h64, crc)

	return h64 ^ (uint64(crc) << 32) ^ uint64(crc)
}

func main() {}
