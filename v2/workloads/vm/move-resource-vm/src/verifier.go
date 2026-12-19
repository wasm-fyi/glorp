package main

type VerifyError uint8

const (
	VerifyOK VerifyError = iota
	ErrMissingCopyAbility
	ErrResourceNotDropped
	ErrDoubleMove
	ErrMoveWhileBorrowed
	ErrMutAliasViolation
	ErrMissingKeyAbility
	ErrMissingStoreAbility
	ErrStackUnderflow
	ErrTypeMismatch
	ErrInvalidTarget
	ErrInvalidFieldOrLocal
	ErrUnresolvedJoin
)

type LocalState uint8

const (
	LocalUninit LocalState = iota
	LocalAvail
	LocalMoved
)

type AbsLocal struct {
	State      LocalState
	ImmBorrows uint8
	MutBorrows uint8
}

type BorrowOrigin struct {
	Valid    bool
	IsLocal  bool
	LocalIdx uint16
	IsMut    bool
}

type AbsVal struct {
	Type   TypeTag
	Origin BorrowOrigin
}

type BlockAbsState struct {
	Visited bool
	Stack   []AbsVal
	Locals  []AbsLocal
}

func cloneBlockState(stack []AbsVal, locals []AbsLocal) BlockAbsState {
	s := make([]AbsVal, len(stack))
	copy(s, stack)
	l := make([]AbsLocal, len(locals))
	copy(l, locals)
	return BlockAbsState{Visited: true, Stack: s, Locals: l}
}

type verifierCtx struct {
	reg         *ModuleRegistry
	mod         *ModuleDef
	fn          *FunctionDef
	allLocals   []TypeTag
	nCode       int
	nLocals     int
	isLeader    []bool
	entryStates []BlockAbsState
	worklist    []int
	stack       []AbsVal
	locals      []AbsLocal
}

func (v *verifierCtx) pop() (AbsVal, VerifyError) {
	if len(v.stack) == 0 {
		return AbsVal{}, ErrStackUnderflow
	}
	top := v.stack[len(v.stack)-1]
	v.stack = v.stack[:len(v.stack)-1]
	return top, VerifyOK
}

func (v *verifierCtx) push(val AbsVal) {
	v.stack = append(v.stack, val)
}

func (v *verifierCtx) releaseBorrow(val AbsVal) {
	if val.Origin.Valid && val.Origin.IsLocal && int(val.Origin.LocalIdx) < len(v.locals) {
		loc := &v.locals[val.Origin.LocalIdx]
		if val.Origin.IsMut && loc.MutBorrows > 0 {
			loc.MutBorrows--
		} else if !val.Origin.IsMut && loc.ImmBorrows > 0 {
			loc.ImmBorrows--
		}
	}
}

func (v *verifierCtx) enqueue(tgt int) VerifyError {
	if tgt < 0 || tgt >= v.nCode {
		return ErrInvalidTarget
	}
	es := &v.entryStates[tgt]
	if !es.Visited {
		*es = cloneBlockState(v.stack, v.locals)
		v.worklist = append(v.worklist, tgt)
		return VerifyOK
	}
	if len(es.Stack) != len(v.stack) {
		return ErrUnresolvedJoin
	}
	for i := range v.stack {
		if !es.Stack[i].Type.Equals(v.stack[i].Type) {
			return ErrUnresolvedJoin
		}
	}
	changed := false
	for i := range v.locals {
		if es.Locals[i].State != v.locals[i].State && es.Locals[i].State == LocalAvail {
			es.Locals[i].State = v.locals[i].State
			changed = true
		}
		if v.locals[i].ImmBorrows > es.Locals[i].ImmBorrows {
			es.Locals[i].ImmBorrows = v.locals[i].ImmBorrows
			changed = true
		}
		if v.locals[i].MutBorrows > es.Locals[i].MutBorrows {
			es.Locals[i].MutBorrows = v.locals[i].MutBorrows
			changed = true
		}
	}
	if changed {
		v.worklist = append(v.worklist, tgt)
	}
	return VerifyOK
}

func VerifyModule(reg *ModuleRegistry, mod *ModuleDef) VerifyError {
	for _, sd := range mod.Structs {
		if (sd.Abilities & (AbilityKey | AbilityStore)) != 0 {
			for _, ft := range sd.Fields {
				if !reg.HasAbility(ft, AbilityStore) {
					return ErrMissingStoreAbility
				}
			}
		}
	}
	for i := range mod.Funcs {
		if err := VerifyFunction(reg, mod, &mod.Funcs[i]); err != VerifyOK {
			return err
		}
	}
	return VerifyOK
}

func VerifyFunction(reg *ModuleRegistry, mod *ModuleDef, fn *FunctionDef) VerifyError {
	nCode := len(fn.Code)
	if nCode == 0 {
		return ErrInvalidTarget
	}

	allLocals := fn.AllLocals()
	nLocals := len(allLocals)

	isLeader := make([]bool, nCode)
	isLeader[0] = true
	for pc, ins := range fn.Code {
		switch ins.Op {
		case OpBrTrue, OpBrFalse, OpBranch:
			tgt := int(ins.ArgU16)
			if tgt >= nCode {
				return ErrInvalidTarget
			}
			isLeader[tgt] = true
			if ins.Op != OpBranch && pc+1 < nCode {
				isLeader[pc+1] = true
			}
		}
	}

	entryStates := make([]BlockAbsState, nCode)
	initLocals := make([]AbsLocal, nLocals)
	for i := range fn.Params {
		initLocals[i].State = LocalAvail
	}
	entryStates[0] = cloneBlockState(nil, initLocals)

	ctx := verifierCtx{
		reg:         reg,
		mod:         mod,
		fn:          fn,
		allLocals:   allLocals,
		nCode:       nCode,
		nLocals:     nLocals,
		isLeader:    isLeader,
		entryStates: entryStates,
		worklist:    []int{0},
	}

	for len(ctx.worklist) > 0 {
		startPC := ctx.worklist[len(ctx.worklist)-1]
		ctx.worklist = ctx.worklist[:len(ctx.worklist)-1]

		st := cloneBlockState(ctx.entryStates[startPC].Stack, ctx.entryStates[startPC].Locals)
		ctx.stack = st.Stack
		ctx.locals = st.Locals

		for pc := startPC; pc < nCode; pc++ {
			if pc > startPC && ctx.isLeader[pc] {
				if err := ctx.enqueue(pc); err != VerifyOK {
					return err
				}
				break
			}
			ins := fn.Code[pc]
			done, err := ctx.stepInstr(ins)
			if err != VerifyOK {
				return err
			}
			if done {
				break
			}
		}
	}
	return VerifyOK
}

func (v *verifierCtx) stepInstr(ins Instr) (bool, VerifyError) {
	switch ins.Op {
	case OpLdU64:
		v.push(AbsVal{Type: TypeU64()})
	case OpLdTrue, OpLdFalse:
		v.push(AbsVal{Type: TypeBool()})
	case OpLdAddr:
		v.push(AbsVal{Type: TypeAddress()})
	case OpPop:
		val, err := v.pop()
		if err != VerifyOK {
			return false, err
		}
		v.releaseBorrow(val)
		if !v.reg.HasAbility(val.Type, AbilityDrop) {
			return false, ErrResourceNotDropped
		}
	case OpCopyLoc:
		idx := int(ins.ArgU16)
		if idx >= v.nLocals {
			return false, ErrInvalidFieldOrLocal
		}
		if v.locals[idx].State != LocalAvail {
			return false, ErrDoubleMove
		}
		if v.locals[idx].MutBorrows > 0 {
			return false, ErrMutAliasViolation
		}
		if !v.reg.HasAbility(v.allLocals[idx], AbilityCopy) {
			return false, ErrMissingCopyAbility
		}
		v.push(AbsVal{Type: v.allLocals[idx]})
	case OpMoveLoc:
		idx := int(ins.ArgU16)
		if idx >= v.nLocals {
			return false, ErrInvalidFieldOrLocal
		}
		if v.locals[idx].State != LocalAvail {
			return false, ErrDoubleMove
		}
		if v.locals[idx].ImmBorrows > 0 || v.locals[idx].MutBorrows > 0 {
			return false, ErrMoveWhileBorrowed
		}
		v.locals[idx].State = LocalMoved
		v.push(AbsVal{Type: v.allLocals[idx]})
	case OpStLoc:
		idx := int(ins.ArgU16)
		if idx >= v.nLocals {
			return false, ErrInvalidFieldOrLocal
		}
		val, err := v.pop()
		if err != VerifyOK {
			return false, err
		}
		if !val.Type.Equals(v.allLocals[idx]) {
			return false, ErrTypeMismatch
		}
		if v.locals[idx].ImmBorrows > 0 || v.locals[idx].MutBorrows > 0 {
			return false, ErrMoveWhileBorrowed
		}
		if v.locals[idx].State == LocalAvail && !v.reg.HasAbility(v.allLocals[idx], AbilityDrop) {
			return false, ErrResourceNotDropped
		}
		v.locals[idx].State = LocalAvail
	case OpImmBorrowLoc:
		idx := int(ins.ArgU16)
		if idx >= v.nLocals {
			return false, ErrInvalidFieldOrLocal
		}
		if v.locals[idx].State != LocalAvail {
			return false, ErrDoubleMove
		}
		if v.locals[idx].MutBorrows > 0 {
			return false, ErrMutAliasViolation
		}
		v.locals[idx].ImmBorrows++
		v.push(AbsVal{
			Type:   TypeImmRef(v.allLocals[idx]),
			Origin: BorrowOrigin{Valid: true, IsLocal: true, LocalIdx: uint16(idx), IsMut: false},
		})
	case OpMutBorrowLoc:
		idx := int(ins.ArgU16)
		if idx >= v.nLocals {
			return false, ErrInvalidFieldOrLocal
		}
		if v.locals[idx].State != LocalAvail {
			return false, ErrDoubleMove
		}
		if v.locals[idx].ImmBorrows > 0 || v.locals[idx].MutBorrows > 0 {
			return false, ErrMutAliasViolation
		}
		v.locals[idx].MutBorrows++
		v.push(AbsVal{
			Type:   TypeMutRef(v.allLocals[idx]),
			Origin: BorrowOrigin{Valid: true, IsLocal: true, LocalIdx: uint16(idx), IsMut: true},
		})
	case OpPack:
		sd, ok := v.reg.GetStruct(v.mod.ID, ins.ArgU16)
		if !ok {
			return false, ErrInvalidFieldOrLocal
		}
		nF := len(sd.Fields)
		if len(v.stack) < nF {
			return false, ErrStackUnderflow
		}
		base := len(v.stack) - nF
		for fi := 0; fi < nF; fi++ {
			if !v.stack[base+fi].Type.Equals(sd.Fields[fi]) {
				return false, ErrTypeMismatch
			}
		}
		v.stack = v.stack[:base]
		v.push(AbsVal{Type: TypeStruct(v.mod.ID, sd.ID)})
	case OpUnpack:
		sd, ok := v.reg.GetStruct(v.mod.ID, ins.ArgU16)
		if !ok {
			return false, ErrInvalidFieldOrLocal
		}
		val, err := v.pop()
		if err != VerifyOK {
			return false, err
		}
		if !val.Type.Equals(TypeStruct(v.mod.ID, sd.ID)) {
			return false, ErrTypeMismatch
		}
		for _, ft := range sd.Fields {
			v.push(AbsVal{Type: ft})
		}
	case OpImmBorrowField, OpMutBorrowField:
		refVal, err := v.pop()
		if err != VerifyOK {
			return false, err
		}
		if !refVal.Type.IsRef() || refVal.Type.Inner == nil || refVal.Type.Inner.Kind != KindStruct {
			return false, ErrTypeMismatch
		}
		if ins.Op == OpMutBorrowField && refVal.Type.Kind != KindMutRef {
			return false, ErrTypeMismatch
		}
		sd, ok := v.reg.GetStruct(refVal.Type.Inner.ModuleID, refVal.Type.Inner.StructID)
		if !ok || int(ins.ArgU16) >= len(sd.Fields) {
			return false, ErrInvalidFieldOrLocal
		}
		ft := sd.Fields[ins.ArgU16]
		outTy := TypeImmRef(ft)
		if ins.Op == OpMutBorrowField {
			outTy = TypeMutRef(ft)
		}
		v.push(AbsVal{Type: outTy, Origin: refVal.Origin})
	case OpReadRef:
		refVal, err := v.pop()
		if err != VerifyOK {
			return false, err
		}
		if !refVal.Type.IsRef() || refVal.Type.Inner == nil {
			return false, ErrTypeMismatch
		}
		v.releaseBorrow(refVal)
		if !v.reg.HasAbility(*refVal.Type.Inner, AbilityCopy) {
			return false, ErrMissingCopyAbility
		}
		v.push(AbsVal{Type: *refVal.Type.Inner})
	case OpWriteRef:
		refVal, err := v.pop()
		if err != VerifyOK {
			return false, err
		}
		val, err := v.pop()
		if err != VerifyOK {
			return false, err
		}
		if refVal.Type.Kind != KindMutRef || refVal.Type.Inner == nil {
			return false, ErrTypeMismatch
		}
		if !val.Type.Equals(*refVal.Type.Inner) {
			return false, ErrTypeMismatch
		}
		v.releaseBorrow(refVal)
		if !v.reg.HasAbility(*refVal.Type.Inner, AbilityDrop) {
			return false, ErrResourceNotDropped
		}
	case OpFreezeRef:
		refVal, err := v.pop()
		if err != VerifyOK {
			return false, err
		}
		if refVal.Type.Kind != KindMutRef || refVal.Type.Inner == nil {
			return false, ErrTypeMismatch
		}
		origin := refVal.Origin
		if origin.Valid && origin.IsLocal && origin.IsMut && int(origin.LocalIdx) < len(v.locals) {
			if v.locals[origin.LocalIdx].MutBorrows > 0 {
				v.locals[origin.LocalIdx].MutBorrows--
			}
			v.locals[origin.LocalIdx].ImmBorrows++
			origin.IsMut = false
		}
		v.push(AbsVal{Type: TypeImmRef(*refVal.Type.Inner), Origin: origin})
	case OpMoveTo:
		resVal, err := v.pop()
		if err != VerifyOK {
			return false, err
		}
		sigVal, err := v.pop()
		if err != VerifyOK {
			return false, err
		}
		if sigVal.Type.Kind != KindSigner || resVal.Type.Kind != KindStruct {
			return false, ErrTypeMismatch
		}
		if resVal.Type.ModuleID != v.mod.ID || resVal.Type.StructID != ins.ArgU16 {
			return false, ErrTypeMismatch
		}
		if !v.reg.HasAbility(resVal.Type, AbilityKey) {
			return false, ErrMissingKeyAbility
		}
	case OpMoveFrom:
		addrVal, err := v.pop()
		if err != VerifyOK {
			return false, err
		}
		if addrVal.Type.Kind != KindAddress {
			return false, ErrTypeMismatch
		}
		ty := TypeStruct(v.mod.ID, ins.ArgU16)
		if !v.reg.HasAbility(ty, AbilityKey) {
			return false, ErrMissingKeyAbility
		}
		v.push(AbsVal{Type: ty})
	case OpBorrowGlobal, OpBorrowGlobalMut:
		addrVal, err := v.pop()
		if err != VerifyOK {
			return false, err
		}
		if addrVal.Type.Kind != KindAddress {
			return false, ErrTypeMismatch
		}
		ty := TypeStruct(v.mod.ID, ins.ArgU16)
		if !v.reg.HasAbility(ty, AbilityKey) {
			return false, ErrMissingKeyAbility
		}
		if ins.Op == OpBorrowGlobalMut {
			v.push(AbsVal{Type: TypeMutRef(ty)})
		} else {
			v.push(AbsVal{Type: TypeImmRef(ty)})
		}
	case OpExists:
		addrVal, err := v.pop()
		if err != VerifyOK {
			return false, err
		}
		if addrVal.Type.Kind != KindAddress {
			return false, ErrTypeMismatch
		}
		ty := TypeStruct(v.mod.ID, ins.ArgU16)
		if !v.reg.HasAbility(ty, AbilityKey) {
			return false, ErrMissingKeyAbility
		}
		v.push(AbsVal{Type: TypeBool()})
	case OpAdd, OpSub, OpMul, OpDiv, OpMod:
		rhs, err := v.pop()
		if err != VerifyOK {
			return false, err
		}
		lhs, err := v.pop()
		if err != VerifyOK {
			return false, err
		}
		if lhs.Type.Kind != KindU64 || rhs.Type.Kind != KindU64 {
			return false, ErrTypeMismatch
		}
		v.push(AbsVal{Type: TypeU64()})
	case OpLt, OpGt:
		rhs, err := v.pop()
		if err != VerifyOK {
			return false, err
		}
		lhs, err := v.pop()
		if err != VerifyOK {
			return false, err
		}
		if lhs.Type.Kind != KindU64 || rhs.Type.Kind != KindU64 {
			return false, ErrTypeMismatch
		}
		v.push(AbsVal{Type: TypeBool()})
	case OpEq, OpNeq:
		rhs, err := v.pop()
		if err != VerifyOK {
			return false, err
		}
		lhs, err := v.pop()
		if err != VerifyOK {
			return false, err
		}
		if !lhs.Type.Equals(rhs.Type) || !v.reg.HasAbility(lhs.Type, AbilityDrop) {
			return false, ErrTypeMismatch
		}
		v.push(AbsVal{Type: TypeBool()})
	case OpAnd, OpOr:
		rhs, err := v.pop()
		if err != VerifyOK {
			return false, err
		}
		lhs, err := v.pop()
		if err != VerifyOK {
			return false, err
		}
		if lhs.Type.Kind != KindBool || rhs.Type.Kind != KindBool {
			return false, ErrTypeMismatch
		}
		v.push(AbsVal{Type: TypeBool()})
	case OpNot:
		val, err := v.pop()
		if err != VerifyOK {
			return false, err
		}
		if val.Type.Kind != KindBool {
			return false, ErrTypeMismatch
		}
		v.push(AbsVal{Type: TypeBool()})
	case OpBrTrue, OpBrFalse:
		val, err := v.pop()
		if err != VerifyOK {
			return false, err
		}
		if val.Type.Kind != KindBool {
			return false, ErrTypeMismatch
		}
		if err := v.enqueue(int(ins.ArgU16)); err != VerifyOK {
			return false, err
		}
	case OpBranch:
		if err := v.enqueue(int(ins.ArgU16)); err != VerifyOK {
			return false, err
		}
		return true, VerifyOK
	case OpCall:
		callee, ok := v.reg.GetFunc(ins.ArgU16, ins.ArgU16B)
		if !ok {
			return false, ErrInvalidTarget
		}
		nP := len(callee.Params)
		if len(v.stack) < nP {
			return false, ErrStackUnderflow
		}
		base := len(v.stack) - nP
		for pi := 0; pi < nP; pi++ {
			if !v.stack[base+pi].Type.Equals(callee.Params[pi]) {
				return false, ErrTypeMismatch
			}
			v.releaseBorrow(v.stack[base+pi])
		}
		v.stack = v.stack[:base]
		for _, rt := range callee.Returns {
			v.push(AbsVal{Type: rt})
		}
	case OpRet:
		if len(v.stack) != len(v.fn.Returns) {
			return false, ErrStackUnderflow
		}
		for ri, rt := range v.fn.Returns {
			if !v.stack[ri].Type.Equals(rt) {
				return false, ErrTypeMismatch
			}
		}
		for li, stLoc := range v.locals {
			if stLoc.State == LocalAvail && !v.reg.HasAbility(v.allLocals[li], AbilityDrop) {
				return false, ErrResourceNotDropped
			}
		}
		return true, VerifyOK
	case OpAbort:
		_, err := v.pop()
		if err != VerifyOK {
			return false, err
		}
		return true, VerifyOK
	}
	return false, VerifyOK
}
