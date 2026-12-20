package main

import (
	"encoding/binary"
	"hash/crc32"
	"math"
)

const (
	BatchM = 64
	Dim0   = 128
	Dim1   = 256
	Dim2   = 256
	Dim3   = 128
	Dim4   = 64
)

type MLPWorkspace struct {
	Act0     [BatchM * Dim0]float32
	Act1     [BatchM * Dim1]float32
	Act2     [BatchM * Dim2]float32
	Act3     [BatchM * Dim3]float32
	Act4     [BatchM * Dim4]float32
	PackABuf [MC * KC]float32

	W1 [Dim0 * Dim1]float32
	W2 [Dim1 * Dim2]float32
	W3 [Dim2 * Dim3]float32
	W4 [Dim3 * Dim4]float32

	P1 [Dim0 * Dim1]float32
	P2 [Dim1 * Dim2]float32
	P3 [Dim2 * Dim3]float32
	P4 [Dim3 * Dim4]float32

	B1 [Dim1]float32
	B2 [Dim2]float32
	B3 [Dim3]float32
	B4 [Dim4]float32
}

var gMLP MLPWorkspace

func splitmix64(s uint64) uint64 {
	s += 0x9e3779b97f4a7c15
	s = (s ^ (s >> 30)) * 0xbf58476d1ce4e5b9
	s = (s ^ (s >> 27)) * 0x94d049bb133111eb
	return s ^ (s >> 31)
}

func fillXavier(buf []float32, fanIn, fanOut int, rng uint64) uint64 {
	scale := float64(math.Sqrt(2.0 / float64(fanIn+fanOut)))
	for i := range buf {
		rng = splitmix64(rng)
		u := float64(rng&0xFFFFFF)/float64(0x1000000)*2.0 - 1.0
		buf[i] = float32(u * scale)
	}
	return rng
}

func fillBias(buf []float32, rng uint64) uint64 {
	for i := range buf {
		rng = splitmix64(rng)
		u := float64(rng&0xFFFFFF)/float64(0x1000000)*2.0 - 1.0
		buf[i] = float32(u * 0.05)
	}
	return rng
}

func initMLP(ws *MLPWorkspace, seed uint64) {
	rng := seed
	for m := 0; m < BatchM; m++ {
		for d := 0; d < Dim0; d++ {
			rng = splitmix64(rng)
			u := float64(rng&0xFFFFFF)/float64(0x1000000)*2.0 - 1.0
			ws.Act0[m*Dim0+d] = float32(u * 0.8)
		}
	}

	rng = fillXavier(ws.W1[:], Dim0, Dim1, rng)
	rng = fillXavier(ws.W2[:], Dim1, Dim2, rng)
	rng = fillXavier(ws.W3[:], Dim2, Dim3, rng)
	rng = fillXavier(ws.W4[:], Dim3, Dim4, rng)

	rng = fillBias(ws.B1[:], rng)
	rng = fillBias(ws.B2[:], rng)
	rng = fillBias(ws.B3[:], rng)
	_ = fillBias(ws.B4[:], rng)

	PackPanelB(ws.W1[:], Dim0, Dim1, ws.P1[:])
	PackPanelB(ws.W2[:], Dim1, Dim2, ws.P2[:])
	PackPanelB(ws.W3[:], Dim2, Dim3, ws.P3[:])
	PackPanelB(ws.W4[:], Dim3, Dim4, ws.P4[:])
}

//go:wasmexport benchmark
func benchmark() uint64 {
	initMLP(&gMLP, 0x4D4C5047454C5534)

	// 4-layer MLP:
	//   Layer 1: 128 -> 256 + GELU
	//   Layer 2: 256 -> 256 + residual(Act1) + GELU
	//   Layer 3: 256 -> 128 + residual(Act0) + GELU
	//   Layer 4: 128 -> 64  (linear logits)
	TiledGEMMLayer(BatchM, Dim0, Dim1, gMLP.Act0[:], gMLP.P1[:], gMLP.B1[:], gMLP.Act1[:], gMLP.PackABuf[:], true, nil)
	TiledGEMMLayer(BatchM, Dim1, Dim2, gMLP.Act1[:], gMLP.P2[:], gMLP.B2[:], gMLP.Act2[:], gMLP.PackABuf[:], true, gMLP.Act1[:])
	TiledGEMMLayer(BatchM, Dim2, Dim3, gMLP.Act2[:], gMLP.P3[:], gMLP.B3[:], gMLP.Act3[:], gMLP.PackABuf[:], true, gMLP.Act0[:])
	TiledGEMMLayer(BatchM, Dim3, Dim4, gMLP.Act3[:], gMLP.P4[:], gMLP.B4[:], gMLP.Act4[:], gMLP.PackABuf[:], false, nil)

	// Verify Layer 1 & Layer 4 tiled GEMM exactness against scalar reference
	if VerifyLayerRow(17, Dim0, Dim1, gMLP.Act0[:], gMLP.W1[:], gMLP.B1[:], gMLP.Act1[:], nil, true) > 1e-4 {
		return 0xDEAD0001
	}
	if VerifyLayerRow(43, Dim3, Dim4, gMLP.Act3[:], gMLP.W4[:], gMLP.B4[:], gMLP.Act4[:], nil, false) > 1e-4 {
		return 0xDEAD0002
	}

	// Digest final logits using FNV-1a + IEEE CRC32
	h64 := uint64(14695981039346656037)
	var buf [256]byte
	crc := uint32(0)
	idx := 0
	for i := 0; i < len(gMLP.Act4); i++ {
		q := int32(math.Round(float64(gMLP.Act4[i]) * 100000.0))
		binary.LittleEndian.PutUint32(buf[idx:idx+4], uint32(q))
		idx += 4
		if idx == len(buf) {
			for j := 0; j < len(buf); j++ {
				h64 = (h64 ^ uint64(buf[j])) * 1099511628211
			}
			crc = crc32.Update(crc, crc32.IEEETable, buf[:])
			idx = 0
		}
	}
	if idx > 0 {
		for j := 0; j < idx; j++ {
			h64 = (h64 ^ uint64(buf[j])) * 1099511628211
		}
		crc = crc32.Update(crc, crc32.IEEETable, buf[:idx])
	}
	return h64 ^ (uint64(crc) << 32) ^ uint64(crc)
}

func main() {}
