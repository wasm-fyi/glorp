package main

type IrOp uint8

const (
	IrConst IrOp = iota
	IrParam
	IrPhi
	IrAdd
	IrSub
	IrMul
	IrSExt16
	IrZExt16
)

type IrVal struct {
	Op     IrOp
	LoopID uint16
	Const  int64
	Lhs    int32 // for Phi: init val; for SExt/ZExt: src val
	Rhs    int32 // for Phi: backedge val
	NSW    bool
	NUW    bool
}

type CmpPred uint8

const (
	PredSLT CmpPred = iota
	PredSGT
	PredULT
	PredNE
)

type LoopSpec struct {
	LoopID   uint16
	ExitVal  int32
	ExitPred CmpPred
	LimitVal int32
	Width    uint8 // 16, 32, or 64 bits for wrap checks
}

type LoopProgram struct {
	Vals     [64]IrVal
	NumVals  int32
	Loops    [4]LoopSpec
	NumLoops uint16
	QueryVal int32
}

func (p *LoopProgram) Reset() {
	p.NumVals = 0
	p.NumLoops = 0
	p.QueryVal = -1
}

func (p *LoopProgram) AddConst(c int64) int32 {
	id := p.NumVals
	p.Vals[id] = IrVal{Op: IrConst, Const: c, NSW: true, NUW: true}
	p.NumVals++
	return id
}

func (p *LoopProgram) AddParam(pid uint16) int32 {
	id := p.NumVals
	p.Vals[id] = IrVal{Op: IrParam, Const: int64(pid)}
	p.NumVals++
	return id
}

func (p *LoopProgram) AddPhi(loopID uint16, initVal int32) int32 {
	id := p.NumVals
	p.Vals[id] = IrVal{Op: IrPhi, LoopID: loopID, Lhs: initVal, Rhs: -1}
	p.NumVals++
	return id
}

func (p *LoopProgram) SetPhiBackedge(phiID, backVal int32, nsw, nuw bool) {
	p.Vals[phiID].Rhs = backVal
	p.Vals[phiID].NSW = nsw
	p.Vals[phiID].NUW = nuw
}

func (p *LoopProgram) AddBin(op IrOp, a, b int32, nsw, nuw bool) int32 {
	id := p.NumVals
	p.Vals[id] = IrVal{Op: op, Lhs: a, Rhs: b, NSW: nsw, NUW: nuw}
	p.NumVals++
	return id
}

func (p *LoopProgram) AddExt(op IrOp, a int32) int32 {
	id := p.NumVals
	p.Vals[id] = IrVal{Op: op, Lhs: a}
	p.NumVals++
	return id
}

type ScevAnalyzer struct {
	Ctx      *ScevContext
	Prog     *LoopProgram
	Memo     [64]int32
	Visiting [64]bool
}

func (a *ScevAnalyzer) Init(ctx *ScevContext, prog *LoopProgram) {
	a.Ctx = ctx
	a.Prog = prog
	for i := 0; i < 64; i++ {
		a.Memo[i] = -1
		a.Visiting[i] = false
	}
}

// Recursively classify IR scalar values into closed-form SCEV AddRec chains.
func (a *ScevAnalyzer) GetSCEV(valID int32) int32 {
	if a.Memo[valID] >= 0 {
		return a.Memo[valID]
	}
	v := &a.Prog.Vals[valID]
	switch v.Op {
	case IrConst:
		res := a.Ctx.Const(v.Const)
		a.Memo[valID] = res
		return res
	case IrParam:
		res := a.Ctx.Param(uint16(v.Const))
		a.Memo[valID] = res
		return res
	case IrSExt16:
		res := a.Ctx.SExt(a.GetSCEV(v.Lhs), 16, 64)
		a.Memo[valID] = res
		return res
	case IrZExt16:
		res := a.Ctx.ZExt(a.GetSCEV(v.Lhs), 16, 64)
		a.Memo[valID] = res
		return res
	case IrAdd:
		res := a.Ctx.Add(a.GetSCEV(v.Lhs), a.GetSCEV(v.Rhs))
		a.Memo[valID] = res
		return res
	case IrSub:
		neg := a.Ctx.Mul(a.Ctx.Const(-1), a.GetSCEV(v.Rhs))
		res := a.Ctx.Add(a.GetSCEV(v.Lhs), neg)
		a.Memo[valID] = res
		return res
	case IrMul:
		res := a.Ctx.Mul(a.GetSCEV(v.Lhs), a.GetSCEV(v.Rhs))
		a.Memo[valID] = res
		return res
	case IrPhi:
		if a.Visiting[valID] {
			// Symbolic recurrence placeholder {0,+,1} or Unknown? Return symbolic placeholder ScevAddRec(loop, [0, 1])?
			// Wait: for linear/coupled recurrences phi_next = phi + step, represent placeholder as ScevUnknown(valID)!
			return a.Ctx.Unknown(uint16(valID))
		}
		a.Visiting[valID] = true
		initS := a.GetSCEV(v.Lhs)
		backS := a.GetSCEV(v.Rhs)
		a.Visiting[valID] = false

		// Extract step by subtracting placeholder from backedge expression:
		// If backS = Add(Unknown(valID), step) or Add(step, Unknown(valID)) -> step!
		ph := a.Ctx.Unknown(uint16(valID))
		res := a.solvePhiRecurrence(v.LoopID, initS, backS, ph, v.NSW, v.NUW)
		a.Memo[valID] = res
		return res
	}
	return a.Ctx.Unknown(uint16(valID))
}

func (a *ScevAnalyzer) solvePhiRecurrence(loopID uint16, initS, backS, ph int32, nsw, nuw bool) int32 {
	nb := a.Ctx.Nodes[backS]
	if nb.Kind == ScevAdd {
		var step int32 = -1
		if nb.Ops[0] == ph {
			step = nb.Ops[1]
		} else if nb.Ops[1] == ph {
			step = nb.Ops[0]
		}
		if step >= 0 {
			ns := a.Ctx.Nodes[step]
			// Case A: affine recurrence (step is loop-invariant) -> {initS, +, step}
			if a.Ctx.IsLoopInvariant(step, loopID) {
				return a.Ctx.AddRec(loopID, []int32{initS, step}, nsw, nuw)
			}
			// Case B: coupled polynomial recurrence (step is itself an AddRec in loopID!)
			// phi_{k+1} = phi_k + {s0, +, s1, ...}_k  =>  phi = {initS, +, s0, +, s1, ...}!
			if ns.Kind == ScevAddRec && ns.LoopID == loopID {
				var ops [4]int32
				ops[0] = initS
				cnt := 1
				for i := uint8(0); i < ns.NumOps && cnt < 4; i++ {
					ops[cnt] = ns.Ops[i]
					cnt++
				}
				return a.Ctx.AddRec(loopID, ops[:cnt], nsw && ns.NSW, nuw && ns.NUW)
			}
		}
	}
	return initS
}
