proc elGcReset*() {.importc: "el_gc_reset", cdecl.}
proc elGcInitBarrier*(slot: int32, count: int32) {.importc: "el_gc_init_barrier", cdecl.}
proc elGcNewPromise*(): int32 {.importc: "el_gc_new_promise", cdecl.}
proc elGcThen*(pid: int32, handlerKind: int32, arg: int32, childPid: int32) {.importc: "el_gc_then", cdecl.}
proc elGcEnqueueMacro*(kind: int32, due: int32, handlerKind: int32, pid: int32, arg: int32) {.importc: "el_gc_enqueue_macro", cdecl.}
proc elGcEnqueueMicro*(handlerKind: int32, pid: int32, arg: int32, depth: int32) {.importc: "el_gc_enqueue_micro", cdecl.}
proc elGcSettle*(pid: int32, state: int32, val: int32) {.importc: "el_gc_settle", cdecl.}
proc elGcRunLoop*(maxTicks: int32): int32 {.importc: "el_gc_run_loop", cdecl.}
proc elGcGetPromiseState*(pid: int32): int32 {.importc: "el_gc_get_promise_state", cdecl.}
proc elGcGetPromiseVal*(pid: int32): int32 {.importc: "el_gc_get_promise_val", cdecl.}
proc elGcGetStat*(which: int32): int32 {.importc: "el_gc_get_stat", cdecl.}

const
  HkResolveMix* = 0'i32
  HkChainSpawn* = 1'i32
  HkRejectRecover* = 2'i32
  HkTimerTick* = 3'i32
  HkIoCallback* = 4'i32
  HkBarrierJoin* = 5'i32

  MkTimer* = 0'i32
  MkIo* = 1'i32
  MkRaf* = 2'i32
  MkPostMsg* = 3'i32

proc runScenario*(scenarioId: int32, seed: uint32): uint64 =
  elGcReset()
  var lastPid: int32 = -1

  if scenarioId == 0:
    # Scenario 0: Nested Promise.then + queueMicrotask cascade across timer macrotasks
    var t: int32 = 0
    while t < 16:
      let root = elGcNewPromise()
      let c1 = elGcNewPromise()
      let c2 = elGcNewPromise()
      let c3 = elGcNewPromise()
      elGcThen(root, HkResolveMix, int32(seed) + t * 17, c1)
      elGcThen(c1, HkChainSpawn, ((t and 3) + 2) or (t shl 3), c2)
      elGcThen(c2, HkResolveMix, t * 97 + 13, c3)
      elGcEnqueueMacro(MkTimer, t * 10, HkTimerTick, root, int32(seed xor uint32(t * 31)))
      if (t and 1) == 0:
        elGcEnqueueMicro(HkChainSpawn, -1, 3 or (t shl 3), 1)
      lastPid = c3
      t += 1

  elif scenarioId == 1:
    # Scenario 1: Promise.all / Promise.race fan-out + fan-in across async I/O callbacks
    var g: int32 = 0
    while g < 8:
      elGcInitBarrier(g, 6)
      let joined = elGcNewPromise()
      let finalP = elGcNewPromise()
      elGcThen(joined, HkResolveMix, g * 4099 + int32(seed), finalP)
      var k: int32 = 0
      while k < 6:
        let ioP = elGcNewPromise()
        let stageP = elGcNewPromise()
        elGcThen(ioP, HkRejectRecover, (k + g) * 2, stageP)
        elGcThen(stageP, HkBarrierJoin, g, joined)
        elGcEnqueueMacro(MkIo, g * 12 + k, HkIoCallback, ioP, int32(seed) + g * 16 + k)
        k += 1
      lastPid = finalP
      g += 1

  elif scenarioId == 2:
    # Scenario 2: Re-entrant microtask checkpoints + postMessage macrotask interleaving
    var i: int32 = 0
    let accP = elGcNewPromise()
    elGcInitBarrier(10, 20)
    while i < 20:
      let p = elGcNewPromise()
      let q = elGcNewPromise()
      elGcThen(p, HkChainSpawn, 4 or ((i + 1) shl 3), q)
      elGcThen(q, HkBarrierJoin, 10, accP)
      elGcEnqueueMacro(MkPostMsg, i * 2, HkTimerTick, p, i * 257 + int32(seed))
      if i mod 3 == 0:
        elGcEnqueueMicro(HkResolveMix, -1, i * 19, 2)
      i += 1
    let doneP = elGcNewPromise()
    elGcThen(accP, HkResolveMix, 0x1357, doneP)
    lastPid = doneP

  else:
    # Scenario 3: Pre-settled promises + rejection propagation + unhandled rejection tracking
    var j: int32 = 0
    while j < 14:
      let p0 = elGcNewPromise()
      let p1 = elGcNewPromise()
      let p2 = elGcNewPromise()
      elGcThen(p0, HkRejectRecover, j * 2 + 1, p1)
      if (j and 1) == 0:
        elGcThen(p1, HkRejectRecover, j * 4, p2)
      elGcSettle(p0, 1, int32(seed) + j * 101)
      elGcEnqueueMacro(MkRaf, j * 16, HkIoCallback, -1, j + 5)
      lastPid = (if (j and 1) == 0: p2 else: p1)
      j += 1

  let loopHash = uint32(elGcRunLoop(256))
  let macros = uint32(elGcGetStat(0))
  let micros = uint32(elGcGetStat(1))
  let depth = uint32(elGcGetStat(2))
  let unhand = uint32(elGcGetStat(3))
  let st = (if lastPid >= 0: uint32(elGcGetPromiseState(lastPid)) else: 0'u32)
  let pv = (if lastPid >= 0: uint32(elGcGetPromiseVal(lastPid)) else: 0'u32)

  let hi = loopHash xor (macros shl 16) xor (micros * 2654435761'u32)
  let lo = pv xor (st shl 24) xor (depth shl 16) xor (unhand shl 8)
  result = (uint64(hi) shl 32) or uint64(lo)
