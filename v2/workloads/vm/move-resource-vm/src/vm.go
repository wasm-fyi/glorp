package main

type ExecStatus uint8

const (
	ExecOK ExecStatus = iota
	ExecAbort
	ExecResourceError
	ExecGasExhausted
	ExecTypeError
)

type VM struct {
	Reg       *ModuleRegistry
	Storage   *GlobalStorage
	GasLimit  uint64
	GasUsed   uint64
	AbortCode uint64
}

func NewVM(reg *ModuleRegistry, gs *GlobalStorage, gasLimit uint64) *VM {
	return &VM{
		Reg:      reg,
		Storage:  gs,
		GasLimit: gasLimit,
	}
}

func (vm *VM) Execute(modID, funcID uint16, args []Value) ([]Value, ExecStatus) {
	defer vm.Storage.ReleaseAllBorrows()
	return vm.execCall(modID, funcID, args, 0)
}

func (vm *VM) execCall(modID, funcID uint16, args []Value, depth int) ([]Value, ExecStatus) {
	if depth > 64 {
		return nil, ExecGasExhausted
	}
	fn, ok := vm.Reg.GetFunc(modID, funcID)
	if !ok {
		return nil, ExecTypeError
	}
	locals := make([]Value, len(fn.Params)+len(fn.Locals))
	copy(locals, args)

	stack := make([]Value, 0, 16)
	pop := func() Value {
		v := stack[len(stack)-1]
		stack = stack[:len(stack)-1]
		return v
	}
	push := func(v Value) {
		stack = append(stack, v)
	}

	pc := 0
	for pc < len(fn.Code) {
		vm.GasUsed++
		if vm.GasUsed > vm.GasLimit {
			return nil, ExecGasExhausted
		}
		ins := fn.Code[pc]
		switch ins.Op {
		case OpLdU64:
			push(Value{Kind: KindU64, U64: ins.ArgU64})
		case OpLdTrue:
			push(Value{Kind: KindBool, Bool: true})
		case OpLdFalse:
			push(Value{Kind: KindBool, Bool: false})
		case OpLdAddr:
			push(Value{Kind: KindAddress, Addr: ins.ArgU64})
		case OpPop:
			_ = pop()
		case OpCopyLoc:
			push(locals[ins.ArgU16].Clone())
		case OpMoveLoc:
			v := locals[ins.ArgU16]
			locals[ins.ArgU16] = Value{}
			push(v)
		case OpStLoc:
			locals[ins.ArgU16] = pop()
		case OpImmBorrowLoc:
			push(Value{Kind: KindImmRef, RefSlot: &locals[ins.ArgU16]})
		case OpMutBorrowLoc:
			push(Value{Kind: KindMutRef, RefSlot: &locals[ins.ArgU16]})
		case OpPack:
			sd, _ := vm.Reg.GetStruct(modID, ins.ArgU16)
			nF := len(sd.Fields)
			fields := make([]Value, nF)
			base := len(stack) - nF
			copy(fields, stack[base:])
			stack = stack[:base]
			push(Value{Kind: KindStruct, ModID: modID, StructID: sd.ID, Fields: fields})
		case OpUnpack:
			v := pop()
			for _, f := range v.Fields {
				push(f)
			}
		case OpImmBorrowField:
			ref := pop()
			push(Value{Kind: KindImmRef, RefSlot: &ref.RefSlot.Fields[ins.ArgU16]})
		case OpMutBorrowField:
			ref := pop()
			push(Value{Kind: KindMutRef, RefSlot: &ref.RefSlot.Fields[ins.ArgU16]})
		case OpReadRef:
			ref := pop()
			push(ref.RefSlot.Clone())
		case OpWriteRef:
			ref := pop()
			val := pop()
			*ref.RefSlot = val
		case OpFreezeRef:
			ref := pop()
			push(Value{Kind: KindImmRef, RefSlot: ref.RefSlot})
		case OpMoveTo:
			res := pop()
			sig := pop()
			if !vm.Storage.MoveTo(sig.Addr, modID, ins.ArgU16, res) {
				return nil, ExecResourceError
			}
		case OpMoveFrom:
			addr := pop()
			val, ok := vm.Storage.MoveFrom(addr.Addr, modID, ins.ArgU16)
			if !ok {
				return nil, ExecResourceError
			}
			push(val)
		case OpBorrowGlobal:
			addr := pop()
			ptr, ok := vm.Storage.Borrow(addr.Addr, modID, ins.ArgU16, false)
			if !ok {
				return nil, ExecResourceError
			}
			push(Value{Kind: KindImmRef, RefSlot: ptr})
		case OpBorrowGlobalMut:
			addr := pop()
			ptr, ok := vm.Storage.Borrow(addr.Addr, modID, ins.ArgU16, true)
			if !ok {
				return nil, ExecResourceError
			}
			push(Value{Kind: KindMutRef, RefSlot: ptr})
		case OpExists:
			addr := pop()
			push(Value{Kind: KindBool, Bool: vm.Storage.Exists(addr.Addr, modID, ins.ArgU16)})
		case OpAdd:
			r, l := pop(), pop()
			push(Value{Kind: KindU64, U64: l.U64 + r.U64})
		case OpSub:
			r, l := pop(), pop()
			if l.U64 < r.U64 {
				return nil, ExecAbort
			}
			push(Value{Kind: KindU64, U64: l.U64 - r.U64})
		case OpMul:
			r, l := pop(), pop()
			push(Value{Kind: KindU64, U64: l.U64 * r.U64})
		case OpDiv:
			r, l := pop(), pop()
			if r.U64 == 0 {
				return nil, ExecAbort
			}
			push(Value{Kind: KindU64, U64: l.U64 / r.U64})
		case OpMod:
			r, l := pop(), pop()
			if r.U64 == 0 {
				return nil, ExecAbort
			}
			push(Value{Kind: KindU64, U64: l.U64 % r.U64})
		case OpEq:
			r, l := pop(), pop()
			push(Value{Kind: KindBool, Bool: l.U64 == r.U64 && l.Bool == r.Bool && l.Addr == r.Addr})
		case OpNeq:
			r, l := pop(), pop()
			push(Value{Kind: KindBool, Bool: !(l.U64 == r.U64 && l.Bool == r.Bool && l.Addr == r.Addr)})
		case OpLt:
			r, l := pop(), pop()
			push(Value{Kind: KindBool, Bool: l.U64 < r.U64})
		case OpGt:
			r, l := pop(), pop()
			push(Value{Kind: KindBool, Bool: l.U64 > r.U64})
		case OpAnd:
			r, l := pop(), pop()
			push(Value{Kind: KindBool, Bool: l.Bool && r.Bool})
		case OpOr:
			r, l := pop(), pop()
			push(Value{Kind: KindBool, Bool: l.Bool || r.Bool})
		case OpNot:
			v := pop()
			push(Value{Kind: KindBool, Bool: !v.Bool})
		case OpBrTrue:
			v := pop()
			if v.Bool {
				pc = int(ins.ArgU16)
				continue
			}
		case OpBrFalse:
			v := pop()
			if !v.Bool {
				pc = int(ins.ArgU16)
				continue
			}
		case OpBranch:
			pc = int(ins.ArgU16)
			continue
		case OpCall:
			callee, ok := vm.Reg.GetFunc(ins.ArgU16, ins.ArgU16B)
			if !ok {
				return nil, ExecTypeError
			}
			nP := len(callee.Params)
			callArgs := make([]Value, nP)
			base := len(stack) - nP
			copy(callArgs, stack[base:])
			stack = stack[:base]
			rets, st := vm.execCall(ins.ArgU16, ins.ArgU16B, callArgs, depth+1)
			if st != ExecOK {
				return nil, st
			}
			for _, rv := range rets {
				push(rv)
			}
		case OpRet:
			return stack, ExecOK
		case OpAbort:
			v := pop()
			vm.AbortCode = v.U64
			return nil, ExecAbort
		}
		pc++
	}
	return stack, ExecOK
}
