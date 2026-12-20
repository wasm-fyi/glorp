package main

var gAsm Assembler

func mix64(h, x uint64) uint64 {
	h ^= x
	h *= 0x100000001b3
	h ^= h >> 33
	h *= 0xff51afd7ed558ccd
	h ^= h >> 33
	return h
}

func bytesEq(got []byte, exp []byte) bool {
	if len(got) != len(exp) {
		return false
	}
	for i := 0; i < len(got); i++ {
		if got[i] != exp[i] {
			return false
		}
	}
	return true
}

func verifyGoldenEncodings() bool {
	// 1. mov rax, rbx -> 48 89 D8
	gAsm.Reset()
	gAsm.MovRR(RAX, RBX)
	if !bytesEq(gAsm.Code[:gAsm.Len], []byte{0x48, 0x89, 0xD8}) {
		return false
	}

	// 2. mov r12, [rsp + 0x20] -> 4C 8B 64 24 20
	gAsm.Reset()
	gAsm.MovRM(R12, MemBaseDisp(RSP, 0x20))
	if !bytesEq(gAsm.Code[:gAsm.Len], []byte{0x4C, 0x8B, 0x64, 0x24, 0x20}) {
		return false
	}

	// 3. lea r13, [rbp] -> 4C 8D 6D 00
	gAsm.Reset()
	gAsm.Lea(R13, MemBaseDisp(RBP, 0))
	if !bytesEq(gAsm.Code[:gAsm.Len], []byte{0x4C, 0x8D, 0x6D, 0x00}) {
		return false
	}

	// 4. lea r12, [r13 + r14*8 + 0x100] -> 4F 8D A4 F5 00 01 00 00
	gAsm.Reset()
	gAsm.Lea(R12, MemSIB(R13, R14, 8, 0x100))
	if !bytesEq(gAsm.Code[:gAsm.Len], []byte{0x4F, 0x8D, 0xA4, 0xF5, 0x00, 0x01, 0x00, 0x00}) {
		return false
	}

	// 5. imul r9, r10, 7 -> 4D 6B CA 07
	gAsm.Reset()
	gAsm.ImulRRI(R9, R10, 7)
	if !bytesEq(gAsm.Code[:gAsm.Len], []byte{0x4D, 0x6B, 0xCA, 0x07}) {
		return false
	}

	return true
}

// Assemble a realistic JIT kernel with prologue, loop, SIB array indexing, helper call, RIP-rel LEA, and epilogue
func assembleJitKernel(seed uint64, unroll int32) {
	gAsm.Reset()
	lblHelper := gAsm.NewLabel()
	lblLoop := gAsm.NewLabel()
	lblSkip := gAsm.NewLabel()
	lblDone := gAsm.NewLabel()
	lblConstTable := gAsm.NewLabel()

	// Prologue
	gAsm.Push(RBP)
	gAsm.MovRR(RBP, RSP)
	gAsm.Push(R12)
	gAsm.Push(R13)
	gAsm.Push(R14)

	// Load RIP-relative constant table address into R12
	gAsm.Lea(R12, MemRipLabel(lblConstTable))
	gAsm.MovRI64(R13, seed)
	gAsm.XorRR(RAX, RAX)
	gAsm.MovRI32(RCX, 0)

	// Main loop
	gAsm.BindLabel(lblLoop)
	gAsm.CmpRR(RCX, RDI)
	gAsm.JccLabel(CC_GE, lblDone)

	for u := int32(0); u < unroll; u++ {
		reg := Reg(8 + (u & 3)) // R8..R11
		gAsm.MovRM(reg, MemSIB(RSI, RCX, 8, u*8))
		gAsm.ImulRRI(reg, reg, 13+(u*2))
		gAsm.AddRR(RAX, reg)
		gAsm.XorRR(RAX, R13)
		gAsm.MovMR(MemSIB(RDX, RCX, 8, u*8), RAX)
	}

	gAsm.CmpRI(RAX, 0)
	gAsm.JccLabel(CC_E, lblSkip)
	gAsm.CallLabel(lblHelper)
	gAsm.BindLabel(lblSkip)

	gAsm.AddRI(RCX, unroll)
	gAsm.JmpLabel(lblLoop)

	// Epilogue
	gAsm.BindLabel(lblDone)
	gAsm.Lea(R14, MemBaseDisp(R12, 16))
	gAsm.AddRR(RAX, R14)
	gAsm.Pop(R14)
	gAsm.Pop(R13)
	gAsm.Pop(R12)
	gAsm.Pop(RBP)
	gAsm.Ret()

	// Helper function
	gAsm.BindLabel(lblHelper)
	gAsm.ImulRR(RAX, R13)
	gAsm.AddRI(RAX, 0x5A5A)
	gAsm.Ret()

	// Target data label
	gAsm.BindLabel(lblConstTable)
	gAsm.MovRR(R10, R11)
	gAsm.Ret()
}

//go:wasmexport benchmark
func benchmark() uint64 {
	if !verifyGoldenEncodings() {
		return 0xDEAD0001
	}

	var digest uint64 = 0xcbf29ce484222325

	for trial := int32(0); trial < 32; trial++ {
		seed := uint64(0x9e3779b97f4a7c15) + uint64(trial)*uint64(0xbf58476d1ce4e5b9)
		unroll := int32(1 + (trial % 4))
		assembleJitKernel(seed, unroll)
		if !gAsm.PatchFixups() {
			return 0xDEAD0100 + uint64(trial)
		}
		decoded, ok := verifyDecodedStream(&gAsm)
		if !ok {
			return 0xDEAD0200 + uint64(trial)
		}

		for i := int32(0); i < gAsm.Len; i++ {
			digest = mix64(digest, uint64(gAsm.Code[i]))
		}
		digest = mix64(digest, uint64(decoded)|(uint64(gAsm.Len)<<16)|(uint64(gAsm.NumFixups)<<32))
	}

	return digest
}

func main() {}
