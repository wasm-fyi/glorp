import bytecode

# Program 1: Horner polynomial + saturating float-to-int clamping (OP_F2I_SAT)
# Evaluates P(x) = ((2.75*x - 1.5)*x + 0.875)*x + c over 200 samples,
# clamping extreme values via saturating float-to-int!
proc buildHornerSatProgram*(vm: ptr TrampolineVM) =
  resetVmState(vm)
  vm.fconsts[0] = 2.75
  vm.fconsts[1] = -1.5
  vm.fconsts[2] = 0.875
  vm.fconsts[3] = 0.0625
  vm.fconsts[4] = 1e12  # deliberately triggers saturation on large step!

  # r0 = acc, r1 = i, r2 = N (200), r3 = tmp, r4 = const_190
  emit(vm, OP_LOAD_I, 0, 0, 0, 0)     # r0 = 0
  emit(vm, OP_LOAD_I, 1, 0, 0, 0)     # r1 = 0
  emit(vm, OP_LOAD_I, 2, 0, 0, 200)   # r2 = 200
  emit(vm, OP_LOAD_I, 4, 0, 0, 190)   # r4 = 190
  emit(vm, OP_LOAD_F, 1, 0, 0, 0)     # f1 = 2.75
  emit(vm, OP_LOAD_F, 2, 0, 0, 1)     # f2 = -1.5
  emit(vm, OP_LOAD_F, 3, 0, 0, 2)     # f3 = 0.875
  emit(vm, OP_LOAD_F, 4, 0, 0, 3)     # f4 = 0.0625
  emit(vm, OP_LOAD_F, 5, 0, 0, 4)     # f5 = 1e12

  let loopPc = int32(vm.code_len)
  emit(vm, OP_I2F, 0, 1)              # f0 = double(r1)
  emit(vm, OP_MUL_F, 0, 0, 4)         # f0 = r1 * 0.0625
  emit(vm, OP_MUL_F, 6, 1, 0)         # f6 = 2.75 * x
  emit(vm, OP_ADD_F, 6, 6, 2)         # f6 += -1.5
  emit(vm, OP_MUL_F, 6, 6, 0)         # f6 *= x
  emit(vm, OP_ADD_F, 6, 6, 3)         # f6 += 0.875
  emit(vm, OP_BR_LT, 1, 4, 0, loopPc + 8)
  emit(vm, OP_MUL_F, 6, 6, 5)         # scale by 1e12 when i >= 190 to exercise saturation!
  # Target loopPc + 8:
  emit(vm, OP_F2I_SAT, 3, 6)          # r3 = sat_f64_to_i32(f6)
  emit(vm, OP_XOR_I, 0, 0, 3)         # r0 ^= r3
  emit(vm, OP_ADD_I, 0, 0, 3)         # r0 += r3
  emit(vm, OP_ADD_IMM, 1, 0, 0, 1)    # r1 += 1 (fusible with BR_LT!)
  emit(vm, OP_BR_LT, 1, 2, 0, loopPc)
  emit(vm, OP_HALT)

# Program 2: Recursive Fibonacci + array memoization + insertion sort
proc buildFibSortProgram*(vm: ptr TrampolineVM) =
  resetVmState(vm)
  # main: fill mem[0..32] using fib(i % 14 + 3) ^ (i * 17), then insertion sort ascending
  emit(vm, OP_LOAD_I, 3, 0, 0, 0)     # 0: r3 = i = 0
  emit(vm, OP_LOAD_I, 4, 0, 0, 32)    # 1: r4 = N = 32
  emit(vm, OP_LOAD_I, 5, 0, 0, 15)    # 2: r5 = mask 15
  emit(vm, OP_LOAD_I, 6, 0, 0, 3)     # 3: r6 = 3
  emit(vm, OP_LOAD_I, 7, 0, 0, 17)    # 4: r7 = 17

  let fillLoop = int32(vm.code_len)   # 5
  # arg = (i & 15) + 3 -> use div/mul for mod 14
  emit(vm, OP_LOAD_I, 8, 0, 0, 14)    # r8 = 14
  emit(vm, OP_DIV_I, 9, 3, 8)         # r9 = i / 14
  emit(vm, OP_MUL_I, 9, 9, 8)         # r9 = (i / 14) * 14
  emit(vm, OP_SUB_I, 9, 3, 9)         # r9 = i % 14
  emit(vm, OP_ADD_I, 9, 9, 6)         # r9 = (i % 14) + 3
  let callPatch = emit(vm, OP_CALL, 9, 0, 0, 0) # fib(r9) -> r0
  emit(vm, OP_MUL_I, 10, 3, 7)        # r10 = i * 17
  emit(vm, OP_XOR_I, 0, 0, 10)        # r0 ^= i * 17
  emit(vm, OP_ARR_ST, 0, 3, 0, 0)     # mem[i] = r0
  emit(vm, OP_ADD_IMM, 3, 0, 0, 1)
  emit(vm, OP_BR_LT, 3, 4, 0, fillLoop)

  # Sum sorted-or-hashed array mem[0..32] after simple bubble pass
  emit(vm, OP_LOAD_I, 3, 0, 0, 0)     # outer i = 0
  let sortOuter = int32(vm.code_len)
  emit(vm, OP_LOAD_I, 11, 0, 0, 0)    # inner j = 0
  emit(vm, OP_LOAD_I, 12, 0, 0, 31)   # limit = 31
  let sortInner = int32(vm.code_len)
  emit(vm, OP_ARR_LD, 13, 11, 0, 0)   # r13 = mem[j]
  emit(vm, OP_ARR_LD, 14, 11, 0, 1)   # r14 = mem[j+1]
  let skipSwap = int32(vm.code_len)
  emit(vm, OP_BR_LT, 13, 14, 0, skipSwap + 3)
  emit(vm, OP_ARR_ST, 14, 11, 0, 0)   # mem[j] = r14
  emit(vm, OP_ARR_ST, 13, 11, 0, 1)   # mem[j+1] = r13
  # skipSwap + 3:
  emit(vm, OP_ADD_IMM, 11, 0, 0, 1)
  emit(vm, OP_BR_LT, 11, 12, 0, sortInner)
  emit(vm, OP_ADD_IMM, 3, 0, 0, 1)
  emit(vm, OP_BR_LT, 3, 4, 0, sortOuter)

  # Compute weighted checksum in r0
  emit(vm, OP_LOAD_I, 0, 0, 0, 0)
  emit(vm, OP_LOAD_I, 3, 0, 0, 0)
  let sumLoop = int32(vm.code_len)
  emit(vm, OP_ARR_LD, 13, 3, 0, 0)
  emit(vm, OP_ADD_IMM, 14, 0, 0, 0)
  emit(vm, OP_MOV, 14, 3)
  emit(vm, OP_ADD_IMM, 14, 0, 0, 1)
  emit(vm, OP_MUL_I, 13, 13, 14)
  emit(vm, OP_ADD_I, 0, 0, 13)
  emit(vm, OP_ADD_IMM, 3, 0, 0, 1)
  emit(vm, OP_BR_LT, 3, 4, 0, sumLoop)
  emit(vm, OP_HALT)

  # Recursive fib(r1): if r1 < 2 return r1; else fib(r1-1) + fib(r1-2)
  let fibEntry = int32(vm.code_len)
  vm.code[callPatch].imm = fibEntry
  emit(vm, OP_LOAD_I, 20, 0, 0, 2)
  let basePatch = emit(vm, OP_BR_LT, 1, 20, 0, 0)
  emit(vm, OP_MOV, 2, 1)              # r2 = n (saved across CALL!)
  emit(vm, OP_ADD_IMM, 2, 0, 0, -1)   # r2 = n - 1
  emit(vm, OP_CALL, 2, 0, 0, fibEntry)
  emit(vm, OP_MOV, 2, 0)              # r2 = fib(n-1)
  emit(vm, OP_ADD_IMM, 1, 0, 0, -2)   # r1 = n - 2
  emit(vm, OP_CALL, 1, 0, 0, fibEntry)
  emit(vm, OP_ADD_I, 0, 2, 0)         # r0 = fib(n-1) + fib(n-2)
  emit(vm, OP_RET, 0)
  let fibBase = int32(vm.code_len)
  vm.code[basePatch].imm = fibBase
  emit(vm, OP_RET, 1)
