package main

type Verdict uint32

const (
	NftContinue Verdict = iota
	NftBreak
	NftJump
	NftGoto
	NftAccept
	NftDrop
	NftQueue
)

type ExprOp uint8

const (
	ExprMeta ExprOp = iota
	ExprPayload
	ExprBitwise
	ExprCmp
	ExprRange
	ExprLookup
	ExprCounter
	ExprCt
	ExprImmediate
)

type PayloadBase uint8

const (
	BaseNetworkHeader PayloadBase = iota
	BaseTransportHeader
)

type MetaKey uint8

const (
	MetaLen MetaKey = iota
	MetaProtocol
	MetaIif
	MetaMark
	MetaL4Proto
)

type CmpOp uint8

const (
	CmpEq CmpOp = iota
	CmpNeq
	CmpLt
	CmpLte
	CmpGt
	CmpGte
)

type NftExpr struct {
	Op       ExprOp
	DstReg   uint8
	SrcReg   uint8
	SrcReg2  uint8
	Base     PayloadBase
	Offset   uint8
	Len      uint8
	SubOp    uint8
	Invert   bool
	SetID    uint8
	ChainID  uint8
	Imm32    uint32
	Mask32   uint32
	Xor32    uint32
	Packets  uint64
	Bytes    uint64
}

type NftRule struct {
	ID    uint16
	Exprs []NftExpr
}

type NftChain struct {
	ID            uint8
	DefaultPolicy Verdict
	Rules         []NftRule
}
