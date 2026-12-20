package main

var (
	gIR    FunctionIR
	gLive  LivenessCtx
	gAlloc Allocator
)

func fnv1a64(h, v uint64) uint64 {
	h ^= v
	h *= 1099511628211
	return h
}

func verifyKAT() bool {
	gIR.Reset()
	gIR.NumBlocks = 1
	gIR.NumVRegs = 6
	gIR.Blocks[0] = BasicBlock{InsnStart: 0, InsnCount: 13}

	for v := 0; v < 6; v++ {
		gIR.Insns[v] = IRInsn{Op: OpLoad, Dst: int16(v), Src1: -1, Src2: -1}
	}
	gIR.Insns[6] = IRInsn{Op: OpCall, Dst: -1, Src1: 0, Src2: 1, Clobber: 0x000F}
	for v := 0; v < 6; v++ {
		gIR.Insns[7+v] = IRInsn{Op: OpAlu, Dst: int16(v), Src1: int16(v), Src2: int16((v + 1) % 6)}
	}
	gIR.NumInsns = 13
	gIR.ComputeRPO()

	BuildIntervals(&gIR, &gLive, &gAlloc.Intervals, &gAlloc.NumIntervals, &gAlloc.Fixed)
	st := gAlloc.Run(4)
	if !st.Valid {
		return false
	}
	if st.Spills == 0 || st.Splits == 0 || st.SpillSlots == 0 {
		return false
	}
	return true
}

//go:wasmexport benchmark
func benchmark() uint64 {
	if !verifyKAT() {
		return 0xDEAD0001
	}

	var acc uint64 = 14695981039346656037
	regCounts := [3]int{6, 8, 12}

	for fnIdx := 0; fnIdx < 20; fnIdx++ {
		numBlocks := 24 + ((fnIdx * 7) % 48)
		numVRegs := 32 + ((fnIdx * 19) % 96)
		GenerateFunction(&gIR, numBlocks, numVRegs, 0x20261200+uint64(fnIdx)*7919)

		for kIdx := 0; kIdx < len(regCounts); kIdx++ {
			k := regCounts[kIdx]
			BuildIntervals(&gIR, &gLive, &gAlloc.Intervals, &gAlloc.NumIntervals, &gAlloc.Fixed)
			st := gAlloc.Run(k)
			if !st.Valid {
				return 0xDEAD0002 + uint64(fnIdx*10+kIdx)
			}

			acc = fnv1a64(acc, uint64(st.AssignedRegs))
			acc = fnv1a64(acc, uint64(st.Spills))
			acc = fnv1a64(acc, uint64(st.Splits))
			acc = fnv1a64(acc, uint64(st.SpillSlots))

			for i := 0; i < gAlloc.NumIntervals; i++ {
				iv := &gAlloc.Intervals[i]
				if iv.NumRanges == 0 {
					continue
				}
				packed := (uint64(uint32(iv.VReg)) << 48) |
					(uint64(uint32(iv.PhysReg)&0xFF) << 40) |
					(uint64(uint32(iv.SpillSlot)&0xFFFF) << 24) |
					((uint64(uint32(iv.Start())) << 12) ^ uint64(uint32(iv.End())))
				acc = fnv1a64(acc, packed)
			}
		}
	}

	return acc
}
