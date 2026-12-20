package main

import "math"

type EvalVal struct {
	I int32
	F float64
}

type Interpreter struct {
	Vals       [MaxVals]EvalVal
	MemF       [MaxMemrefs][MaxBufElems]float64
	MemI       [MaxMemrefs][MaxBufElems]int32
	MemAlloced [MaxMemrefs]bool
}

func (ip *Interpreter) Reset() {
	for i := 0; i < MaxVals; i++ {
		ip.Vals[i] = EvalVal{}
	}
	for m := 0; m < MaxMemrefs; m++ {
		ip.MemAlloced[m] = false
		for k := 0; k < MaxBufElems; k++ {
			ip.MemF[m][k] = 0
			ip.MemI[m][k] = 0
		}
	}
}

// Saturating float-to-int32 conversion (exercises Wasm 2.0 nontrapping-fptoint + clamp)
func satFloatToInt8(x float64) int32 {
	if math.IsNaN(x) {
		return 0
	}
	t := math.Trunc(x)
	if t >= 127.0 {
		return 127
	}
	if t <= -128.0 {
		return -128
	}
	return int32(t)
}

func (ip *Interpreter) evalRegion(m *Module, regID int16) {
	blkID := m.Regions[regID].EntryBlk
	if blkID < 0 {
		return
	}
	ip.evalBlock(m, blkID)
}

func (ip *Interpreter) evalBlock(m *Module, blkID int16) {
	b := &m.Blocks[blkID]
	for idx := int16(0); idx < b.NumOps; idx++ {
		opID := b.Ops[idx]
		op := &m.Ops[opID]
		if !op.Alive {
			continue
		}
		switch op.Kind {
		case OpNop, OpScfYield, OpFuncReturn:
		case OpMemrefAlloc:
			mid := m.Vals[op.Results[0]].MemrefID
			ip.Vals[op.Results[0]].I = int32(mid)
			if !ip.MemAlloced[mid] {
				ip.MemAlloced[mid] = true
				n := int(op.Rows) * int(op.Cols)
				for k := 0; k < n && k < MaxBufElems; k++ {
					ip.MemF[mid][k] = 0
					ip.MemI[mid][k] = 0
				}
			}
		case OpArithConstI:
			ip.Vals[op.Results[0]].I = op.ImmI
		case OpArithConstF:
			ip.Vals[op.Results[0]].F = op.ImmF
		case OpArithAddI:
			ip.Vals[op.Results[0]].I = ip.Vals[op.Operands[0]].I + ip.Vals[op.Operands[1]].I
		case OpArithMulI:
			ip.Vals[op.Results[0]].I = ip.Vals[op.Operands[0]].I * ip.Vals[op.Operands[1]].I
		case OpArithAddF:
			ip.Vals[op.Results[0]].F = ip.Vals[op.Operands[0]].F + ip.Vals[op.Operands[1]].F
		case OpArithMulF:
			ip.Vals[op.Results[0]].F = ip.Vals[op.Operands[0]].F * ip.Vals[op.Operands[1]].F
		case OpArithMaxF:
			a := ip.Vals[op.Operands[0]].F
			c := ip.Vals[op.Operands[1]].F
			if c > a {
				a = c
			}
			ip.Vals[op.Results[0]].F = a
		case OpArithFptosiSat:
			ip.Vals[op.Results[0]].I = satFloatToInt8(ip.Vals[op.Operands[0]].F)
		case OpMemrefLoad:
			mid := ip.Vals[op.Operands[0]].I
			off := ip.Vals[op.Operands[1]].I
			if m.Memrefs[mid].IsI8 {
				ip.Vals[op.Results[0]].I = ip.MemI[mid][off]
			} else {
				ip.Vals[op.Results[0]].F = ip.MemF[mid][off]
			}
		case OpMemrefStore:
			val := ip.Vals[op.Operands[0]]
			mid := ip.Vals[op.Operands[1]].I
			off := ip.Vals[op.Operands[2]].I
			if m.Memrefs[mid].IsI8 {
				ip.MemI[mid][off] = val.I
			} else {
				ip.MemF[mid][off] = val.F
			}
		case OpScfFor:
			lb := ip.Vals[op.Operands[0]].I
			ub := ip.Vals[op.Operands[1]].I
			step := ip.Vals[op.Operands[2]].I
			reg := op.Regions[0]
			body := m.Regions[reg].EntryBlk
			ivVal := m.Blocks[body].ArgVal
			for iv := lb; iv < ub; iv += step {
				ip.Vals[ivVal].I = iv
				ip.evalBlock(m, body)
			}
		case OpLinalgFill:
			v := ip.Vals[op.Operands[0]].F
			mid := ip.Vals[op.Operands[1]].I
			n := int(op.Rows) * int(op.Cols)
			for k := 0; k < n; k++ {
				ip.MemF[mid][k] = v
			}
		case OpLinalgConv2D:
			inID := ip.Vals[op.Operands[0]].I
			kerID := ip.Vals[op.Operands[1]].I
			outID := ip.Vals[op.Operands[2]].I
			ohMax, owMax := int(op.Rows), int(op.Cols)
			khMax, kwMax := int(op.AuxRows), int(op.AuxCols)
			inW := owMax + kwMax - 1
			for oh := 0; oh < ohMax; oh++ {
				for ow := 0; ow < owMax; ow++ {
					for kh := 0; kh < khMax; kh++ {
						for kw := 0; kw < kwMax; kw++ {
							ip.MemF[outID][oh*owMax+ow] += ip.MemF[inID][(oh+kh)*inW+(ow+kw)] * ip.MemF[kerID][kh*kwMax+kw]
						}
					}
				}
			}
		case OpLinalgMatmul:
			aID := ip.Vals[op.Operands[0]].I
			bID := ip.Vals[op.Operands[1]].I
			cID := ip.Vals[op.Operands[2]].I
			M, N, K := int(op.Rows), int(op.Cols), int(op.AuxRows)
			for i := 0; i < M; i++ {
				for j := 0; j < N; j++ {
					for k := 0; k < K; k++ {
						ip.MemF[cID][i*N+j] += ip.MemF[aID][i*K+k] * ip.MemF[bID][k*N+j]
					}
				}
			}
		case OpLinalgBiasRelu:
			inID := ip.Vals[op.Operands[0]].I
			bID := ip.Vals[op.Operands[1]].I
			outID := ip.Vals[op.Operands[2]].I
			R, C := int(op.Rows), int(op.Cols)
			for i := 0; i < R; i++ {
				for j := 0; j < C; j++ {
					v := ip.MemF[inID][i*C+j] + ip.MemF[bID][j]
					if v < 0.0 {
						v = 0.0
					}
					ip.MemF[outID][i*C+j] = v
				}
			}
		case OpLinalgQuantize:
			inID := ip.Vals[op.Operands[0]].I
			scale := ip.Vals[op.Operands[1]].F
			outID := ip.Vals[op.Operands[2]].I
			R, C := int(op.Rows), int(op.Cols)
			for i := 0; i < R; i++ {
				for j := 0; j < C; j++ {
					ip.MemI[outID][i*C+j] = satFloatToInt8(ip.MemF[inID][i*C+j] * scale)
				}
			}
		}
	}
}
