import t800_types

const NONE_SELECTED_O* = -1'i32

proc pushEval*(n: var T800Node, v: int32) {.inline.} =
  n.creg = n.breg
  n.breg = n.areg
  n.areg = v

proc popEval*(n: var T800Node): int32 {.inline.} =
  result = n.areg
  n.areg = n.breg
  n.breg = n.creg

proc pushFpu*(n: var T800Node, v: float32) {.inline.} =
  n.fcreg = n.fbreg
  n.fbreg = n.fareg
  n.fareg = v

proc popFpu*(n: var T800Node): float32 {.inline.} =
  result = n.fareg
  n.fareg = n.fbreg
  n.fbreg = n.fcreg

proc wdescToWptr*(wdesc: int32): int32 {.inline.} =
  wdesc and not 1'i32

proc wdescToPri*(wdesc: int32): int32 {.inline.} =
  wdesc and 1'i32

proc makeWdesc*(wptr: int32, pri: int32): int32 {.inline.} =
  (wptr and not 1'i32) or (pri and 1'i32)

proc scheduleNext*(c: var T800Cluster, nodeIdx: int32)

proc enqueueProcess*(c: var T800Cluster, nodeIdx: int32, wdesc: int32) =
  let wptr = wdescToWptr(wdesc)
  let p = wdescToPri(wdesc)
  var n = addr c.nodes[nodeIdx]
  writeI32(n[], wptr + WS_LINK * 4, NOT_PROCESS_P)
  if p == 0:
    if n.highFptr == NOT_PROCESS_P:
      n.highFptr = wptr
      n.highBptr = wptr
    else:
      writeI32(n[], n.highBptr + WS_LINK * 4, wptr)
      n.highBptr = wptr
    # Preemption: if currently running Low-priority process, save it and switch to High immediately!
    if not n.idle and n.pri == 1:
      writeI32(n[], n.wptr + WS_IPTR * 4, n.iptr)
      # Push preempted low-priority process to front of low queue
      if n.lowFptr == NOT_PROCESS_P:
        n.lowFptr = n.wptr
        n.lowBptr = n.wptr
        writeI32(n[], n.wptr + WS_LINK * 4, NOT_PROCESS_P)
      else:
        writeI32(n[], n.wptr + WS_LINK * 4, n.lowFptr)
        n.lowFptr = n.wptr
      # Dequeue newly arrived high-priority process
      let hw = n.highFptr
      n.highFptr = readI32(n[], hw + WS_LINK * 4)
      if n.highFptr == NOT_PROCESS_P:
        n.highBptr = NOT_PROCESS_P
      n.wptr = hw
      n.iptr = readI32(n[], hw + WS_IPTR * 4)
      n.pri = 0
      n.sliceTicks = 0
      c.statPreemptions += 1
  else:
    if n.lowFptr == NOT_PROCESS_P:
      n.lowFptr = wptr
      n.lowBptr = wptr
    else:
      writeI32(n[], n.lowBptr + WS_LINK * 4, wptr)
      n.lowBptr = wptr
  if n.idle and not n.halted:
    scheduleNext(c, nodeIdx)

proc scheduleNext*(c: var T800Cluster, nodeIdx: int32) =
  var n = addr c.nodes[nodeIdx]
  if n.highFptr != NOT_PROCESS_P:
    let w = n.highFptr
    n.highFptr = readI32(n[], w + WS_LINK * 4)
    if n.highFptr == NOT_PROCESS_P:
      n.highBptr = NOT_PROCESS_P
    n.wptr = w
    n.iptr = readI32(n[], w + WS_IPTR * 4)
    n.pri = 0
    n.idle = false
    n.sliceTicks = 0
  elif n.lowFptr != NOT_PROCESS_P:
    let w = n.lowFptr
    n.lowFptr = readI32(n[], w + WS_LINK * 4)
    if n.lowFptr == NOT_PROCESS_P:
      n.lowBptr = NOT_PROCESS_P
    n.wptr = w
    n.iptr = readI32(n[], w + WS_IPTR * 4)
    n.pri = 1
    n.idle = false
    n.sliceTicks = 0
  else:
    n.idle = true

proc descheduleCurrent*(c: var T800Cluster, nodeIdx: int32, nextIptr: int32) =
  var n = addr c.nodes[nodeIdx]
  writeI32(n[], n.wptr + WS_IPTR * 4, nextIptr)
  scheduleNext(c, nodeIdx)

proc transferExtLink*(c: var T800Cluster, linkId: int32) =
  var l = addr c.links[linkId]
  if not (l.outWaiting and l.inWaiting):
    return
  let nbytes = if l.outLen < l.inLen: l.outLen else: l.inLen
  for k in 0 ..< nbytes:
    let b = readU8(c.nodes[l.outNode], l.outAddr + k)
    writeU8(c.nodes[l.inNode], l.inAddr + k, b)
  let outW = l.outWptr
  let outN = l.outNode
  let inW = l.inWptr
  let inN = l.inNode
  l.outWaiting = false
  l.inWaiting = false
  c.statExtLinks += 1
  c.statRendezvous += 1
  enqueueProcess(c, outN, outW)
  enqueueProcess(c, inN, inW)

proc isExtLinkAddr*(addr32: int32): int32 {.inline.} =
  # Returns link slot 0..7 if addr32 is a hardware link channel, else -1
  let u = cast[uint32](addr32)
  if u >= 0x80000000'u32 and u <= 0x8000001C'u32 and (u and 3'u32) == 0'u32:
    return int32((u - 0x80000000'u32) shr 2)
  return -1

proc copyMemLocal(n: var T800Node, srcAddr, dstAddr, length: int32) =
  for k in 0 ..< length:
    writeU8(n, dstAddr + k, readU8(n, srcAddr + k))

proc chanIn*(c: var T800Cluster, nodeIdx: int32, lenBytes, chanAddr, dstAddr, nextIptr: int32) =
  let linkSlot = isExtLinkAddr(chanAddr)
  if linkSlot >= 4:
    # External hardware link input (slots 4..7 -> links 0..3)
    let li = linkSlot - 4
    let gLink = c.nodes[nodeIdx].linkIdx[li]
    var l = addr c.links[gLink]
    l.inWaiting = true
    l.inNode = nodeIdx
    l.inWptr = makeWdesc(c.nodes[nodeIdx].wptr, c.nodes[nodeIdx].pri)
    l.inAddr = dstAddr
    l.inLen = lenBytes
    descheduleCurrent(c, nodeIdx, nextIptr)
    transferExtLink(c, gLink)
    return

  var n = addr c.nodes[nodeIdx]
  let cw = readI32(n[], chanAddr)
  if cw == NOT_PROCESS_P:
    writeI32(n[], chanAddr, makeWdesc(n.wptr, n.pri))
    writeI32(n[], n.wptr + WS_ALT_CHAN * 4, dstAddr) # store pointer in workspace[-5]
    descheduleCurrent(c, nodeIdx, nextIptr)
  else:
    let partnerW = wdescToWptr(cw)
    let srcAddr = readI32(n[], partnerW + WS_ALT_CHAN * 4)
    copyMemLocal(n[], srcAddr, dstAddr, lenBytes)
    writeI32(n[], chanAddr, NOT_PROCESS_P)
    c.statRendezvous += 1
    enqueueProcess(c, nodeIdx, cw)
    n.iptr = nextIptr

proc chanOut*(c: var T800Cluster, nodeIdx: int32, lenBytes, chanAddr, srcAddr, nextIptr: int32) =
  let linkSlot = isExtLinkAddr(chanAddr)
  if linkSlot >= 0 and linkSlot < 4:
    # External hardware link output (slots 0..3 -> links 0..3)
    let gLink = c.nodes[nodeIdx].linkIdx[linkSlot]
    var l = addr c.links[gLink]
    l.outWaiting = true
    l.outNode = nodeIdx
    l.outWptr = makeWdesc(c.nodes[nodeIdx].wptr, c.nodes[nodeIdx].pri)
    l.outAddr = srcAddr
    l.outLen = lenBytes
    descheduleCurrent(c, nodeIdx, nextIptr)
    transferExtLink(c, gLink)
    return

  var n = addr c.nodes[nodeIdx]
  let cw = readI32(n[], chanAddr)
  if cw == NOT_PROCESS_P:
    writeI32(n[], chanAddr, makeWdesc(n.wptr, n.pri))
    writeI32(n[], n.wptr + WS_ALT_CHAN * 4, srcAddr)
    descheduleCurrent(c, nodeIdx, nextIptr)
  else:
    let partnerW = wdescToWptr(cw)
    let pState = readI32(n[], partnerW + WS_STATE * 4)
    if pState == ENABLING_P or pState == WAITING_P:
      # Partner is waiting in an ALT! Mark partner ready & leave cw in channel so partner's disc/in sees it!
      writeI32(n[], partnerW + WS_STATE * 4, READY_P)
      writeI32(n[], n.wptr + WS_ALT_CHAN * 4, srcAddr)
      writeI32(n[], chanAddr, makeWdesc(n.wptr, n.pri))
      descheduleCurrent(c, nodeIdx, nextIptr)
      if pState == WAITING_P:
        enqueueProcess(c, nodeIdx, cw)
    else:
      let dstAddr = readI32(n[], partnerW + WS_ALT_CHAN * 4)
      copyMemLocal(n[], srcAddr, dstAddr, lenBytes)
      writeI32(n[], chanAddr, NOT_PROCESS_P)
      c.statRendezvous += 1
      enqueueProcess(c, nodeIdx, cw)
      n.iptr = nextIptr

proc stepNode*(c: var T800Cluster, nodeIdx: int32): bool =
  var n = addr c.nodes[nodeIdx]
  if n.idle or n.halted:
    return false

  let opByte = readU8(n[], n.iptr)
  let fn = int32(opByte shr 4)
  let op = n.oreg or int32(opByte and 0x0F'u8)
  let nextIptr = n.iptr + 1
  c.statInstrs += 1

  case fn
  of 0: # j (jump)
    n.oreg = 0
    n.iptr = nextIptr + op
    # Timeslice check on backward jump for low priority
    if op < 0 and n.pri == 1:
      n.sliceTicks += 1
      if n.sliceTicks >= 16:
        enqueueProcess(c, nodeIdx, makeWdesc(n.wptr, 1))
        descheduleCurrent(c, nodeIdx, n.iptr)
  of 1: # ldlp (load local pointer)
    pushEval(n[], n.wptr + op * 4)
    n.oreg = 0
    n.iptr = nextIptr
  of 2: # pfix
    n.oreg = op shl 4
    n.iptr = nextIptr
  of 3: # ldnl (load non-local)
    let base = n.areg
    n.areg = readI32(n[], base + op * 4)
    n.oreg = 0
    n.iptr = nextIptr
  of 4: # ldc (load constant)
    pushEval(n[], op)
    n.oreg = 0
    n.iptr = nextIptr
  of 5: # ldnlp (load non-local pointer)
    n.areg = n.areg + op * 4
    n.oreg = 0
    n.iptr = nextIptr
  of 6: # nfix
    n.oreg = (not op) shl 4
    n.iptr = nextIptr
  of 7: # ldl (load local)
    pushEval(n[], readI32(n[], n.wptr + op * 4))
    n.oreg = 0
    n.iptr = nextIptr
  of 8: # adc (add constant)
    n.areg = n.areg + op
    n.oreg = 0
    n.iptr = nextIptr
  of 9: # call
    let nw = n.wptr - 16
    writeI32(n[], nw, nextIptr)
    writeI32(n[], nw + 4, n.areg)
    writeI32(n[], nw + 8, n.breg)
    writeI32(n[], nw + 12, n.creg)
    n.wptr = nw
    n.areg = nextIptr
    n.oreg = 0
    n.iptr = nextIptr + op
  of 10: # cj (conditional jump if A == 0)
    if n.areg == 0:
      n.iptr = nextIptr + op
    else:
      discard popEval(n[])
      n.iptr = nextIptr
    n.oreg = 0
  of 11: # ajw (adjust workspace)
    n.wptr = n.wptr + op * 4
    n.oreg = 0
    n.iptr = nextIptr
  of 12: # eqc (equals constant)
    n.areg = if n.areg == op: 1 else: 0
    n.oreg = 0
    n.iptr = nextIptr
  of 13: # stl (store local)
    writeI32(n[], n.wptr + op * 4, popEval(n[]))
    n.oreg = 0
    n.iptr = nextIptr
  of 14: # stnl (store non-local)
    let base = popEval(n[])
    let val = popEval(n[])
    writeI32(n[], base + op * 4, val)
    n.oreg = 0
    n.iptr = nextIptr
  of 15: # opr (operate)
    n.oreg = 0
    n.iptr = nextIptr
    case op
    of 0x00: # rev
      let t = n.areg
      n.areg = n.breg
      n.breg = t
    of 0x01: # lb (load byte)
      n.areg = int32(readU8(n[], n.areg))
    of 0x02: # bsub (byte subscript)
      let base = popEval(n[])
      let idx = n.areg
      n.areg = base + idx
    of 0x03: # endp
      let nw = popEval(n[])
      let cnt = readI32(n[], nw + 4) - 1
      writeI32(n[], nw + 4, cnt)
      if cnt == 0:
        n.wptr = nw
        n.iptr = readI32(n[], nw)
      else:
        scheduleNext(c, nodeIdx)
    of 0x04: # diff
      let a = popEval(n[])
      n.areg = n.areg - a
    of 0x05: # add
      let a = popEval(n[])
      n.areg = n.areg + a
    of 0x06: # gcall
      let target = n.areg
      n.areg = nextIptr
      n.iptr = target
    of 0x07: # in (channel input: A = len, B = chan, C = dst)
      let lenB = popEval(n[])
      let ch = popEval(n[])
      let dst = popEval(n[])
      chanIn(c, nodeIdx, lenB, ch, dst, nextIptr)
    of 0x08: # prod
      let a = popEval(n[])
      n.areg = n.areg * a
    of 0x09: # gt
      let a = popEval(n[])
      n.areg = if n.areg > a: 1 else: 0
    of 0x0A: # wsub (word subscript)
      let base = popEval(n[])
      let idx = n.areg
      n.areg = base + idx * 4
    of 0x0B: # out (channel output: A = len, B = chan, C = src)
      let lenB = popEval(n[])
      let ch = popEval(n[])
      let src = popEval(n[])
      chanOut(c, nodeIdx, lenB, ch, src, nextIptr)
    of 0x0C: # sub
      let a = popEval(n[])
      n.areg = n.areg - a
    of 0x0D: # startp
      let off = popEval(n[])
      let nw = popEval(n[])
      writeI32(n[], nw + WS_IPTR * 4, nextIptr + off)
      c.statSpawns += 1
      enqueueProcess(c, nodeIdx, makeWdesc(nw, n.pri))
    of 0x0E: # outbyte
      let ch = popEval(n[])
      let b = popEval(n[])
      writeI32(n[], n.wptr, b)
      chanOut(c, nodeIdx, 1, ch, n.wptr, nextIptr)
    of 0x0F: # outword
      let ch = popEval(n[])
      let w = popEval(n[])
      writeI32(n[], n.wptr, w)
      chanOut(c, nodeIdx, 4, ch, n.wptr, nextIptr)
    of 0x10: # seterr
      n.errFlag = true
    of 0x15: # stopp
      writeI32(n[], n.wptr + WS_IPTR * 4, nextIptr)
      scheduleNext(c, nodeIdx)
    of 0x1B: # ldpi
      n.areg = nextIptr + n.areg
    of 0x1E: # ldpri
      pushEval(n[], n.pri)
    of 0x20: # ret
      let retAddr = readI32(n[], n.wptr)
      n.wptr = n.wptr + 16
      n.iptr = retAddr
    of 0x22: # ldtimer
      let t = if n.pri == 0: n.hiTimer else: n.loTimer
      pushEval(n[], cast[int32](t))
    of 0x2F: # disc (disable channel: A = offset, B = guard, C = chan -> A = fired?)
      let off = popEval(n[])
      let guard = popEval(n[])
      let ch = popEval(n[])
      var fired = false
      if guard != 0:
        let cw = readI32(n[], ch)
        if cw != NOT_PROCESS_P and cw != makeWdesc(n.wptr, n.pri):
          if readI32(n[], n.wptr) == NONE_SELECTED_O:
            writeI32(n[], n.wptr, off)
            fired = true
        elif cw == makeWdesc(n.wptr, n.pri):
          writeI32(n[], ch, NOT_PROCESS_P)
      pushEval(n[], if fired: 1 else: 0)
    of 0x39: # runp
      let wdesc = popEval(n[])
      enqueueProcess(c, nodeIdx, wdesc)
    of 0x42: # mint
      pushEval(n[], MINT)
    of 0x43: # alt
      writeI32(n[], n.wptr + WS_STATE * 4, ENABLING_P)
    of 0x44: # altwt
      writeI32(n[], n.wptr, -1'i32) # W[0] = NoneSelected.o
      if readI32(n[], n.wptr + WS_STATE * 4) != READY_P:
        writeI32(n[], n.wptr + WS_STATE * 4, WAITING_P)
        descheduleCurrent(c, nodeIdx, nextIptr)
    of 0x45: # altend
      let off = readI32(n[], n.wptr)
      c.statAltSelects += 1
      n.iptr = nextIptr + off
    of 0x48: # enbc (enable channel: A = guard, B = chan)
      let guard = popEval(n[])
      let ch = popEval(n[])
      if guard != 0:
        let cw = readI32(n[], ch)
        if cw == NOT_PROCESS_P:
          writeI32(n[], ch, makeWdesc(n.wptr, n.pri))
        elif cw != makeWdesc(n.wptr, n.pri):
          writeI32(n[], n.wptr + WS_STATE * 4, READY_P)
    of 0x4A: # move (A = len, B = dst, C = src)
      let lenB = popEval(n[])
      let dst = popEval(n[])
      let src = popEval(n[])
      copyMemLocal(n[], src, dst, lenB)
    of 0x5B: # move2dall (A = height, B = dst, C = src; W[0]=width, W[1]=srcStride, W[2]=dstStride)
      let h = uint32(popEval(n[]))
      let dst = uint32(popEval(n[]))
      let src = uint32(popEval(n[]))
      let w = uint32(readI32(n[], n.wptr))
      let ss = uint32(readI32(n[], n.wptr + 4))
      let ds = uint32(readI32(n[], n.wptr + 8))
      t800_move2d_simd(addr n.mem[0], MEM_MASK, src, dst, ss, ds, w, h, 0)
      c.statMove2d += 1
    of 0x5C: # move2dnonzero
      let h = uint32(popEval(n[]))
      let dst = uint32(popEval(n[]))
      let src = uint32(popEval(n[]))
      let w = uint32(readI32(n[], n.wptr))
      let ss = uint32(readI32(n[], n.wptr + 4))
      let ds = uint32(readI32(n[], n.wptr + 8))
      t800_move2d_simd(addr n.mem[0], MEM_MASK, src, dst, ss, ds, w, h, 1)
      c.statMove2d += 1
    of 0x5D: # move2dzero
      let h = uint32(popEval(n[]))
      let dst = uint32(popEval(n[]))
      let src = uint32(popEval(n[]))
      let w = uint32(readI32(n[], n.wptr))
      let ss = uint32(readI32(n[], n.wptr + 4))
      let ds = uint32(readI32(n[], n.wptr + 8))
      t800_move2d_simd(addr n.mem[0], MEM_MASK, src, dst, ss, ds, w, h, 2)
      c.statMove2d += 1
    of 0x5A: # dup
      pushEval(n[], n.areg)
    of 0x8E: # fpldnlsn (load single float from Areg)
      let p = popEval(n[])
      pushFpu(n[], readF32(n[], p))
      c.statFpuOps += 1
    of 0x87: # fpadd
      let b = popFpu(n[])
      let a = popFpu(n[])
      pushFpu(n[], a + b)
      c.statFpuOps += 1
    of 0x89: # fpmul
      let b = popFpu(n[])
      let a = popFpu(n[])
      pushFpu(n[], a * b)
      c.statFpuOps += 1
    of 0x8C: # fpsub
      let b = popFpu(n[])
      let a = popFpu(n[])
      pushFpu(n[], a - b)
      c.statFpuOps += 1
    of 0x88: # fpstnlsn (store single float to Areg)
      let p = popEval(n[])
      writeF32(n[], p, popFpu(n[]))
      c.statFpuOps += 1
    of 0xF0: # halt extension for benchmark harness
      n.halted = true
      n.idle = true
    else:
      discard
  else:
    discard

  n.hiTimer += 1
  n.loTimer += 1
  return true
