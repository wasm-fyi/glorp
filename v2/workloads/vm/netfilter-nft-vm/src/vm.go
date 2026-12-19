package main

import "encoding/binary"

type NftVM struct {
	Chains []*NftChain
	Sets   []*NftSet
	Regs   [16]uint32
}

type exprHandler func(vm *NftVM, p *Packet, e *NftExpr) (Verdict, bool)

var exprDispatch = [9]exprHandler{
	ExprMeta:      handleMeta,
	ExprPayload:   handlePayload,
	ExprBitwise:   handleBitwise,
	ExprCmp:       handleCmp,
	ExprRange:     handleRange,
	ExprLookup:    handleLookup,
	ExprCounter:   handleCounter,
	ExprCt:        handleCt,
	ExprImmediate: handleImmediate,
}

func handleMeta(vm *NftVM, p *Packet, e *NftExpr) (Verdict, bool) {
	var v uint32
	switch MetaKey(e.SubOp) {
	case MetaLen:
		v = p.Len
	case MetaProtocol:
		v = uint32(p.Proto)
	case MetaIif:
		v = p.Iif
	case MetaMark:
		v = p.Mark
	case MetaL4Proto:
		v = uint32(p.Data[9])
	}
	vm.Regs[e.DstReg&15] = v
	return NftContinue, true
}

func handlePayload(vm *NftVM, p *Packet, e *NftExpr) (Verdict, bool) {
	off := uint32(e.Offset)
	if e.Base == BaseTransportHeader {
		off += uint32(p.L4Off)
	}
	if off+uint32(e.Len) > uint32(len(p.Data)) {
		return NftBreak, false
	}
	var v uint32
	switch e.Len {
	case 1:
		v = uint32(p.Data[off])
	case 2:
		v = uint32(binary.BigEndian.Uint16(p.Data[off : off+2]))
	case 4:
		v = binary.BigEndian.Uint32(p.Data[off : off+4])
	default:
		return NftBreak, false
	}
	vm.Regs[e.DstReg&15] = v
	return NftContinue, true
}

func handleBitwise(vm *NftVM, p *Packet, e *NftExpr) (Verdict, bool) {
	src := vm.Regs[e.SrcReg&15]
	vm.Regs[e.DstReg&15] = (src & e.Mask32) ^ e.Xor32
	return NftContinue, true
}

func handleCmp(vm *NftVM, p *Packet, e *NftExpr) (Verdict, bool) {
	val := vm.Regs[e.SrcReg&15]
	ok := false
	switch CmpOp(e.SubOp) {
	case CmpEq:
		ok = val == e.Imm32
	case CmpNeq:
		ok = val != e.Imm32
	case CmpLt:
		ok = val < e.Imm32
	case CmpLte:
		ok = val <= e.Imm32
	case CmpGt:
		ok = val > e.Imm32
	case CmpGte:
		ok = val >= e.Imm32
	}
	if !ok {
		return NftBreak, false
	}
	return NftContinue, true
}

func handleRange(vm *NftVM, p *Packet, e *NftExpr) (Verdict, bool) {
	val := vm.Regs[e.SrcReg&15]
	inRange := val >= e.Imm32 && val <= e.Mask32
	if e.Invert {
		inRange = !inRange
	}
	if !inRange {
		return NftBreak, false
	}
	return NftContinue, true
}

func handleLookup(vm *NftVM, p *Packet, e *NftExpr) (Verdict, bool) {
	if int(e.SetID) >= len(vm.Sets) {
		return NftBreak, false
	}
	set := vm.Sets[e.SetID]
	var key uint64
	if e.SubOp == 1 {
		// 64-bit tuple (src_reg << 32) | src_reg2
		key = (uint64(vm.Regs[e.SrcReg&15]) << 32) | uint64(vm.Regs[e.SrcReg2&15])
	} else {
		key = uint64(vm.Regs[e.SrcReg&15])
	}
	val, found := set.Lookup(key)
	if e.Invert {
		found = !found
	}
	if !found {
		return NftBreak, false
	}
	if e.DstReg != 0 {
		vm.Regs[e.DstReg&15] = val
	}
	return NftContinue, true
}

func handleCounter(vm *NftVM, p *Packet, e *NftExpr) (Verdict, bool) {
	e.Packets++
	e.Bytes += uint64(p.Len)
	return NftContinue, true
}

func handleCt(vm *NftVM, p *Packet, e *NftExpr) (Verdict, bool) {
	vm.Regs[e.DstReg&15] = p.CtState
	return NftContinue, true
}

func handleImmediate(vm *NftVM, p *Packet, e *NftExpr) (Verdict, bool) {
	if e.SubOp == 1 {
		p.Mark = e.Imm32
		return NftContinue, true
	}
	vm.Regs[0] = e.Imm32
	return Verdict(e.Imm32), true
}

func (vm *NftVM) EvalChain(chainID uint8, p *Packet, depth int) (Verdict, uint32, uint32) {
	if depth > 8 || int(chainID) >= len(vm.Chains) {
		return NftDrop, p.Mark, 1
	}
	ch := vm.Chains[chainID]
	var steps uint32
	for ri := range ch.Rules {
		rule := &ch.Rules[ri]
		vm.Regs[0] = uint32(NftContinue)
		var jumpTarget uint8
		verdict := NftContinue

		for ei := range rule.Exprs {
			steps++
			ex := &rule.Exprs[ei]
			fn := exprDispatch[ex.Op]
			v, cont := fn(vm, p, ex)
			if !cont || v == NftBreak {
				verdict = NftBreak
				break
			}
			if v == NftJump || v == NftGoto {
				jumpTarget = ex.ChainID
				verdict = v
				break
			}
			if v == NftAccept || v == NftDrop || v == NftQueue {
				verdict = v
				break
			}
		}

		switch verdict {
		case NftAccept, NftDrop, NftQueue:
			return verdict, p.Mark, steps
		case NftJump:
			subV, subMark, subSteps := vm.EvalChain(jumpTarget, p, depth+1)
			steps += subSteps
			p.Mark = subMark
			if subV == NftAccept || subV == NftDrop || subV == NftQueue {
				return subV, p.Mark, steps
			}
		case NftGoto:
			subV, subMark, subSteps := vm.EvalChain(jumpTarget, p, depth+1)
			steps += subSteps
			return subV, subMark, steps
		}
	}
	return ch.DefaultPolicy, p.Mark, steps
}
