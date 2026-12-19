package main

type Opcode uint8

const (
	OpLdU64 Opcode = iota
	OpLdTrue
	OpLdFalse
	OpLdAddr
	OpPop
	OpCopyLoc
	OpMoveLoc
	OpStLoc
	OpImmBorrowLoc
	OpMutBorrowLoc
	OpPack
	OpUnpack
	OpImmBorrowField
	OpMutBorrowField
	OpReadRef
	OpWriteRef
	OpFreezeRef
	OpMoveTo
	OpMoveFrom
	OpBorrowGlobal
	OpBorrowGlobalMut
	OpExists
	OpAdd
	OpSub
	OpMul
	OpDiv
	OpMod
	OpEq
	OpNeq
	OpLt
	OpGt
	OpAnd
	OpOr
	OpNot
	OpBrTrue
	OpBrFalse
	OpBranch
	OpCall
	OpRet
	OpAbort
)

type Instr struct {
	Op       Opcode
	ArgU16   uint16
	ArgU16B  uint16
	ArgI32   int32
	ArgU64   uint64
}

type FunctionDef struct {
	ID      uint16
	Name    string
	Params  []TypeTag
	Locals  []TypeTag // non-param locals; full local frame is Params ++ Locals
	Returns []TypeTag
	Code    []Instr
}

func (f *FunctionDef) AllLocals() []TypeTag {
	all := make([]TypeTag, 0, len(f.Params)+len(f.Locals))
	all = append(all, f.Params...)
	all = append(all, f.Locals...)
	return all
}
