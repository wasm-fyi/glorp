package main

type RewriteFn func(m *Module, opID int16) bool

type RewritePattern struct {
	TargetKind OpKind
	Benefit    int32
	Apply      RewriteFn
}

func emitConstI(m *Module, blk, anchor int16, val int32) int16 {
	op := m.EmitOp(blk, OpArithConstI, nil, []bool{false}, -1, val, 0)
	if anchor >= 0 {
		m.InsertBefore(blk, anchor, op)
	}
	return m.Ops[op].Results[0]
}

func emitConstF(m *Module, blk, anchor int16, val float64) int16 {
	op := m.EmitOp(blk, OpArithConstF, nil, []bool{true}, -1, 0, val)
	if anchor >= 0 {
		m.InsertBefore(blk, anchor, op)
	}
	return m.Ops[op].Results[0]
}

func emitScfFor(m *Module, parentBlk, anchor int16, lb, ub, step int16) (forOpID, bodyBlk, iv int16) {
	forOpID = m.EmitOp(parentBlk, OpScfFor, []int16{lb, ub, step}, nil, -1, 0, 0)
	if anchor >= 0 {
		m.InsertBefore(parentBlk, anchor, forOpID)
	}
	reg := m.NewRegion(forOpID)
	bodyBlk = m.NewBlock(reg, true)
	m.Regions[reg].EntryBlk = bodyBlk
	m.Ops[forOpID].NumRegions = 1
	m.Ops[forOpID].Regions[0] = reg
	iv = m.Blocks[bodyBlk].ArgVal
	return
}

func emitLinearIdx(m *Module, blk, anchor int16, row, colsVal, col int16) int16 {
	mulOp := m.EmitOp(blk, OpArithMulI, []int16{row, colsVal}, []bool{false}, -1, 0, 0)
	if anchor >= 0 {
		m.InsertBefore(blk, anchor, mulOp)
	}
	addOp := m.EmitOp(blk, OpArithAddI, []int16{m.Ops[mulOp].Results[0], col}, []bool{false}, -1, 0, 0)
	if anchor >= 0 {
		m.InsertBefore(blk, anchor, addOp)
	}
	return m.Ops[addOp].Results[0]
}

func lowerLinalgFill(m *Module, opID int16) bool {
	op := m.Ops[opID]
	blk := op.BlockID
	val := op.Operands[0]
	outMem := op.Operands[1]
	rows := op.Rows
	cols := op.Cols

	c0 := emitConstI(m, blk, opID, 0)
	c1 := emitConstI(m, blk, opID, 1)
	cR := emitConstI(m, blk, opID, int32(rows))
	cC := emitConstI(m, blk, opID, int32(cols))

	_, bOuter, iv := emitScfFor(m, blk, opID, c0, cR, c1)
	_, bInner, jv := emitScfFor(m, bOuter, -1, c0, cC, c1)
	idx := emitLinearIdx(m, bInner, -1, iv, cC, jv)
	m.EmitOp(bInner, OpMemrefStore, []int16{val, outMem, idx}, nil, -1, 0, 0)
	m.EmitOp(bInner, OpScfYield, nil, nil, -1, 0, 0)
	m.EmitOp(bOuter, OpScfYield, nil, nil, -1, 0, 0)

	m.EraseOp(opID)
	return true
}

func lowerLinalgMatmul(m *Module, opID int16) bool {
	op := m.Ops[opID]
	blk := op.BlockID
	A := op.Operands[0]
	B := op.Operands[1]
	C := op.Operands[2]
	M := op.Rows
	N := op.Cols
	K := op.AuxRows

	c0 := emitConstI(m, blk, opID, 0)
	c1 := emitConstI(m, blk, opID, 1)
	cM := emitConstI(m, blk, opID, int32(M))
	cN := emitConstI(m, blk, opID, int32(N))
	cK := emitConstI(m, blk, opID, int32(K))

	_, bI, iv := emitScfFor(m, blk, opID, c0, cM, c1)
	_, bJ, jv := emitScfFor(m, bI, -1, c0, cN, c1)
	_, bK, kv := emitScfFor(m, bJ, -1, c0, cK, c1)

	idxA := emitLinearIdx(m, bK, -1, iv, cK, kv)
	idxB := emitLinearIdx(m, bK, -1, kv, cN, jv)
	idxC := emitLinearIdx(m, bK, -1, iv, cN, jv)

	ldA := m.EmitOp(bK, OpMemrefLoad, []int16{A, idxA}, []bool{true}, -1, 0, 0)
	ldB := m.EmitOp(bK, OpMemrefLoad, []int16{B, idxB}, []bool{true}, -1, 0, 0)
	ldC := m.EmitOp(bK, OpMemrefLoad, []int16{C, idxC}, []bool{true}, -1, 0, 0)
	prod := m.EmitOp(bK, OpArithMulF, []int16{m.Ops[ldA].Results[0], m.Ops[ldB].Results[0]}, []bool{true}, -1, 0, 0)
	sum := m.EmitOp(bK, OpArithAddF, []int16{m.Ops[ldC].Results[0], m.Ops[prod].Results[0]}, []bool{true}, -1, 0, 0)
	m.EmitOp(bK, OpMemrefStore, []int16{m.Ops[sum].Results[0], C, idxC}, nil, -1, 0, 0)

	m.EmitOp(bK, OpScfYield, nil, nil, -1, 0, 0)
	m.EmitOp(bJ, OpScfYield, nil, nil, -1, 0, 0)
	m.EmitOp(bI, OpScfYield, nil, nil, -1, 0, 0)

	m.EraseOp(opID)
	return true
}

func lowerLinalgConv2D(m *Module, opID int16) bool {
	op := m.Ops[opID]
	blk := op.BlockID
	In := op.Operands[0]
	Ker := op.Operands[1]
	Out := op.Operands[2]
	OH := op.Rows
	OW := op.Cols
	KH := op.AuxRows
	KW := op.AuxCols
	inW := OW + KW - 1

	c0 := emitConstI(m, blk, opID, 0)
	c1 := emitConstI(m, blk, opID, 1)
	cOH := emitConstI(m, blk, opID, int32(OH))
	cOW := emitConstI(m, blk, opID, int32(OW))
	cKH := emitConstI(m, blk, opID, int32(KH))
	cKW := emitConstI(m, blk, opID, int32(KW))
	cInW := emitConstI(m, blk, opID, int32(inW))

	_, bOH, oh := emitScfFor(m, blk, opID, c0, cOH, c1)
	_, bOW, ow := emitScfFor(m, bOH, -1, c0, cOW, c1)
	_, bKH, kh := emitScfFor(m, bOW, -1, c0, cKH, c1)
	_, bKW, kw := emitScfFor(m, bKH, -1, c0, cKW, c1)

	ihOp := m.EmitOp(bKW, OpArithAddI, []int16{oh, kh}, []bool{false}, -1, 0, 0)
	iwOp := m.EmitOp(bKW, OpArithAddI, []int16{ow, kw}, []bool{false}, -1, 0, 0)
	idxIn := emitLinearIdx(m, bKW, -1, m.Ops[ihOp].Results[0], cInW, m.Ops[iwOp].Results[0])
	idxKer := emitLinearIdx(m, bKW, -1, kh, cKW, kw)
	idxOut := emitLinearIdx(m, bKW, -1, oh, cOW, ow)

	ldIn := m.EmitOp(bKW, OpMemrefLoad, []int16{In, idxIn}, []bool{true}, -1, 0, 0)
	ldKer := m.EmitOp(bKW, OpMemrefLoad, []int16{Ker, idxKer}, []bool{true}, -1, 0, 0)
	ldOut := m.EmitOp(bKW, OpMemrefLoad, []int16{Out, idxOut}, []bool{true}, -1, 0, 0)
	prod := m.EmitOp(bKW, OpArithMulF, []int16{m.Ops[ldIn].Results[0], m.Ops[ldKer].Results[0]}, []bool{true}, -1, 0, 0)
	sum := m.EmitOp(bKW, OpArithAddF, []int16{m.Ops[ldOut].Results[0], m.Ops[prod].Results[0]}, []bool{true}, -1, 0, 0)
	m.EmitOp(bKW, OpMemrefStore, []int16{m.Ops[sum].Results[0], Out, idxOut}, nil, -1, 0, 0)

	m.EmitOp(bKW, OpScfYield, nil, nil, -1, 0, 0)
	m.EmitOp(bKH, OpScfYield, nil, nil, -1, 0, 0)
	m.EmitOp(bOW, OpScfYield, nil, nil, -1, 0, 0)
	m.EmitOp(bOH, OpScfYield, nil, nil, -1, 0, 0)

	m.EraseOp(opID)
	return true
}

func lowerLinalgBiasRelu(m *Module, opID int16) bool {
	op := m.Ops[opID]
	blk := op.BlockID
	In := op.Operands[0]
	Bias := op.Operands[1]
	Out := op.Operands[2]
	rows := op.Rows
	cols := op.Cols

	c0 := emitConstI(m, blk, opID, 0)
	c1 := emitConstI(m, blk, opID, 1)
	cR := emitConstI(m, blk, opID, int32(rows))
	cC := emitConstI(m, blk, opID, int32(cols))
	fZero := emitConstF(m, blk, opID, 0.0)

	_, bI, iv := emitScfFor(m, blk, opID, c0, cR, c1)
	_, bJ, jv := emitScfFor(m, bI, -1, c0, cC, c1)

	idx := emitLinearIdx(m, bJ, -1, iv, cC, jv)
	ldIn := m.EmitOp(bJ, OpMemrefLoad, []int16{In, idx}, []bool{true}, -1, 0, 0)
	ldBias := m.EmitOp(bJ, OpMemrefLoad, []int16{Bias, jv}, []bool{true}, -1, 0, 0)
	add := m.EmitOp(bJ, OpArithAddF, []int16{m.Ops[ldIn].Results[0], m.Ops[ldBias].Results[0]}, []bool{true}, -1, 0, 0)
	relu := m.EmitOp(bJ, OpArithMaxF, []int16{m.Ops[add].Results[0], fZero}, []bool{true}, -1, 0, 0)
	m.EmitOp(bJ, OpMemrefStore, []int16{m.Ops[relu].Results[0], Out, idx}, nil, -1, 0, 0)

	m.EmitOp(bJ, OpScfYield, nil, nil, -1, 0, 0)
	m.EmitOp(bI, OpScfYield, nil, nil, -1, 0, 0)

	m.EraseOp(opID)
	return true
}

func lowerLinalgQuantize(m *Module, opID int16) bool {
	op := m.Ops[opID]
	blk := op.BlockID
	In := op.Operands[0]
	Scale := op.Operands[1]
	OutI := op.Operands[2]
	rows := op.Rows
	cols := op.Cols

	c0 := emitConstI(m, blk, opID, 0)
	c1 := emitConstI(m, blk, opID, 1)
	cR := emitConstI(m, blk, opID, int32(rows))
	cC := emitConstI(m, blk, opID, int32(cols))

	_, bI, iv := emitScfFor(m, blk, opID, c0, cR, c1)
	_, bJ, jv := emitScfFor(m, bI, -1, c0, cC, c1)

	idx := emitLinearIdx(m, bJ, -1, iv, cC, jv)
	ldIn := m.EmitOp(bJ, OpMemrefLoad, []int16{In, idx}, []bool{true}, -1, 0, 0)
	scaled := m.EmitOp(bJ, OpArithMulF, []int16{m.Ops[ldIn].Results[0], Scale}, []bool{true}, -1, 0, 0)
	sat := m.EmitOp(bJ, OpArithFptosiSat, []int16{m.Ops[scaled].Results[0]}, []bool{false}, -1, op.ImmI, 0)
	m.EmitOp(bJ, OpMemrefStore, []int16{m.Ops[sat].Results[0], OutI, idx}, nil, -1, 0, 0)

	m.EmitOp(bJ, OpScfYield, nil, nil, -1, 0, 0)
	m.EmitOp(bI, OpScfYield, nil, nil, -1, 0, 0)

	m.EraseOp(opID)
	return true
}

// Registered conversion patterns (uses function pointers to exercise Wasm reference-types indirect dispatch).
var gConversionPatterns = [5]RewritePattern{
	{TargetKind: OpLinalgFill, Benefit: 10, Apply: lowerLinalgFill},
	{TargetKind: OpLinalgConv2D, Benefit: 30, Apply: lowerLinalgConv2D},
	{TargetKind: OpLinalgMatmul, Benefit: 25, Apply: lowerLinalgMatmul},
	{TargetKind: OpLinalgBiasRelu, Benefit: 20, Apply: lowerLinalgBiasRelu},
	{TargetKind: OpLinalgQuantize, Benefit: 15, Apply: lowerLinalgQuantize},
}
