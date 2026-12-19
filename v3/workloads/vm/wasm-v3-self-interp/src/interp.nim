import wasm_types

proc guestMemReset*(initPages: int32) {.importc: "guest_mem_reset", cdecl.}
proc guestMemSize*(): int32 {.importc: "guest_mem_size", cdecl.}
proc guestMemGrow*(delta: int32): int32 {.importc: "guest_mem_grow", cdecl.}
proc guestMemInitFromHost*(dstGuest: int32, srcHost: pointer, len: int32) {.importc: "guest_mem_init_from_host", cdecl.}
proc guestMemCopy*(dst: int32, src: int32, len: int32) {.importc: "guest_mem_copy", cdecl.}
proc guestMemFill*(dst: int32, val: int32, len: int32) {.importc: "guest_mem_fill", cdecl.}
proc guestMemDigest*(len: int32): uint64 {.importc: "guest_mem_digest", cdecl.}
proc rtRunOps*(ctxPtr: pointer): int32 {.importc: "rt_run_ops", cdecl.}

type
  InterpCtx* = object
    pc*: uint32
    codeLen*: uint32
    codePtr*: uint32
    sp*: uint32
    stackPtr*: uint32
    localsPtr*: uint32
    halted*: uint32
    opCount*: uint32
    tailDispatches*: uint32

  CallFrame = object
    funcIdx: int32
    retPc: uint32
    baseLocal: uint32
    nResults: uint32

  InterpState* = object
    m*: ptr WasmModule
    ctx*: InterpCtx
    stack*: array[512, int64]
    locals*: array[2048, int64]
    frames*: array[128, CallFrame]
    frameTop*: int32
    localsTop*: uint32
    tailCallsHandled*: uint32
    callsHandled*: uint32

var activeInterp: ptr InterpState = nil

proc pushVal(st: ptr InterpState, v: int64) {.inline.} =
  st.stack[st.ctx.sp] = v
  st.ctx.sp += 1

proc popVal(st: ptr InterpState): int64 {.inline.} =
  st.ctx.sp -= 1
  st.stack[st.ctx.sp]

proc enterGuestFunc(st: ptr InterpState, funcIdx: int32, isTail: bool) =
  let f = addr st.m.funcs[funcIdx]
  let nParams = f.nParams
  let nTotal = f.nLocalsTotal
  let nResults = uint32(st.m.types[f.typeIdx].nResults)

  if isTail and st.frameTop > 0:
    st.tailCallsHandled += 1
    let top = addr st.frames[st.frameTop - 1]
    let base = top.baseLocal
    let argStart = st.ctx.sp - nParams
    for i in 0'u32 ..< nParams:
      st.locals[base + i] = st.stack[argStart + i]
    for i in nParams ..< nTotal:
      st.locals[base + i] = 0
    st.ctx.sp = argStart
    top.funcIdx = funcIdx
    st.localsTop = base + nTotal
    st.ctx.pc = f.codeStart
    st.ctx.localsPtr = cast[uint32](addr st.locals[base])
  else:
    st.callsHandled += 1
    let base = st.localsTop
    let argStart = st.ctx.sp - nParams
    for i in 0'u32 ..< nParams:
      st.locals[base + i] = st.stack[argStart + i]
    for i in nParams ..< nTotal:
      st.locals[base + i] = 0
    st.ctx.sp = argStart
    st.frames[st.frameTop] = CallFrame(
      funcIdx: funcIdx,
      retPc: st.ctx.pc,
      baseLocal: base,
      nResults: nResults
    )
    st.frameTop += 1
    st.localsTop = base + nTotal
    st.ctx.pc = f.codeStart
    st.ctx.localsPtr = cast[uint32](addr st.locals[base])

proc nimExecComplex*(ctxPtr: pointer, entryPtr: pointer) {.exportc: "nim_exec_complex", cdecl.} =
  let st = activeInterp
  let e = cast[ptr OpEntry](entryPtr)
  case e.op
  of OP_CALL:
    enterGuestFunc(st, e.imm1, false)
  of OP_RETURN_CALL:
    enterGuestFunc(st, e.imm1, true)
  of OP_CALL_INDIRECT:
    let tblIdx = int32(popVal(st))
    let fIdx = st.m.table[tblIdx]
    enterGuestFunc(st, fIdx, false)
  of OP_RETURN_CALL_INDIRECT:
    let tblIdx = int32(popVal(st))
    let fIdx = st.m.table[tblIdx]
    enterGuestFunc(st, fIdx, true)
  of OP_RETURN:
    st.frameTop -= 1
    let popped = st.frames[st.frameTop]
    st.localsTop = popped.baseLocal
    if st.frameTop == 0:
      st.ctx.halted = 1
    else:
      let caller = addr st.frames[st.frameTop - 1]
      st.ctx.pc = popped.retPc
      st.ctx.localsPtr = cast[uint32](addr st.locals[caller.baseLocal])
  of OP_GLOBAL_GET:
    pushVal(st, st.m.globals[e.imm1].curVal)
  of OP_GLOBAL_SET:
    st.m.globals[e.imm1].curVal = popVal(st)
  of OP_MEM_SIZE:
    pushVal(st, int64(guestMemSize()))
  of OP_MEM_GROW:
    let delta = int32(popVal(st))
    pushVal(st, int64(guestMemGrow(delta)))
  of OP_MEM_COPY:
    let n = int32(popVal(st))
    let src = int32(popVal(st))
    let dst = int32(popVal(st))
    guestMemCopy(dst, src, n)
  of OP_MEM_FILL:
    let n = int32(popVal(st))
    let val = int32(popVal(st))
    let dst = int32(popVal(st))
    guestMemFill(dst, val, n)
  of OP_UNREACHABLE:
    st.ctx.halted = 2
  else:
    discard

proc runGuestModule*(bytes: ptr UncheckedArray[uint8], len: int32,
                     outOps: var uint32, outTails: var uint32, outMemHash: var uint64): uint64 =
  let m = cast[ptr WasmModule](glorpMalloc(csize_t(sizeof(WasmModule))))
  if not parseWasmModule(bytes, len, m):
    return 0'u64

  guestMemReset(m.initMemPages)
  for i in 0 ..< m.numData:
    let seg = addr m.dataSegs[i]
    guestMemInitFromHost(int32(seg.guestOffset), seg.hostPtr, int32(seg.length))

  let st = cast[ptr InterpState](glorpMalloc(csize_t(sizeof(InterpState))))
  st.m = m
  st.frameTop = 0
  st.localsTop = 0
  st.tailCallsHandled = 0
  st.callsHandled = 0
  st.ctx = InterpCtx(
    pc: 0,
    codeLen: uint32(m.numOps),
    codePtr: cast[uint32](addr m.ops[0]),
    sp: 0,
    stackPtr: cast[uint32](addr st.stack[0]),
    localsPtr: cast[uint32](addr st.locals[0]),
    halted: 0,
    opCount: 0,
    tailDispatches: 0
  )

  enterGuestFunc(st, m.mainFuncIdx, false)
  activeInterp = st
  discard rtRunOps(addr st.ctx)
  activeInterp = nil

  outOps = st.ctx.opCount
  outTails = st.ctx.tailDispatches + st.tailCallsHandled
  outMemHash = guestMemDigest(2048)

  if st.ctx.sp > 0:
    cast[uint64](st.stack[st.ctx.sp - 1])
  else:
    0'u64
