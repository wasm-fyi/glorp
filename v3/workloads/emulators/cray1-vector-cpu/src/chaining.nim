# Cray-1 Functional-Unit Chaining Scheduler & Execution Engine
# Models authentic Cray-1 chain-slot issue, missed chain stalls, 16-bank memory
# conflict timing, and dispatches vector kernels through Wasm 3.0 tail-call/relaxed-SIMD.

import cray_arch

proc cray_exec_vec_op_tail*(
  opCode: int32,
  dst: ptr uint64,
  srcA: ptr uint64,
  srcB: ptr uint64,
  scalarOrVm: uint64,
  vl: int32,
  aux: int32,
  outAux: ptr uint64
): uint64 {.importc, cdecl.}

proc unitLatency(u: CrayFuncUnit): uint32 {.inline.} =
  case u
  of fuControl: 1'u32
  of fuVAdd: 3'u32
  of fuVShift: 4'u32
  of fuVLogical: 2'u32
  of fuFpMul: 7'u32
  of fuMem: 6'u32

proc maxU32(a, b: uint32): uint32 {.inline.} =
  if a >= b: a else: b

# Wait for a source vector register, allowing Cray-1 chaining at chainSlot if eligible
proc resolveVecSrc(cpu: var CrayCpu, reg: int, consumerUnit: CrayFuncUnit, earliest: uint32): uint32 =
  let writer = cpu.vWriterUnit[reg]
  if writer < 0:
    return earliest
  let chainAt = cpu.vChainReady[reg]
  let fullAt = cpu.vFullReady[reg]
  if earliest >= fullAt:
    return earliest

  # Cray-1 Chaining Rule:
  # - Different functional unit, hasn't already chained this vector, and consumer
  #   arrives at or before chain-slot window (chainAt + 1): chain directly at chainAt!
  if int(writer) != ord(consumerUnit) and cpu.vChainedUsed[reg] == 0'u8 and earliest <= chainAt + 2'u32:
    let chainedIssue = maxU32(earliest, chainAt)
    cpu.vChainedUsed[reg] = 1'u8
    cpu.chainedIssues += 1'u64
    return chainedIssue
  else:
    # Missed chain slot or same functional unit -> wait for full vector drain
    if earliest < fullAt:
      cpu.missedChainStalls += 1'u64
    return maxU32(earliest, fullAt)

# Schedule a vector instruction on `unit` reading `srcV1`, `srcV2` (-1 if unused) and writing `dstV` (-1 if unused)
proc scheduleVecOp(
  cpu: var CrayCpu,
  unit: CrayFuncUnit,
  srcV1, srcV2, dstV: int,
  extraBankCycles: uint32 = 0'u32
): uint32 =
  let uIdx = ord(unit)
  let vlU = uint32(cpu.vl)
  var issue = maxU32(cpu.currentCycle + 1'u32, cpu.unitState[uIdx].busyUntil)

  if srcV1 >= 0:
    issue = resolveVecSrc(cpu, srcV1, unit, issue)
  if srcV2 >= 0 and srcV2 != srcV1:
    issue = resolveVecSrc(cpu, srcV2, unit, issue)
  if dstV >= 0:
    # Write-after-read / write-after-write hazard on destination V-register
    issue = maxU32(issue, cpu.vFullReady[dstV])

  let lat = unitLatency(unit)
  let chainSlot = issue + lat
  let fullDone = chainSlot + vlU + extraBankCycles

  cpu.unitState[uIdx].busyUntil = issue + vlU + 1'u32 + extraBankCycles
  cpu.unitState[uIdx].lastDestV = int8(dstV)

  if dstV >= 0:
    cpu.vChainReady[dstV] = chainSlot
    cpu.vFullReady[dstV] = fullDone
    cpu.vWriterUnit[dstV] = int8(uIdx)
    cpu.vChainedUsed[dstV] = 0'u8

  cpu.currentCycle = issue
  cpu.totalVecElements += uint64(cpu.vl)
  return fullDone

proc modelBankConflicts(cpu: var CrayCpu, baseAddr, stride: int32, issueCycle: uint32): uint32 =
  var extra = 0'u32
  for k in 0 ..< cpu.vl:
    let wordAddr = (baseAddr + k * stride) and CRAY_MEM_MASK
    let bank = wordAddr and (CRAY_NUM_BANKS - 1)
    let accessCycle = issueCycle + uint32(k)
    if cpu.bankBusyUntil[bank] > accessCycle:
      cpu.bankConflicts += 1'u64
      extra += 1'u32
      cpu.bankBusyUntil[bank] = cpu.bankBusyUntil[bank] + 4'u32
    else:
      cpu.bankBusyUntil[bank] = accessCycle + 4'u32
  return extra

proc runCrayProgram*(cpu: var CrayCpu, prog: ptr UncheckedArray[CrayInsn], progLen: int32, maxSteps: int32 = 200000) =
  cpu.pc = 0'i32
  var steps = 0'i32
  var dummyAux = 0'u64

  while cpu.pc >= 0 and cpu.pc < progLen and steps < maxSteps:
    let insn = prog[cpu.pc]
    steps += 1'i32
    cpu.totalInsns += 1'u64

    case insn.op
    of opHalt:
      break
    of opSetA:
      cpu.a[insn.dst] = insn.imm
      cpu.currentCycle += 1'u32
      cpu.pc += 1'i32
    of opAddA:
      cpu.a[insn.dst] = cpu.a[insn.src1] + cpu.a[insn.src2]
      cpu.currentCycle += 1'u32
      cpu.pc += 1'i32
    of opSetVL:
      var v = cpu.a[insn.src1]
      if v <= 0: v = 64'i32
      if v > 64: v = 64'i32
      cpu.vl = v
      cpu.currentCycle += 1'u32
      cpu.pc += 1'i32
    of opStoreB:
      cpu.b[insn.imm and 63] = cpu.a[insn.src1]
      cpu.currentCycle += 1'u32
      cpu.pc += 1'i32
    of opLoadB:
      cpu.a[insn.dst] = cpu.b[insn.imm and 63]
      cpu.currentCycle += 1'u32
      cpu.pc += 1'i32
    of opSetS:
      cpu.s[insn.dst] = uint64(int64(insn.imm))
      cpu.currentCycle += 1'u32
      cpu.pc += 1'i32
    of opAddS:
      cpu.s[insn.dst] = cpu.s[insn.src1] + cpu.s[insn.src2]
      cpu.currentCycle += 1'u32
      cpu.pc += 1'i32
    of opMulS:
      cpu.s[insn.dst] = uint64(int64(cpu.s[insn.src1]) * int64(cpu.s[insn.src2]))
      cpu.currentCycle += 2'u32
      cpu.pc += 1'i32
    of opStoreT:
      cpu.t[insn.imm and 63] = cpu.s[insn.src1]
      cpu.currentCycle += 1'u32
      cpu.pc += 1'i32
    of opLoadT:
      cpu.s[insn.dst] = cpu.t[insn.imm and 63]
      cpu.currentCycle += 1'u32
      cpu.pc += 1'i32

    of opVLoadStride:
      let base = cpu.a[insn.src1]
      let stride = cpu.a[insn.src2]
      let extra = modelBankConflicts(cpu, base, stride, cpu.currentCycle + 6'u32)
      discard scheduleVecOp(cpu, fuMem, -1, -1, int(insn.dst), extra)
      for k in 0 ..< cpu.vl:
        let addrW = (base + k * stride) and CRAY_MEM_MASK
        cpu.v[insn.dst][k] = cpu.mem[addrW]
      cpu.pc += 1'i32

    of opVStoreStride:
      let base = cpu.a[insn.src1]
      let stride = cpu.a[insn.src2]
      let extra = modelBankConflicts(cpu, base, stride, cpu.currentCycle + 6'u32)
      discard scheduleVecOp(cpu, fuMem, int(insn.dst), -1, -1, extra)
      for k in 0 ..< cpu.vl:
        let addrW = (base + k * stride) and CRAY_MEM_MASK
        cpu.mem[addrW] = cpu.v[insn.dst][k]
      cpu.pc += 1'i32

    of opVGatherIdx:
      let base = cpu.a[insn.src1]
      discard scheduleVecOp(cpu, fuMem, int(insn.src2), -1, int(insn.dst), 2'u32)
      for k in 0 ..< cpu.vl:
        let idx = int32(int64(cpu.v[insn.src2][k]))
        let addrW = (base + idx) and CRAY_MEM_MASK
        let bank = addrW and (CRAY_NUM_BANKS - 1)
        if cpu.bankBusyUntil[bank] > cpu.currentCycle + uint32(k):
          cpu.bankConflicts += 1'u64
        cpu.bankBusyUntil[bank] = cpu.currentCycle + uint32(k) + 4'u32
        cpu.v[insn.dst][k] = cpu.mem[addrW]
      cpu.pc += 1'i32

    of opVScatterIdx:
      let base = cpu.a[insn.src1]
      discard scheduleVecOp(cpu, fuMem, int(insn.dst), int(insn.src2), -1, 2'u32)
      for k in 0 ..< cpu.vl:
        let idx = int32(int64(cpu.v[insn.src2][k]))
        let addrW = (base + idx) and CRAY_MEM_MASK
        cpu.mem[addrW] = cpu.v[insn.dst][k]
      cpu.pc += 1'i32

    of opVAdd:
      discard scheduleVecOp(cpu, fuVAdd, int(insn.src1), int(insn.src2), int(insn.dst))
      discard cray_exec_vec_op_tail(
        CRAY_VOP_ADD,
        addr cpu.v[insn.dst][0],
        addr cpu.v[insn.src1][0],
        addr cpu.v[insn.src2][0],
        0'u64, cpu.vl, 0'i32, addr dummyAux
      )
      cpu.pc += 1'i32

    of opVSub:
      discard scheduleVecOp(cpu, fuVAdd, int(insn.src1), int(insn.src2), int(insn.dst))
      discard cray_exec_vec_op_tail(
        CRAY_VOP_SUB,
        addr cpu.v[insn.dst][0],
        addr cpu.v[insn.src1][0],
        addr cpu.v[insn.src2][0],
        0'u64, cpu.vl, 0'i32, addr dummyAux
      )
      cpu.pc += 1'i32

    of opVMaddS:
      discard scheduleVecOp(cpu, fuFpMul, int(insn.src1), int(insn.src2), int(insn.dst))
      discard cray_exec_vec_op_tail(
        CRAY_VOP_MADD_FMA,
        addr cpu.v[insn.dst][0],
        addr cpu.v[insn.src1][0],
        addr cpu.v[insn.src2][0],
        cpu.s[insn.imm and 7], cpu.vl, 0'i32, addr dummyAux
      )
      cpu.pc += 1'i32

    of opVShiftL:
      discard scheduleVecOp(cpu, fuVShift, int(insn.src1), -1, int(insn.dst))
      discard cray_exec_vec_op_tail(
        CRAY_VOP_SHIFT,
        addr cpu.v[insn.dst][0],
        addr cpu.v[insn.src1][0],
        addr cpu.v[insn.src1][0],
        uint64(cpu.a[insn.src2] and 63), cpu.vl, 0'i32, addr dummyAux
      )
      cpu.pc += 1'i32

    of opVShiftR:
      discard scheduleVecOp(cpu, fuVShift, int(insn.src1), -1, int(insn.dst))
      discard cray_exec_vec_op_tail(
        CRAY_VOP_SHIFT,
        addr cpu.v[insn.dst][0],
        addr cpu.v[insn.src1][0],
        addr cpu.v[insn.src1][0],
        uint64(cpu.a[insn.src2] and 63), cpu.vl, 1'i32, addr dummyAux
      )
      cpu.pc += 1'i32

    of opVAnd:
      discard scheduleVecOp(cpu, fuVLogical, int(insn.src1), int(insn.src2), int(insn.dst))
      discard cray_exec_vec_op_tail(
        CRAY_VOP_AND,
        addr cpu.v[insn.dst][0],
        addr cpu.v[insn.src1][0],
        addr cpu.v[insn.src2][0],
        0'u64, cpu.vl, 0'i32, addr dummyAux
      )
      cpu.pc += 1'i32

    of opVXor:
      discard scheduleVecOp(cpu, fuVLogical, int(insn.src1), int(insn.src2), int(insn.dst))
      discard cray_exec_vec_op_tail(
        CRAY_VOP_XOR,
        addr cpu.v[insn.dst][0],
        addr cpu.v[insn.src1][0],
        addr cpu.v[insn.src2][0],
        0'u64, cpu.vl, 0'i32, addr dummyAux
      )
      cpu.pc += 1'i32

    of opVTestGtS:
      discard scheduleVecOp(cpu, fuVLogical, int(insn.src1), -1, -1)
      let thresh = int64(cpu.s[insn.src2])
      var mask = 0'u64
      for k in 0 ..< cpu.vl:
        if int64(cpu.v[insn.src1][k]) > thresh:
          mask = mask or (1'u64 shl k)
      cpu.vm = mask
      cpu.pc += 1'i32

    of opVMerge:
      discard scheduleVecOp(cpu, fuVLogical, int(insn.src1), int(insn.src2), int(insn.dst))
      discard cray_exec_vec_op_tail(
        CRAY_VOP_MERGE,
        addr cpu.v[insn.dst][0],
        addr cpu.v[insn.src1][0],
        addr cpu.v[insn.src2][0],
        cpu.vm, cpu.vl, 0'i32, addr dummyAux
      )
      cpu.pc += 1'i32

    of opVCompress:
      discard scheduleVecOp(cpu, fuVShift, int(insn.src1), -1, int(insn.dst))
      var cnt = 0'u64
      discard cray_exec_vec_op_tail(
        CRAY_VOP_COMPRESS,
        addr cpu.v[insn.dst][0],
        addr cpu.v[insn.src1][0],
        addr cpu.v[insn.src1][0],
        cpu.vm, cpu.vl, 0'i32, addr cnt
      )
      cpu.a[insn.src2] = int32(cnt)
      cpu.pc += 1'i32

    of opVIota:
      discard scheduleVecOp(cpu, fuVShift, -1, -1, int(insn.dst))
      var cnt = 0'u64
      for k in 0 ..< cpu.vl:
        cpu.v[insn.dst][k] = cnt
        if ((cpu.vm shr k) and 1'u64) != 0'u64:
          cnt += 1'u64
      cpu.pc += 1'i32

    of opVReduceSum:
      discard scheduleVecOp(cpu, fuVAdd, int(insn.src1), -1, -1)
      var acc = 0'i64
      for k in 0 ..< cpu.vl:
        acc += int64(cpu.v[insn.src1][k])
      cpu.s[insn.dst] = uint64(acc)
      cpu.pc += 1'i32

    of opAddMemS:
      let addrW = cpu.a[insn.src1] and CRAY_MEM_MASK
      cpu.mem[addrW] = uint64(int64(cpu.mem[addrW]) + int64(cpu.s[insn.src2]))
      cpu.currentCycle += 6'u32
      cpu.pc += 1'i32

    of opBranchZ:
      cpu.currentCycle += 1'u32
      if cpu.a[insn.dst] == 0'i32:
        cpu.pc = insn.imm
      else:
        cpu.pc += 1'i32

    of opLoopDecNZ:
      cpu.a[insn.dst] -= 1'i32
      cpu.currentCycle += 1'u32
      if cpu.a[insn.dst] > 0'i32:
        cpu.pc = insn.imm
      else:
        cpu.pc += 1'i32

  # Drain all pending vector writes at program end
  var maxCycle = cpu.currentCycle
  for r in 0 ..< CRAY_NUM_VREGS:
    if cpu.vFullReady[r] > maxCycle:
      maxCycle = cpu.vFullReady[r]
  cpu.totalCycles = uint64(maxCycle)
