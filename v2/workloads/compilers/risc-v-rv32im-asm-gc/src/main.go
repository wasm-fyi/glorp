package main

var gAsm Assembler

func readU32LE(b []byte) uint32 {
	return uint32(b[0]) | (uint32(b[1]) << 8) | (uint32(b[2]) << 16) | (uint32(b[3]) << 24)
}

func verifyKAT() bool {
	const katSrc = `
	add x1, x2, x3
	addi sp, sp, -16
	sw ra, 12(sp)
	lw ra, 12(sp)
	beq a0, zero, target
	mul a0, a1, a2
target:
	jal ra, done
done:
	ret
`
	if !gAsm.Assemble(katSrc, 0x1000) {
		return false
	}
	if gAsm.OutLen != 8*4 {
		return false
	}
	if readU32LE(gAsm.Out[0:4]) != 0x003100b3 { // add x1, x2, x3
		return false
	}
	if readU32LE(gAsm.Out[4:8]) != 0xff010113 { // addi sp, sp, -16
		return false
	}
	if readU32LE(gAsm.Out[8:12]) != 0x00112623 { // sw ra, 12(sp)
		return false
	}
	if readU32LE(gAsm.Out[12:16]) != 0x00c12083 { // lw ra, 12(sp)
		return false
	}
	if readU32LE(gAsm.Out[16:20]) != 0x00050463 { // beq a0, zero, +8
		return false
	}
	if readU32LE(gAsm.Out[20:24]) != 0x02c58533 { // mul a0, a1, a2
		return false
	}
	// %hi/%lo signed carry boundary test: 0x12345800 -> hi=0x12346, lo=-2048
	hi, lo := splitHiLo(0x12345800)
	if hi != 0x12346 || lo != -2048 || uint32(int32(hi<<12)+lo) != 0x12345800 {
		return false
	}
	return true
}

var rvPrograms = [...]string{
	// Program 0: Iterative Fibonacci with stack frame & M-extension checksum
	`
.equ LIMIT, 24
.text
fib_main:
	addi sp, sp, -16
	sw ra, 12(sp)
	sw s0, 8(sp)
	li a0, LIMIT
	call fib_iter
	li t0, 0x12345800
	mul a0, a0, t0
	lw s0, 8(sp)
	lw ra, 12(sp)
	addi sp, sp, 16
	ret
fib_iter:
	li t0, 0
	li t1, 1
	li t2, 0
fib_loop:
	bge t2, a0, fib_done
	add t3, t0, t1
	mv t0, t1
	mv t1, t3
	addi t2, t2, 1
	j fib_loop
fib_done:
	mv a0, t0
	ret
`,
	// Program 1: Tableless CRC-32 / bitwise polynomial reducer
	`
.equ POLY, 0x04c11db7
.text
crc32_buf:
	li t0, -1
	li t1, 0
outer_loop:
	bge t1, a1, crc_end
	add t2, a0, t1
	lbu t3, 0(t2)
	slli t3, t3, 24
	xor t0, t0, t3
	li t4, 0
	li t5, 8
inner_loop:
	bge t4, t5, next_byte
	bltz t0, poly_xor
	slli t0, t0, 1
	j bit_step
poly_xor:
	slli t0, t0, 1
	lui t6, %hi(poly_const)
	lw t6, %lo(poly_const)(t6)
	xor t0, t0, t6
bit_step:
	addi t4, t4, 1
	j inner_loop
next_byte:
	addi t1, t1, 1
	j outer_loop
crc_end:
	not a0, t0
	ret
.data
poly_const:
	.word 0x04c11db7
`,
	// Program 2: Integer matrix dot-product & division normalizer (RV32IM)
	`
.text
mat_dot_norm:
	addi sp, sp, -16
	sw ra, 12(sp)
	sw s0, 8(sp)
	sw s1, 4(sp)
	li s0, 0
	li s1, 0
dot_loop:
	bge s1, a2, dot_finish
	slli t0, s1, 2
	add t1, a0, t0
	add t2, a1, t0
	lw t3, 0(t1)
	lw t4, 0(t2)
	mul t5, t3, t4
	mulh t6, t3, t4
	xor t5, t5, t6
	add s0, s0, t5
	addi s1, s1, 1
	j dot_loop
dot_finish:
	li t0, 97
	div a0, s0, t0
	rem t1, s0, t0
	add a0, a0, t1
	lw s1, 4(sp)
	lw s0, 8(sp)
	lw ra, 12(sp)
	addi sp, sp, 16
	ret
`,
	// Program 3: %hi/%lo data table loader, branches, and pseudo-ops
	`
.text
dispatch_entry:
	la s0, jump_lut
	li t0, 0
	li t1, 4
	li s1, 0x9e3779b9
loop_hdr:
	bge t0, t1, exit_disp
	slli t2, t0, 2
	add t3, s0, t2
	lw t4, 0(t3)
	beqz t4, skip_item
	sltu t5, t4, s1
	seqz t6, t5
	snez t2, t4
	add s1, s1, t4
	xor s1, s1, t6
	sub s1, s1, t2
skip_item:
	addi t0, t0, 1
	j loop_hdr
exit_disp:
	mv a0, s1
	neg a1, s1
	xor a0, a0, a1
	ret
.data
jump_lut:
	.word 0x100, 0x240, 0x0, 0x480
`,
}

func fnv1a(h uint64, b []byte) uint64 {
	for i := 0; i < len(b); i++ {
		h ^= uint64(b[i])
		h *= 1099511628211
	}
	return h
}

//go:wasmexport benchmark
func benchmark() uint64 {
	if !verifyKAT() {
		return 0xDEAD0001
	}

	var acc uint64 = 14695981039346656037
	for round := 0; round < 8; round++ {
		baseAddr := uint32(0x00010000 + round*0x2000)
		for p := 0; p < len(rvPrograms); p++ {
			if !gAsm.Assemble(rvPrograms[p], baseAddr) {
				return 0xDEAD0002 + uint64(p)
			}
			acc = fnv1a(acc, gAsm.Out[:gAsm.OutLen])
			acc ^= uint64(gAsm.NumLine)
			acc *= 1099511628211
		}
	}
	return acc
}
