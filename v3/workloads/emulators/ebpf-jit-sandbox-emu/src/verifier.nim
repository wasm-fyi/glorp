# Linux eBPF Static CFG DAG & Abstract-Interpretation Verifier
# Models:
#   - Pass 1: Opcode, R10 write-protection, LD_IMM64 pairing, jump target bounds
#   - Pass 2: 3-color CFG DFS cycle detection (rejects backward edges / loops)
#   - Pass 3: Bounded path-sensitive abstract interpretation:
#       * Register type lattice (NOT_INIT, SCALAR, PTR_TO_CTX, PTR_TO_STACK,
#         PTR_TO_PACKET, PTR_TO_PACKET_END, PTR_TO_MAP_VALUE_OR_NULL, PTR_TO_MAP_VALUE)
#       * tnum (tristate bitmask: value + unknown mask) & smin/smax/umin/umax bounds
#       * Packet bounds proof via (pkt + off > pkt_end) branch refinement
#       * Map-lookup NULL check refinement (R0 == 0 vs R0 != 0)
#       * 512-byte stack alignment, bounds [-512..-1], and uninit read checks
#       * Division by zero rejection

import ebpf_isa

type
  VerifyError* = enum
    verOk = 0
    verEmpty
    verTooManyInsns
    verInvalidOpcode
    verInvalidReg
    verWriteR10
    verJumpOutOfBounds
    verJumpIntoLdImm64
    verNoExit
    verCfgCycle
    verUninitReg
    verStackOob
    verStackUnaligned
    verStackUninitRead
    verPktOob
    verMapNullDeref
    verDivByZero
    verInvalidHelper
    verStateExplosion

  RegKind* = enum
    rkNotInit = 0
    rkScalar
    rkPtrToCtx
    rkPtrToStack
    rkPtrToPkt
    rkPtrToPktEnd
    rkPtrToMapValOrNull
    rkPtrToMapVal
    rkConstMapPtr

  RegState* = object
    kind*: RegKind
    off*: int32
    pktRange*: int32
    id*: uint16
    smin*: int64
    smax*: int64
    umin*: uint64
    umax*: uint64
    tnumVal*: uint64
    tnumMask*: uint64

  StackSlotKind* = enum
    skInvalid = 0
    skMisc
    skZero

  VerifierState* = object
    pc*: int32
    regs*: array[BPF_MAX_REGS, RegState]
    stackSlots*: array[64, StackSlotKind]
    nextId*: uint16

  VerifyReport* = object
    err*: VerifyError
    errPc*: int32
    insnsWalked*: uint32
    maxStates*: uint32
    cyclesChecked*: uint32

const
  MAX_VERIFY_STATES = 64

proc initScalarKnown(v: int64): RegState {.inline.} =
  let uv = cast[uint64](v)
  RegState(
    kind: rkScalar,
    off: 0'i32,
    pktRange: 0'i32,
    id: 0'u16,
    smin: v,
    smax: v,
    umin: uv,
    umax: uv,
    tnumVal: uv,
    tnumMask: 0'u64
  )

proc initScalarUnknown(): RegState {.inline.} =
  RegState(
    kind: rkScalar,
    off: 0'i32,
    pktRange: 0'i32,
    id: 0'u16,
    smin: low(int64),
    smax: high(int64),
    umin: 0'u64,
    umax: high(uint64),
    tnumVal: 0'u64,
    tnumMask: high(uint64)
  )

proc initEntryState(): VerifierState =
  for i in 0 ..< BPF_MAX_REGS:
    result.regs[i] = RegState(kind: rkNotInit, smin: low(int64), smax: high(int64), umax: high(uint64), tnumMask: high(uint64))
  for s in 0 ..< 64:
    result.stackSlots[s] = skInvalid
  # R1 = PTR_TO_CTX (xdp_md), R10 = PTR_TO_STACK (off = 0, top of 512B stack)
  result.regs[1] = RegState(kind: rkPtrToCtx, off: 0'i32, id: 1'u16)
  result.regs[10] = RegState(kind: rkPtrToStack, off: 0'i32, id: 2'u16)
  result.pc = 0'i32
  result.nextId = 3'u16

# Tristate number (tnum) arithmetic helpers
proc tnumAdd(av, am, bv, bm: uint64): tuple[v, m: uint64] {.inline.} =
  let sm = am + bm
  let sv = av + bv
  let sigma = sm + sv
  let chi = sigma xor sv
  let mu = chi or am or bm
  result = (sv and (not mu), mu)

proc tnumAnd(av, am, bv, bm: uint64): tuple[v, m: uint64] {.inline.} =
  let alpha = av or am
  let beta = bv or bm
  let v = av and bv
  result = (v, alpha and beta and (not v))

proc isLdImm64(insn: BpfInsn): bool {.inline.} =
  insnClass(insn.code) == BPF_LD and insnSize(insn.code) == BPF_DW and insnMode(insn.code) == BPF_IMM

proc checkPass1AndCfg(
  insns: ptr UncheckedArray[BpfInsn],
  count: int32,
  report: var VerifyReport
): bool =
  if count <= 0'i32:
    report.err = verEmpty
    return false
  if count > int32(BPF_MAX_INSNS):
    report.err = verTooManyInsns
    return false

  var isImmHi: array[BPF_MAX_INSNS, uint8]
  var hasExit = false
  var i = 0'i32
  while i < count:
    let insn = insns[i]
    let d = dstReg(insn)
    let s = srcReg(insn)
    if d >= BPF_MAX_REGS or s >= BPF_MAX_REGS:
      report.err = verInvalidReg
      report.errPc = i
      return false

    let cls = insnClass(insn.code)
    let op = insnOp(insn.code)

    # Check R10 read-only invariant on all instructions that write dst
    if d == 10 and cls in {BPF_LD, BPF_LDX, BPF_ALU, BPF_ALU64}:
      report.err = verWriteR10
      report.errPc = i
      return false

    if isLdImm64(insn):
      if i + 1'i32 >= count:
        report.err = verInvalidOpcode
        report.errPc = i
        return false
      isImmHi[i + 1'i32] = 1'u8
      i += 2'i32
      continue

    if cls in {BPF_JMP, BPF_JMP32}:
      if op == BPF_EXIT:
        hasExit = true
      elif op == BPF_CALL:
        if insn.imm != BPF_FUNC_map_lookup_elem and insn.imm != BPF_FUNC_map_update_elem and
           insn.imm != BPF_FUNC_tail_call and insn.imm != BPF_FUNC_ringbuf_output and
           insn.imm != BPF_FUNC_simd_classify:
          report.err = verInvalidHelper
          report.errPc = i
          return false
      elif op == BPF_JA:
        let tgt = i + 1'i32 + int32(insn.off)
        if tgt < 0'i32 or tgt >= count:
          report.err = verJumpOutOfBounds
          report.errPc = i
          return false
        if isImmHi[tgt] != 0'u8:
          report.err = verJumpIntoLdImm64
          report.errPc = i
          return false
      else:
        let tgt = i + 1'i32 + int32(insn.off)
        if tgt < 0'i32 or tgt >= count or i + 1'i32 >= count:
          report.err = verJumpOutOfBounds
          report.errPc = i
          return false
        if isImmHi[tgt] != 0'u8:
          report.err = verJumpIntoLdImm64
          report.errPc = i
          return false
    elif cls in {BPF_LDX, BPF_ST, BPF_STX}:
      if memSizeBytes(insnSize(insn.code)) == 0'i32:
        report.err = verInvalidOpcode
        report.errPc = i
        return false
      if i + 1'i32 >= count:
        report.err = verNoExit
        report.errPc = i
        return false
    elif cls in {BPF_ALU, BPF_ALU64}:
      if op > BPF_END:
        report.err = verInvalidOpcode
        report.errPc = i
        return false
      if i + 1'i32 >= count:
        report.err = verNoExit
        report.errPc = i
        return false
    else:
      report.err = verInvalidOpcode
      report.errPc = i
      return false

    i += 1'i32

  if not hasExit:
    report.err = verNoExit
    report.errPc = count - 1'i32
    return false

  # Pass 2: Iterative 3-color DFS on CFG for cycle / backward-edge detection
  var color: array[BPF_MAX_INSNS, uint8] # 0=unvisited, 1=visiting, 2=visited
  var dfsPc: array[BPF_MAX_INSNS, int32]
  var dfsStage: array[BPF_MAX_INSNS, uint8]
  var sp = 0
  dfsPc[0] = 0'i32
  dfsStage[0] = 0'u8
  sp = 1

  while sp > 0:
    let top = sp - 1
    let pc = dfsPc[top]
    report.cyclesChecked += 1'u32

    if dfsStage[top] == 0'u8:
      if color[pc] == 2'u8:
        sp -= 1
        continue
      color[pc] = 1'u8
      dfsStage[top] = 1'u8

      let insn = insns[pc]
      let cls = insnClass(insn.code)
      let op = insnOp(insn.code)
      var succ0 = -1'i32
      var succ1 = -1'i32

      if isLdImm64(insn):
        succ0 = pc + 2'i32
      elif cls in {BPF_JMP, BPF_JMP32}:
        if op == BPF_EXIT:
          discard
        elif op == BPF_JA:
          succ0 = pc + 1'i32 + int32(insn.off)
        elif op == BPF_CALL:
          succ0 = pc + 1'i32
        else:
          succ0 = pc + 1'i32
          succ1 = pc + 1'i32 + int32(insn.off)
      else:
        succ0 = pc + 1'i32

      for s in [succ0, succ1]:
        if s >= 0'i32 and s < count:
          if color[s] == 1'u8:
            report.err = verCfgCycle
            report.errPc = pc
            return false
          elif color[s] == 0'u8 and sp < int(BPF_MAX_INSNS):
            dfsPc[sp] = s
            dfsStage[sp] = 0'u8
            sp += 1
    else:
      color[pc] = 2'u8
      sp -= 1

  return true

proc checkMemAccess(
  st: var VerifierState,
  ptrReg: int,
  off: int32,
  sizeBytes: int32,
  isWrite: bool,
  pc: int32,
  report: var VerifyReport
): tuple[ok: bool, loadedKind: RegKind] =
  let rs = st.regs[ptrReg]
  if rs.kind == rkNotInit:
    report.err = verUninitReg
    report.errPc = pc
    return (false, rkNotInit)

  case rs.kind
  of rkPtrToCtx:
    let eff = rs.off + off
    if isWrite or sizeBytes != 4'i32 or (eff != 0'i32 and eff != 4'i32):
      report.err = verPktOob
      report.errPc = pc
      return (false, rkNotInit)
    return (true, if eff == 0'i32: rkPtrToPkt else: rkPtrToPktEnd)

  of rkPtrToStack:
    let eff = rs.off + off
    if eff < -512'i32 or (eff + sizeBytes) > 0'i32:
      report.err = verStackOob
      report.errPc = pc
      return (false, rkNotInit)
    if (eff and (sizeBytes - 1'i32)) != 0'i32:
      report.err = verStackUnaligned
      report.errPc = pc
      return (false, rkNotInit)
    let firstSlot = (512'i32 + eff) shr 3
    let lastSlot = (512'i32 + eff + sizeBytes - 1'i32) shr 3
    if isWrite:
      for sl in firstSlot .. lastSlot:
        st.stackSlots[sl] = skMisc
    else:
      for sl in firstSlot .. lastSlot:
        if st.stackSlots[sl] == skInvalid:
          report.err = verStackUninitRead
          report.errPc = pc
          return (false, rkNotInit)
    return (true, rkScalar)

  of rkPtrToPkt:
    let eff = rs.off + off
    if eff < 0'i32 or (eff + sizeBytes) > rs.pktRange:
      report.err = verPktOob
      report.errPc = pc
      return (false, rkNotInit)
    return (true, rkScalar)

  of rkPtrToMapValOrNull:
    report.err = verMapNullDeref
    report.errPc = pc
    return (false, rkNotInit)

  of rkPtrToMapVal:
    let eff = rs.off + off
    if eff < 0'i32 or (eff + sizeBytes) > 32'i32:
      report.err = verPktOob
      report.errPc = pc
      return (false, rkNotInit)
    return (true, rkScalar)

  else:
    report.err = verPktOob
    report.errPc = pc
    return (false, rkNotInit)

proc verifyBpfProgram*(
  insns: ptr UncheckedArray[BpfInsn],
  count: int32
): VerifyReport =
  result = VerifyReport(err: verOk, errPc: 0'i32, insnsWalked: 0'u32, maxStates: 0'u32, cyclesChecked: 0'u32)

  if not checkPass1AndCfg(insns, count, result):
    return result

  # Pass 3: Abstract Interpretation Worklist
  var worklist: array[MAX_VERIFY_STATES, VerifierState]
  var sp = 0
  worklist[0] = initEntryState()
  sp = 1
  result.maxStates = 1'u32

  while sp > 0:
    sp -= 1
    var st = worklist[sp]

    while st.pc >= 0'i32 and st.pc < count:
      let pc = st.pc
      let insn = insns[pc]
      let cls = insnClass(insn.code)
      let op = insnOp(insn.code)
      let d = dstReg(insn)
      let s = srcReg(insn)
      result.insnsWalked += 1'u32

      if isLdImm64(insn):
        let nextInsn = insns[pc + 1'i32]
        let imm64 = uint64(uint32(insn.imm)) or (uint64(uint32(nextInsn.imm)) shl 32)
        st.regs[d] = initScalarKnown(cast[int64](imm64))
        st.pc = pc + 2'i32
        continue

      case cls
      of BPF_LDX:
        if st.regs[s].kind == rkNotInit:
          result.err = verUninitReg; result.errPc = pc; return result
        let sz = memSizeBytes(insnSize(insn.code))
        let chk = checkMemAccess(st, s, int32(insn.off), sz, false, pc, result)
        if not chk.ok:
          return result
        if chk.loadedKind == rkPtrToPkt:
          let newId = st.nextId
          st.nextId += 1'u16
          st.regs[d] = RegState(kind: rkPtrToPkt, off: 0'i32, pktRange: 0'i32, id: newId)
        elif chk.loadedKind == rkPtrToPktEnd:
          st.regs[d] = RegState(kind: rkPtrToPktEnd, off: 0'i32, pktRange: 0'i32, id: 0'u16)
        else:
          st.regs[d] = initScalarUnknown()
          if sz == 1'i32:
            st.regs[d].umin = 0'u64; st.regs[d].umax = 255'u64
            st.regs[d].smin = 0'i64; st.regs[d].smax = 255'i64
            st.regs[d].tnumMask = 0xFF'u64
          elif sz == 2'i32:
            st.regs[d].umin = 0'u64; st.regs[d].umax = 65535'u64
            st.regs[d].smin = 0'i64; st.regs[d].smax = 65535'i64
            st.regs[d].tnumMask = 0xFFFF'u64
          elif sz == 4'i32:
            st.regs[d].umin = 0'u64; st.regs[d].umax = 0xFFFFFFFF'u64
            st.regs[d].smin = 0'i64; st.regs[d].smax = 0xFFFFFFFF'i64
            st.regs[d].tnumMask = 0xFFFFFFFF'u64
        st.pc = pc + 1'i32

      of BPF_ST:
        let sz = memSizeBytes(insnSize(insn.code))
        let chk = checkMemAccess(st, d, int32(insn.off), sz, true, pc, result)
        if not chk.ok:
          return result
        st.pc = pc + 1'i32

      of BPF_STX:
        if st.regs[s].kind == rkNotInit:
          result.err = verUninitReg; result.errPc = pc; return result
        let sz = memSizeBytes(insnSize(insn.code))
        let chk = checkMemAccess(st, d, int32(insn.off), sz, true, pc, result)
        if not chk.ok:
          return result
        st.pc = pc + 1'i32

      of BPF_ALU, BPF_ALU64:
        let is64 = (cls == BPF_ALU64)
        let useX = (insnSrc(insn.code) == BPF_X)
        if op == BPF_MOV:
          if useX:
            if st.regs[s].kind == rkNotInit:
              result.err = verUninitReg; result.errPc = pc; return result
            st.regs[d] = st.regs[s]
            if not is64 and st.regs[d].kind == rkScalar:
              st.regs[d].umax = min(st.regs[d].umax, 0xFFFFFFFF'u64)
              st.regs[d].tnumMask = st.regs[d].tnumMask and 0xFFFFFFFF'u64
              st.regs[d].tnumVal = st.regs[d].tnumVal and 0xFFFFFFFF'u64
          else:
            let imm64 = if is64: int64(insn.imm) else: int64(uint32(insn.imm))
            st.regs[d] = initScalarKnown(imm64)
        elif op == BPF_NEG or op == BPF_END:
          if st.regs[d].kind == rkNotInit:
            result.err = verUninitReg; result.errPc = pc; return result
          st.regs[d] = initScalarUnknown()
        else:
          if st.regs[d].kind == rkNotInit:
            result.err = verUninitReg; result.errPc = pc; return result
          var srcState = if useX: st.regs[s] else: initScalarKnown(int64(insn.imm))
          if useX and srcState.kind == rkNotInit:
            result.err = verUninitReg; result.errPc = pc; return result

          if (op == BPF_DIV or op == BPF_MOD) and srcState.umin <= 0'u64 and srcState.umax >= 0'u64:
            if srcState.tnumMask != 0'u64 or srcState.umin == 0'u64:
              result.err = verDivByZero; result.errPc = pc; return result

          if st.regs[d].kind in {rkPtrToStack, rkPtrToPkt, rkPtrToMapVal} and
             op in {BPF_ADD, BPF_SUB} and srcState.kind == rkScalar and srcState.tnumMask == 0'u64:
            let delta = int32(srcState.smin)
            if op == BPF_ADD:
              st.regs[d].off += delta
            else:
              st.regs[d].off -= delta
          elif st.regs[d].kind == rkScalar and srcState.kind == rkScalar:
            if op == BPF_ADD:
              let tn = tnumAdd(st.regs[d].tnumVal, st.regs[d].tnumMask, srcState.tnumVal, srcState.tnumMask)
              st.regs[d].tnumVal = tn.v; st.regs[d].tnumMask = tn.m
              if st.regs[d].tnumMask == 0'u64:
                let v = cast[int64](tn.v)
                st.regs[d] = initScalarKnown(v)
              else:
                st.regs[d].smin = low(int64); st.regs[d].smax = high(int64)
            elif op == BPF_AND:
              let tn = tnumAnd(st.regs[d].tnumVal, st.regs[d].tnumMask, srcState.tnumVal, srcState.tnumMask)
              st.regs[d].tnumVal = tn.v; st.regs[d].tnumMask = tn.m
              st.regs[d].umin = tn.v
              st.regs[d].umax = tn.v or tn.m
              st.regs[d].smin = 0'i64
              st.regs[d].smax = if st.regs[d].umax <= uint64(high(int64)): int64(st.regs[d].umax) else: high(int64)
            elif st.regs[d].tnumMask == 0'u64 and srcState.tnumMask == 0'u64:
              let a = st.regs[d].umin
              let b = srcState.umin
              var res = 0'u64
              case op
              of BPF_SUB: res = a - b
              of BPF_MUL: res = a * b
              of BPF_OR:  res = a or b
              of BPF_XOR: res = a xor b
              of BPF_LSH: res = a shl (b and 63'u64)
              of BPF_RSH: res = a shr (b and 63'u64)
              of BPF_DIV: res = a div b
              of BPF_MOD: res = a mod b
              else: res = 0'u64
              if not is64:
                res = res and 0xFFFFFFFF'u64
              st.regs[d] = initScalarKnown(cast[int64](res))
            else:
              st.regs[d] = initScalarUnknown()
          else:
            st.regs[d] = initScalarUnknown()
        st.pc = pc + 1'i32

      of BPF_JMP, BPF_JMP32:
        if op == BPF_EXIT:
          if st.regs[0].kind == rkNotInit:
            result.err = verUninitReg; result.errPc = pc; return result
          break
        elif op == BPF_JA:
          st.pc = pc + 1'i32 + int32(insn.off)
        elif op == BPF_CALL:
          # Caller-saved R1..R5 clobbered, R0 set per helper contract
          for r in 1 .. 5:
            if st.regs[r].kind == rkNotInit and (r == 1 or (insn.imm != BPF_FUNC_simd_classify and r == 2)):
              discard
          case insn.imm
          of BPF_FUNC_map_lookup_elem:
            if st.regs[1].kind == rkNotInit or st.regs[2].kind == rkNotInit:
              result.err = verUninitReg; result.errPc = pc; return result
            let nid = st.nextId; st.nextId += 1'u16
            st.regs[0] = RegState(kind: rkPtrToMapValOrNull, off: 0'i32, id: nid)
          of BPF_FUNC_map_update_elem:
            if st.regs[1].kind == rkNotInit or st.regs[2].kind == rkNotInit or st.regs[3].kind == rkNotInit:
              result.err = verUninitReg; result.errPc = pc; return result
            st.regs[0] = initScalarUnknown()
          of BPF_FUNC_ringbuf_output:
            if st.regs[2].kind == rkNotInit or st.regs[3].kind == rkNotInit:
              result.err = verUninitReg; result.errPc = pc; return result
            st.regs[0] = initScalarUnknown()
          of BPF_FUNC_tail_call:
            if st.regs[1].kind != rkPtrToCtx:
              result.err = verUninitReg; result.errPc = pc; return result
            st.regs[0] = initScalarUnknown()
          of BPF_FUNC_simd_classify:
            if st.regs[1].kind != rkPtrToPkt:
              result.err = verPktOob; result.errPc = pc; return result
            st.regs[0] = initScalarUnknown()
          else:
            result.err = verInvalidHelper; result.errPc = pc; return result

          for r in 1 .. 5:
            st.regs[r].kind = rkNotInit
          st.pc = pc + 1'i32
        else:
          if st.regs[d].kind == rkNotInit:
            result.err = verUninitReg; result.errPc = pc; return result
          let useX = (insnSrc(insn.code) == BPF_X)
          let srcState = if useX: st.regs[s] else: initScalarKnown(int64(insn.imm))
          if useX and srcState.kind == rkNotInit:
            result.err = verUninitReg; result.errPc = pc; return result

          let tgtPc = pc + 1'i32 + int32(insn.off)
          let fallPc = pc + 1'i32

          var takenSt = st
          var fallSt = st
          takenSt.pc = tgtPc
          fallSt.pc = fallPc
          var exploreTaken = true
          var exploreFall = true

          # Packet bounds proof refinement: if (pkt_reg + off > pkt_end) goto drop;
          if useX and st.regs[d].kind == rkPtrToPkt and srcState.kind == rkPtrToPktEnd:
            let provenBytes = st.regs[d].off
            if provenBytes > 0'i32:
              if op == BPF_JGT:
                # Taken: pkt + off > data_end (unsafe/drop); Fallthrough: pkt + off <= data_end (SAFE!)
                for r in 0 ..< BPF_MAX_REGS:
                  if fallSt.regs[r].kind == rkPtrToPkt and fallSt.regs[r].id == st.regs[d].id:
                    let newRange = provenBytes - fallSt.regs[r].off
                    if newRange > fallSt.regs[r].pktRange:
                      fallSt.regs[r].pktRange = newRange
              elif op == BPF_JLE:
                # Taken: pkt + off <= data_end (SAFE!)
                for r in 0 ..< BPF_MAX_REGS:
                  if takenSt.regs[r].kind == rkPtrToPkt and takenSt.regs[r].id == st.regs[d].id:
                    let newRange = provenBytes - takenSt.regs[r].off
                    if newRange > takenSt.regs[r].pktRange:
                      takenSt.regs[r].pktRange = newRange

          # Map lookup null check refinement: if (R0 == 0) goto err;
          if not useX and insn.imm == 0'i32 and st.regs[d].kind == rkPtrToMapValOrNull:
            if op == BPF_JEQ:
              takenSt.regs[d] = initScalarKnown(0'i64)
              fallSt.regs[d].kind = rkPtrToMapVal
            elif op == BPF_JNE:
              takenSt.regs[d].kind = rkPtrToMapVal
              fallSt.regs[d] = initScalarKnown(0'i64)

          # Constant scalar branch pruning
          if st.regs[d].kind == rkScalar and st.regs[d].tnumMask == 0'u64 and
             srcState.kind == rkScalar and srcState.tnumMask == 0'u64:
            let a = st.regs[d].umin
            let b = srcState.umin
            let cond = case op
              of BPF_JEQ: a == b
              of BPF_JNE: a != b
              of BPF_JGT: a > b
              of BPF_JGE: a >= b
              of BPF_JLT: a < b
              of BPF_JLE: a <= b
              of BPF_JSGT: cast[int64](a) > cast[int64](b)
              of BPF_JSGE: cast[int64](a) >= cast[int64](b)
              of BPF_JSLT: cast[int64](a) < cast[int64](b)
              of BPF_JSLE: cast[int64](a) <= cast[int64](b)
              of BPF_JSET: (a and b) != 0'u64
              else: true
            exploreTaken = cond
            exploreFall = not cond

          if exploreTaken and exploreFall:
            if sp >= MAX_VERIFY_STATES:
              result.err = verStateExplosion; result.errPc = pc; return result
            worklist[sp] = takenSt
            sp += 1
            if uint32(sp) > result.maxStates:
              result.maxStates = uint32(sp)
            st = fallSt
          elif exploreTaken:
            st = takenSt
          elif exploreFall:
            st = fallSt
          else:
            break
      else:
        result.err = verInvalidOpcode; result.errPc = pc; return result
