package main

func buildNetfilterVM() *NftVM {
	// Set 0: Blocked IPv4 addresses (e.g. 203.0.113.1..7)
	blockedIPs := NewNftSet(5)
	for i := uint32(1); i <= 7; i++ {
		blockedIPs.Insert(uint64(0xCB007100|i), 1)
	}

	// Set 1: Allowed TCP destination ports -> mapped service mark
	allowedPorts := NewNftSet(5)
	allowedPorts.Insert(22, 0x100)
	allowedPorts.Insert(80, 0x200)
	allowedPorts.Insert(443, 0x300)
	allowedPorts.Insert(8080, 0x400)

	// Set 2: (src_ip, dst_port) explicit allow-overrides
	tupleAllow := NewNftSet(5)
	tupleAllow.Insert((uint64(0x0A000105)<<32)|8080, 0x901)
	tupleAllow.Insert((uint64(0xC0A8010A)<<32)|22, 0x902)

	// Chain 0: input_filter
	inputChain := &NftChain{
		ID:            0,
		DefaultPolicy: NftDrop,
		Rules: []NftRule{
			// Rule 0: Drop invalid conntrack packets immediately
			{ID: 1, Exprs: []NftExpr{
				{Op: ExprCt, DstReg: 1},
				{Op: ExprCmp, SrcReg: 1, SubOp: uint8(CmpEq), Imm32: CtInvalid},
				{Op: ExprCounter},
				{Op: ExprImmediate, Imm32: uint32(NftDrop)},
			}},
			// Rule 1: Accept established/related flows
			{ID: 2, Exprs: []NftExpr{
				{Op: ExprCt, DstReg: 1},
				{Op: ExprRange, SrcReg: 1, Imm32: CtEstablished, Mask32: CtRelated},
				{Op: ExprCounter},
				{Op: ExprImmediate, SubOp: 1, Imm32: 0x010},
				{Op: ExprImmediate, Imm32: uint32(NftAccept)},
			}},
			// Rule 2: Drop packets from blocked IPv4 set
			{ID: 3, Exprs: []NftExpr{
				{Op: ExprPayload, Base: BaseNetworkHeader, Offset: 12, Len: 4, DstReg: 2},
				{Op: ExprLookup, SrcReg: 2, SetID: 0},
				{Op: ExprCounter},
				{Op: ExprImmediate, Imm32: uint32(NftDrop)},
			}},
			// Rule 3: Jump to tcp_services if L4Proto == TCP (6)
			{ID: 4, Exprs: []NftExpr{
				{Op: ExprMeta, SubOp: uint8(MetaL4Proto), DstReg: 3},
				{Op: ExprCmp, SrcReg: 3, SubOp: uint8(CmpEq), Imm32: 6},
				{Op: ExprImmediate, Imm32: uint32(NftJump), ChainID: 1},
			}},
			// Rule 4: Accept UDP from 10.0.0.0/16 subnet (CIDR mask check)
			{ID: 5, Exprs: []NftExpr{
				{Op: ExprMeta, SubOp: uint8(MetaL4Proto), DstReg: 3},
				{Op: ExprCmp, SrcReg: 3, SubOp: uint8(CmpEq), Imm32: 17},
				{Op: ExprPayload, Base: BaseNetworkHeader, Offset: 12, Len: 4, DstReg: 2},
				{Op: ExprBitwise, SrcReg: 2, DstReg: 4, Mask32: 0xFFFF0000, Xor32: 0},
				{Op: ExprCmp, SrcReg: 4, SubOp: uint8(CmpEq), Imm32: 0x0A000000},
				{Op: ExprCounter},
				{Op: ExprImmediate, Imm32: uint32(NftAccept)},
			}},
		},
	}

	// Chain 1: tcp_services
	tcpChain := &NftChain{
		ID:            1,
		DefaultPolicy: NftContinue,
		Rules: []NftRule{
			// Rule 0: Load src IP (reg 2) and dst port (reg 5); check tuple ACL first
			{ID: 10, Exprs: []NftExpr{
				{Op: ExprPayload, Base: BaseNetworkHeader, Offset: 12, Len: 4, DstReg: 2},
				{Op: ExprPayload, Base: BaseTransportHeader, Offset: 2, Len: 2, DstReg: 5},
				{Op: ExprLookup, SrcReg: 2, SrcReg2: 5, SubOp: 1, SetID: 2, DstReg: 6},
				{Op: ExprCounter},
				{Op: ExprImmediate, SubOp: 1, Imm32: 0x777},
				{Op: ExprImmediate, Imm32: uint32(NftAccept)},
			}},
			// Rule 1: Check allowed TCP service ports set and non-tiny packet length >= 64
			{ID: 11, Exprs: []NftExpr{
				{Op: ExprMeta, SubOp: uint8(MetaLen), DstReg: 7},
				{Op: ExprCmp, SrcReg: 7, SubOp: uint8(CmpGte), Imm32: 64},
				{Op: ExprPayload, Base: BaseTransportHeader, Offset: 2, Len: 2, DstReg: 5},
				{Op: ExprLookup, SrcReg: 5, SetID: 1, DstReg: 6},
				{Op: ExprCounter},
				{Op: ExprImmediate, SubOp: 1, Imm32: 0x200},
				{Op: ExprImmediate, Imm32: uint32(NftAccept)},
			}},
		},
	}

	return &NftVM{
		Chains: []*NftChain{inputChain, tcpChain},
		Sets:   []*NftSet{blockedIPs, allowedPorts, tupleAllow},
	}
}

func runNetfilter() uint64 {
	vm := buildNetfilterVM()
	var h uint64 = 14695981039346656037
	var verdictCounts [8]uint64

	for i := uint32(0); i < 256; i++ {
		pkt := synthPacket(i*13 + 7)
		v, mark, steps := vm.EvalChain(0, &pkt, 0)
		verdictCounts[uint32(v)&7]++
		h ^= uint64(v) | (uint64(mark) << 8) | (uint64(steps) << 24)
		h *= 1099511628211
	}

	for _, c := range verdictCounts {
		h ^= c * 0x9e3779b97f4a7c15
		h = (h << 11) | (h >> 53)
	}
	for _, ch := range vm.Chains {
		for _, r := range ch.Rules {
			for _, ex := range r.Exprs {
				if ex.Op == ExprCounter {
					h ^= ex.Packets ^ (ex.Bytes << 16)
					h *= 1099511628211
				}
			}
		}
	}
	return h
}

//export benchmark
func benchmark() uint64 {
	return runNetfilter()
}

func main() {}
