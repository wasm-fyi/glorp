package main

const (
	MaxOps       = 512
	MaxBlocks    = 256
	MaxRegions   = 256
	MaxVals      = 512
	MaxBlockOps  = 48
	MaxOperands  = 4
	MaxMemrefs   = 16
	MaxBufElems  = 256
)

type OpKind uint8

const (
	OpNop OpKind = iota
	// Linalg dialect (high-level tensor contractions)
	OpLinalgFill
	OpLinalgMatmul
	OpLinalgConv2D
	OpLinalgBiasRelu
	OpLinalgQuantize
	// SCF dialect (structured control flow)
	OpScfFor
	OpScfYield
	// MemRef dialect
	OpMemrefAlloc
	OpMemrefLoad
	OpMemrefStore
	// Arith dialect
	OpArithConstI
	OpArithConstF
	OpArithAddI
	OpArithMulI
	OpArithAddF
	OpArithMulF
	OpArithMaxF
	OpArithFptosiSat
	// Func dialect
	OpFuncReturn
)

type Value struct {
	DefOp    int16 // -1 if block arg
	BlockID  int16
	IsFloat  bool
	MemrefID int16 // >= 0 if memref handle
}

type Operation struct {
	Alive       bool
	Kind        OpKind
	BlockID     int16
	NumOperands int8
	Operands    [MaxOperands]int16
	NumResults  int8
	Results     [2]int16
	NumRegions  int8
	Regions     [2]int16
	ImmI        int32
	ImmF        float64
	Rows        int16
	Cols        int16
	AuxRows     int16
	AuxCols     int16
}

type Block struct {
	Alive     bool
	RegionID  int16
	ArgVal    int16 // induction var for scf.for body block, or -1
	NumOps    int16
	Ops       [MaxBlockOps]int16
}

type Region struct {
	Alive    bool
	ParentOp int16
	EntryBlk int16
}

type MemrefDesc struct {
	Rows int16
	Cols int16
	IsI8 bool
}

type Module struct {
	NumOps     int16
	NumBlocks  int16
	NumRegions int16
	NumVals    int16
	NumMemrefs int16
	TopRegion  int16
	Ops        [MaxOps]Operation
	Blocks     [MaxBlocks]Block
	Regions    [MaxRegions]Region
	Vals       [MaxVals]Value
	Memrefs    [MaxMemrefs]MemrefDesc
}

func (m *Module) Reset() {
	for i := int16(0); i < m.NumOps; i++ {
		m.Ops[i] = Operation{}
	}
	for i := int16(0); i < m.NumBlocks; i++ {
		m.Blocks[i] = Block{}
	}
	for i := int16(0); i < m.NumRegions; i++ {
		m.Regions[i] = Region{}
	}
	for i := int16(0); i < m.NumVals; i++ {
		m.Vals[i] = Value{}
	}
	for i := int16(0); i < m.NumMemrefs; i++ {
		m.Memrefs[i] = MemrefDesc{}
	}
	m.NumOps = 0
	m.NumBlocks = 0
	m.NumRegions = 0
	m.NumVals = 0
	m.NumMemrefs = 0
	m.TopRegion = m.NewRegion(-1)
	b := m.NewBlock(m.TopRegion, false)
	m.Regions[m.TopRegion].EntryBlk = b
}

func (m *Module) NewRegion(parentOp int16) int16 {
	if m.NumRegions >= MaxRegions {
		return -1
	}
	id := m.NumRegions
	m.NumRegions++
	m.Regions[id] = Region{Alive: true, ParentOp: parentOp, EntryBlk: -1}
	return id
}

func (m *Module) NewBlock(regionID int16, withArg bool) int16 {
	if m.NumBlocks >= MaxBlocks {
		return -1
	}
	id := m.NumBlocks
	m.NumBlocks++
	arg := int16(-1)
	if withArg {
		arg = m.NewVal(-1, id, false, -1)
	}
	m.Blocks[id] = Block{Alive: true, RegionID: regionID, ArgVal: arg, NumOps: 0}
	return id
}

func (m *Module) NewVal(defOp, blkID int16, isFloat bool, memrefID int16) int16 {
	if m.NumVals >= MaxVals {
		return -1
	}
	id := m.NumVals
	m.NumVals++
	m.Vals[id] = Value{DefOp: defOp, BlockID: blkID, IsFloat: isFloat, MemrefID: memrefID}
	return id
}

func (m *Module) EmitOp(blkID int16, kind OpKind, operands []int16, resIsFloat []bool, memrefID int16, immI int32, immF float64) int16 {
	if m.NumOps >= MaxOps {
		return -1
	}
	b := &m.Blocks[blkID]
	if b.NumOps >= MaxBlockOps {
		return -1
	}
	id := m.NumOps
	m.NumOps++
	op := &m.Ops[id]
	*op = Operation{
		Alive:       true,
		Kind:        kind,
		BlockID:     blkID,
		NumOperands: int8(len(operands)),
		NumResults:  int8(len(resIsFloat)),
		ImmI:        immI,
		ImmF:        immF,
	}
	for i := 0; i < len(operands) && i < MaxOperands; i++ {
		op.Operands[i] = operands[i]
	}
	for i := 0; i < len(resIsFloat) && i < 2; i++ {
		op.Results[i] = m.NewVal(id, blkID, resIsFloat[i], memrefID)
	}
	b.Ops[b.NumOps] = id
	b.NumOps++
	return id
}

// InsertBefore splices a newly created op directly before `beforeOpID` inside the same block.
func (m *Module) InsertBefore(blkID, beforeOpID, newOpID int16) {
	b := &m.Blocks[blkID]
	// Remove newOpID from tail if EmitOp appended it there
	if b.NumOps > 0 && b.Ops[b.NumOps-1] == newOpID {
		b.NumOps--
	}
	pos := int(b.NumOps)
	for i := 0; i < int(b.NumOps); i++ {
		if b.Ops[i] == beforeOpID {
			pos = i
			break
		}
	}
	if int(b.NumOps) >= MaxBlockOps {
		return
	}
	for i := int(b.NumOps); i > pos; i-- {
		b.Ops[i] = b.Ops[i-1]
	}
	b.Ops[pos] = newOpID
	b.NumOps++
}

func (m *Module) EraseOp(opID int16) {
	op := &m.Ops[opID]
	if !op.Alive {
		return
	}
	op.Alive = false
	op.Kind = OpNop
	b := &m.Blocks[op.BlockID]
	w := int16(0)
	for i := int16(0); i < b.NumOps; i++ {
		if b.Ops[i] != opID {
			b.Ops[w] = b.Ops[i]
			w++
		}
	}
	b.NumOps = w
}

func (m *Module) CountIllegalLinalg() int32 {
	cnt := int32(0)
	for i := int16(0); i < m.NumOps; i++ {
		op := &m.Ops[i]
		if !op.Alive {
			continue
		}
		if op.Kind >= OpLinalgFill && op.Kind <= OpLinalgQuantize {
			cnt++
		}
	}
	return cnt
}

func (m *Module) CountDialectOps() (linalgCnt, scfCnt, memrefCnt, arithCnt int32) {
	for i := int16(0); i < m.NumOps; i++ {
		op := &m.Ops[i]
		if !op.Alive {
			continue
		}
		switch {
		case op.Kind >= OpLinalgFill && op.Kind <= OpLinalgQuantize:
			linalgCnt++
		case op.Kind == OpScfFor || op.Kind == OpScfYield:
			scfCnt++
		case op.Kind >= OpMemrefAlloc && op.Kind <= OpMemrefStore:
			memrefCnt++
		case op.Kind >= OpArithConstI && op.Kind <= OpArithFptosiSat:
			arithCnt++
		}
	}
	return
}
