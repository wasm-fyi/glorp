package main

import (
	"encoding/binary"
	"math"
)

var (
	gMod    Module
	gInterpA Interpreter
	gInterpB Interpreter
)

func fnv1a64(h, v uint64) uint64 {
	h ^= v
	h *= 1099511628211
	return h
}

func allocMemref(m *Module, blk int16, rows, cols int16, isI8 bool) (valID int16, memID int16) {
	memID = m.NumMemrefs
	m.NumMemrefs++
	m.Memrefs[memID] = MemrefDesc{Rows: rows, Cols: cols, IsI8: isI8}
	op := m.EmitOp(blk, OpMemrefAlloc, nil, []bool{false}, memID, 0, 0)
	m.Ops[op].Rows = rows
	m.Ops[op].Cols = cols
	return m.Ops[op].Results[0], memID
}

func buildMLIRPipeline(m *Module, ipA, ipB *Interpreter, seed uint64, oh, ow int16) (outMemID int16, outElems int) {
	m.Reset()
	ipA.Reset()
	ipB.Reset()
	b := m.Regions[m.TopRegion].EntryBlk

	kh, kw := int16(3), int16(3)
	inH, inW := oh+kh-1, ow+kw-1
	outN := int16(4)

	vIn, mIn := allocMemref(m, b, inH, inW, false)
	vKer, mKer := allocMemref(m, b, kh, kw, false)
	vConvOut, mConvOut := allocMemref(m, b, oh, ow, false)
	vBias, mBias := allocMemref(m, b, 1, ow, false)
	vReluOut, _ := allocMemref(m, b, oh, ow, false)
	vW, mW := allocMemref(m, b, ow, outN, false)
	vMatOut, _ := allocMemref(m, b, oh, outN, false)
	vQuantOut, mQuantOut := allocMemref(m, b, oh, outN, true)

	// Populate deterministic input tensors in both interpreters
	s := seed
	nextF := func() float64 {
		s += 0x9e3779b97f4a7c15
		z := (s ^ (s >> 30)) * 0xbf58476d1ce4e5b9
		z = (z ^ (z >> 27)) * 0x94d049bb133111eb
		z ^= z >> 31
		return float64(int32(z&0xFF)-120) * 0.0625
	}
	for k := 0; k < int(inH*inW); k++ {
		v := nextF()
		ipA.MemF[mIn][k], ipB.MemF[mIn][k] = v, v
	}
	for k := 0; k < int(kh*kw); k++ {
		v := nextF()
		ipA.MemF[mKer][k], ipB.MemF[mKer][k] = v, v
	}
	for k := 0; k < int(ow); k++ {
		v := nextF() - 0.5
		ipA.MemF[mBias][k], ipB.MemF[mBias][k] = v, v
	}
	for k := 0; k < int(ow*outN); k++ {
		v := nextF()
		ipA.MemF[mW][k], ipB.MemF[mW][k] = v, v
	}
	// Mark pre-populated memrefs as already initialized
	ipA.MemAlloced[mIn], ipB.MemAlloced[mIn] = true, true
	ipA.MemAlloced[mKer], ipB.MemAlloced[mKer] = true, true
	ipA.MemAlloced[mBias], ipB.MemAlloced[mBias] = true, true
	ipA.MemAlloced[mW], ipB.MemAlloced[mW] = true, true
	_ = mConvOut

	f0Op := m.EmitOp(b, OpArithConstF, nil, []bool{true}, -1, 0, 0.0)
	f0 := m.Ops[f0Op].Results[0]
	scaleOp := m.EmitOp(b, OpArithConstF, nil, []bool{true}, -1, 0, 12.5)
	fScale := m.Ops[scaleOp].Results[0]

	fillConv := m.EmitOp(b, OpLinalgFill, []int16{f0, vConvOut}, nil, -1, 0, 0)
	m.Ops[fillConv].Rows, m.Ops[fillConv].Cols = oh, ow

	convOp := m.EmitOp(b, OpLinalgConv2D, []int16{vIn, vKer, vConvOut}, nil, -1, 0, 0)
	m.Ops[convOp].Rows, m.Ops[convOp].Cols = oh, ow
	m.Ops[convOp].AuxRows, m.Ops[convOp].AuxCols = kh, kw

	reluOp := m.EmitOp(b, OpLinalgBiasRelu, []int16{vConvOut, vBias, vReluOut}, nil, -1, 0, 0)
	m.Ops[reluOp].Rows, m.Ops[reluOp].Cols = oh, ow

	fillMat := m.EmitOp(b, OpLinalgFill, []int16{f0, vMatOut}, nil, -1, 0, 0)
	m.Ops[fillMat].Rows, m.Ops[fillMat].Cols = oh, outN

	matOp := m.EmitOp(b, OpLinalgMatmul, []int16{vReluOut, vW, vMatOut}, nil, -1, 0, 0)
	m.Ops[matOp].Rows, m.Ops[matOp].Cols, m.Ops[matOp].AuxRows = oh, outN, ow

	qOp := m.EmitOp(b, OpLinalgQuantize, []int16{vMatOut, fScale, vQuantOut}, nil, -1, 0, 0)
	m.Ops[qOp].Rows, m.Ops[qOp].Cols = oh, outN

	m.EmitOp(b, OpFuncReturn, []int16{vQuantOut}, nil, -1, 0, 0)
	return mQuantOut, int(oh * outN)
}

//go:wasmexport benchmark
func benchmark() uint64 {
	var h uint64 = 14695981039346656037
	var buf [8]byte

	for round := 0; round < 10; round++ {
		oh := int16(4 + (round % 4))
		ow := int16(4 + ((round * 3) % 4))
		seed := uint64(0x9e3779b97f4a7c15) ^ uint64(round*7919+13)

		outMem, outElems := buildMLIRPipeline(&gMod, &gInterpA, &gInterpB, seed, oh, ow)

		// 1. Interpret high-level linalg IR before lowering
		gInterpA.evalRegion(&gMod, gMod.TopRegion)

		// 2. Run greedy progressive dialect lowering (linalg -> scf + memref + arith)
		stats := ApplyGreedyDialectLowering(&gMod)
		if gMod.CountIllegalLinalg() != 0 || stats.PatternsApplied != 6 {
			return 0xDEAD1000 | uint64(round)
		}

		// 3. Interpret lowered scf.for + arith + memref scalar IR after lowering
		gInterpB.evalRegion(&gMod, gMod.TopRegion)

		// 4. Verify numerical equivalence of quantized output tensor
		for k := 0; k < outElems; k++ {
			if gInterpA.MemI[outMem][k] != gInterpB.MemI[outMem][k] {
				return 0xDEAD2000 | uint64(round)
			}
			h = fnv1a64(h, uint64(uint32(gInterpB.MemI[outMem][k])))
		}

		// Also hash intermediate float buffer bits of final matmul output
		for k := 0; k < outElems; k++ {
			bits := math.Float64bits(gInterpB.MemF[6][k])
			binary.LittleEndian.PutUint64(buf[:], bits)
			h = fnv1a64(h, binary.LittleEndian.Uint64(buf[:]))
		}

		h = fnv1a64(h, uint64(stats.FinalOps))
		h = fnv1a64(h, uint64(stats.ScfLoops))
		h = fnv1a64(h, uint64(stats.ArithOps))
		h = fnv1a64(h, uint64(stats.MemrefOps))
	}
	return h
}

func main() {}
