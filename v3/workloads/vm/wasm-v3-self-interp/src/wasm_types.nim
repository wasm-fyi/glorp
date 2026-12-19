proc glorpHeapReset*() {.importc: "glorp_heap_reset", cdecl.}
proc glorpMalloc*(size: csize_t): pointer {.importc: "glorp_malloc", cdecl.}

const
  OP_NOP* = 0'u32
  OP_I32_CONST* = 1'u32
  OP_I64_CONST* = 2'u32
  OP_LOCAL_GET* = 3'u32
  OP_LOCAL_SET* = 4'u32
  OP_LOCAL_TEE* = 5'u32
  OP_DROP* = 6'u32
  OP_I32_ADD* = 7'u32
  OP_I32_SUB* = 8'u32
  OP_I32_MUL* = 9'u32
  OP_I32_AND* = 10'u32
  OP_I32_OR* = 11'u32
  OP_I32_XOR* = 12'u32
  OP_I32_SHL* = 13'u32
  OP_I32_CMP* = 14'u32
  OP_I64_ALU* = 15'u32
  OP_LOAD32* = 16'u32
  OP_LOAD8_U* = 17'u32
  OP_STORE32* = 18'u32
  OP_STORE8* = 19'u32
  OP_JMP* = 20'u32
  OP_BR_IF* = 21'u32
  OP_BR_IF_NOT* = 22'u32

  OP_CALL* = 24'u32
  OP_RETURN_CALL* = 25'u32
  OP_CALL_INDIRECT* = 26'u32
  OP_RETURN_CALL_INDIRECT* = 27'u32
  OP_RETURN* = 28'u32
  OP_GLOBAL_GET* = 29'u32
  OP_GLOBAL_SET* = 30'u32
  OP_MEM_SIZE* = 31'u32
  OP_MEM_GROW* = 32'u32
  OP_MEM_COPY* = 33'u32
  OP_MEM_FILL* = 34'u32
  OP_UNREACHABLE* = 35'u32

  MAX_TYPES* = 32
  MAX_FUNCS* = 64
  MAX_GLOBALS* = 16
  MAX_TABLE* = 64
  MAX_DATA* = 32
  MAX_OPS* = 2048

type
  OpEntry* = object
    op*: uint32
    imm1*: int32
    imm2*: int64

  FuncType* = object
    nParams*: uint8
    nResults*: uint8
    params*: array[8, uint8]
    results*: array[4, uint8]

  GuestFunc* = object
    typeIdx*: uint32
    nParams*: uint32
    nLocalsTotal*: uint32
    codeStart*: uint32
    codeLen*: uint32

  GuestGlobal* = object
    valType*: uint8
    mutable*: bool
    initVal*: int64
    curVal*: int64

  DataSeg* = object
    guestOffset*: uint32
    hostPtr*: ptr UncheckedArray[uint8]
    length*: uint32

  WasmModule* = object
    numTypes*: int32
    types*: array[MAX_TYPES, FuncType]
    numFuncs*: int32
    funcs*: array[MAX_FUNCS, GuestFunc]
    initMemPages*: int32
    numGlobals*: int32
    globals*: array[MAX_GLOBALS, GuestGlobal]
    mainFuncIdx*: int32
    tableLen*: int32
    table*: array[MAX_TABLE, int32]
    numData*: int32
    dataSegs*: array[MAX_DATA, DataSeg]
    numOps*: int32
    ops*: array[MAX_OPS, OpEntry]

  ByteReader = object
    data: ptr UncheckedArray[uint8]
    len: int32
    pos: int32

proc readU8(r: var ByteReader): uint8 {.inline.} =
  if r.pos < r.len:
    result = r.data[r.pos]
    r.pos += 1
  else:
    result = 0

proc readU32Leb(r: var ByteReader): uint32 =
  var res = 0'u32
  var shift = 0
  while r.pos < r.len:
    let b = r.readU8()
    res = res or (uint32(b and 0x7f'u8) shl shift)
    if (b and 0x80'u8) == 0:
      break
    shift += 7
  res

proc readS32Leb(r: var ByteReader): int32 =
  var res = 0'u32
  var shift = 0
  var b = 0'u8
  while r.pos < r.len:
    b = r.readU8()
    res = res or (uint32(b and 0x7f'u8) shl shift)
    shift += 7
    if (b and 0x80'u8) == 0:
      break
  if shift < 32 and (b and 0x40'u8) != 0:
    res = res or (not 0'u32 shl shift)
  cast[int32](res)

proc readS64Leb(r: var ByteReader): int64 =
  var res = 0'u64
  var shift = 0
  var b = 0'u8
  while r.pos < r.len:
    b = r.readU8()
    res = res or (uint64(b and 0x7f'u8) shl shift)
    shift += 7
    if (b and 0x80'u8) == 0:
      break
  if shift < 64 and (b and 0x40'u8) != 0:
    res = res or (not 0'u64 shl shift)
  cast[int64](res)

type
  CtrlFrame = object
    kind: uint8   # 0=block, 1=loop, 2=if
    id: int32
    startPc: int32
    elsePc: int32

  PendingPatch = object
    pc: int32
    frameId: int32

proc decodeFuncBody(r: var ByteReader, bodyEnd: int32, m: ptr WasmModule, fIdx: int32) =
  let declCount = int32(r.readU32Leb())
  var extraLocals = 0'u32
  for i in 0 ..< declCount:
    let cnt = r.readU32Leb()
    discard r.readU8()
    extraLocals += cnt
  let nParams = m.funcs[fIdx].nParams
  m.funcs[fIdx].nLocalsTotal = nParams + extraLocals
  let codeBase = m.numOps
  m.funcs[fIdx].codeStart = uint32(codeBase)

  var ctrl: array[64, CtrlFrame]
  var ctrlTop = 0'i32
  var nextFrameId = 1'i32
  var patches: array[128, PendingPatch]
  var nPatches = 0'i32

  template emit(opVal: uint32, i1: int32 = 0, i2: int64 = 0): int32 =
    let idx = m.numOps
    if idx < MAX_OPS:
      m.ops[idx] = OpEntry(op: opVal, imm1: i1, imm2: i2)
      m.numOps += 1
    idx

  while r.pos < bodyEnd:
    let b = r.readU8()
    case b
    of 0x00'u8:
      discard emit(OP_UNREACHABLE)
    of 0x01'u8:
      discard emit(OP_NOP)
    of 0x02'u8: # block
      discard r.readS32Leb()
      let pc = emit(OP_NOP)
      ctrl[ctrlTop] = CtrlFrame(kind: 0, id: nextFrameId, startPc: pc, elsePc: -1)
      ctrlTop += 1
      nextFrameId += 1
    of 0x03'u8: # loop
      discard r.readS32Leb()
      let pc = emit(OP_NOP)
      ctrl[ctrlTop] = CtrlFrame(kind: 1, id: nextFrameId, startPc: pc, elsePc: -1)
      ctrlTop += 1
      nextFrameId += 1
    of 0x04'u8: # if
      discard r.readS32Leb()
      let pc = emit(OP_BR_IF_NOT, 0)
      ctrl[ctrlTop] = CtrlFrame(kind: 2, id: nextFrameId, startPc: pc, elsePc: -1)
      ctrlTop += 1
      nextFrameId += 1
    of 0x05'u8: # else
      let pc = emit(OP_JMP, 0)
      if ctrlTop > 0:
        ctrl[ctrlTop - 1].elsePc = pc
        let ifPc = ctrl[ctrlTop - 1].startPc
        m.ops[ifPc].imm1 = pc + 1
    of 0x0b'u8: # end
      if ctrlTop == 0:
        discard emit(OP_RETURN)
        break
      else:
        ctrlTop -= 1
        let fr = ctrl[ctrlTop]
        let pc = emit(OP_NOP)
        if fr.kind == 2:
          if fr.elsePc >= 0:
            m.ops[fr.elsePc].imm1 = pc + 1
          else:
            m.ops[fr.startPc].imm1 = pc + 1
        for p in 0 ..< nPatches:
          if patches[p].frameId == fr.id:
            m.ops[patches[p].pc].imm1 = pc + 1
    of 0x0c'u8, 0x0d'u8: # br, br_if
      let depth = int32(r.readU32Leb())
      let opKind = if b == 0x0c'u8: OP_JMP else: OP_BR_IF
      let targetIdx = ctrlTop - 1 - depth
      if targetIdx >= 0:
        let fr = ctrl[targetIdx]
        if fr.kind == 1: # loop -> jump back to loop start + 1
          discard emit(opKind, fr.startPc + 1)
        else:
          let pc = emit(opKind, 0)
          if nPatches < 128:
            patches[nPatches] = PendingPatch(pc: pc, frameId: fr.id)
            nPatches += 1
      else:
        discard emit(OP_RETURN)
    of 0x0f'u8:
      discard emit(OP_RETURN)
    of 0x10'u8:
      let f = int32(r.readU32Leb())
      discard emit(OP_CALL, f)
    of 0x11'u8:
      let t = int32(r.readU32Leb())
      let tbl = int64(r.readU32Leb())
      discard emit(OP_CALL_INDIRECT, t, tbl)
    of 0x12'u8:
      let f = int32(r.readU32Leb())
      discard emit(OP_RETURN_CALL, f)
    of 0x13'u8:
      let t = int32(r.readU32Leb())
      let tbl = int64(r.readU32Leb())
      discard emit(OP_RETURN_CALL_INDIRECT, t, tbl)
    of 0x1a'u8:
      discard emit(OP_DROP)
    of 0x20'u8:
      discard emit(OP_LOCAL_GET, int32(r.readU32Leb()))
    of 0x21'u8:
      discard emit(OP_LOCAL_SET, int32(r.readU32Leb()))
    of 0x22'u8:
      discard emit(OP_LOCAL_TEE, int32(r.readU32Leb()))
    of 0x23'u8:
      discard emit(OP_GLOBAL_GET, int32(r.readU32Leb()))
    of 0x24'u8:
      discard emit(OP_GLOBAL_SET, int32(r.readU32Leb()))
    of 0x28'u8: # i32.load
      discard r.readU32Leb()
      discard emit(OP_LOAD32, int32(r.readU32Leb()))
    of 0x2d'u8: # i32.load8_u
      discard r.readU32Leb()
      discard emit(OP_LOAD8_U, int32(r.readU32Leb()))
    of 0x36'u8: # i32.store
      discard r.readU32Leb()
      discard emit(OP_STORE32, int32(r.readU32Leb()))
    of 0x3a'u8: # i32.store8
      discard r.readU32Leb()
      discard emit(OP_STORE8, int32(r.readU32Leb()))
    of 0x3f'u8: # memory.size
      discard r.readU32Leb()
      discard emit(OP_MEM_SIZE)
    of 0x40'u8: # memory.grow
      discard r.readU32Leb()
      discard emit(OP_MEM_GROW)
    of 0x41'u8:
      discard emit(OP_I32_CONST, r.readS32Leb())
    of 0x42'u8:
      discard emit(OP_I64_CONST, 0, r.readS64Leb())
    of 0x45'u8: discard emit(OP_I32_CMP, 0) # eqz
    of 0x46'u8: discard emit(OP_I32_CMP, 1) # eq
    of 0x47'u8: discard emit(OP_I32_CMP, 5) # ne
    of 0x48'u8: discard emit(OP_I32_CMP, 2) # lt_s
    of 0x49'u8: discard emit(OP_I32_CMP, 6) # lt_u
    of 0x4a'u8: discard emit(OP_I32_CMP, 7) # gt_s
    of 0x4c'u8: discard emit(OP_I32_CMP, 3) # le_s
    of 0x4e'u8: discard emit(OP_I32_CMP, 4) # ge_s
    of 0x6a'u8: discard emit(OP_I32_ADD)
    of 0x6b'u8: discard emit(OP_I32_SUB)
    of 0x6c'u8: discard emit(OP_I32_MUL)
    of 0x71'u8: discard emit(OP_I32_AND)
    of 0x72'u8: discard emit(OP_I32_OR)
    of 0x73'u8: discard emit(OP_I32_XOR)
    of 0x74'u8: discard emit(OP_I32_SHL)
    of 0x7c'u8: discard emit(OP_I64_ALU, 0) # i64.add
    of 0x7d'u8: discard emit(OP_I64_ALU, 1) # i64.sub
    of 0x7e'u8: discard emit(OP_I64_ALU, 2) # i64.mul
    of 0x85'u8: discard emit(OP_I64_ALU, 3) # i64.xor
    of 0xac'u8: discard emit(OP_I64_ALU, 4) # extend_i32_s
    of 0xad'u8: discard emit(OP_I64_ALU, 5) # extend_i32_u
    of 0xa7'u8: discard emit(OP_I64_ALU, 6) # wrap_i64
    of 0xfc'u8:
      let sub = r.readU32Leb()
      if sub == 0x0a'u32:
        discard r.readU32Leb()
        discard r.readU32Leb()
        discard emit(OP_MEM_COPY)
      elif sub == 0x0b'u32:
        discard r.readU32Leb()
        discard emit(OP_MEM_FILL)
    else:
      discard emit(OP_NOP)

  m.funcs[fIdx].codeLen = uint32(m.numOps - codeBase)

proc parseWasmModule*(data: ptr UncheckedArray[uint8], len: int32, m: ptr WasmModule): bool =
  if len < 8: return false
  if data[0] != 0x00'u8 or data[1] != 0x61'u8 or data[2] != 0x73'u8 or data[3] != 0x6d'u8:
    return false
  m.numTypes = 0
  m.numFuncs = 0
  m.initMemPages = 1
  m.numGlobals = 0
  m.mainFuncIdx = 0
  m.tableLen = 0
  m.numData = 0
  m.numOps = 0
  for i in 0 ..< MAX_TABLE:
    m.table[i] = -1

  var r = ByteReader(data: data, len: len, pos: 8)
  while r.pos < r.len:
    let secId = r.readU8()
    let secLen = int32(r.readU32Leb())
    let secEnd = r.pos + secLen
    case secId
    of 1'u8: # Type
      let cnt = int32(r.readU32Leb())
      m.numTypes = cnt
      for i in 0 ..< cnt:
        discard r.readU8() # 0x60
        let np = int32(r.readU32Leb())
        m.types[i].nParams = uint8(np)
        for p in 0 ..< np:
          m.types[i].params[p] = r.readU8()
        let nr = int32(r.readU32Leb())
        m.types[i].nResults = uint8(nr)
        for k in 0 ..< nr:
          m.types[i].results[k] = r.readU8()
    of 3'u8: # Function
      let cnt = int32(r.readU32Leb())
      m.numFuncs = cnt
      for i in 0 ..< cnt:
        let tid = r.readU32Leb()
        m.funcs[i].typeIdx = tid
        m.funcs[i].nParams = uint32(m.types[tid].nParams)
    of 5'u8: # Memory
      let cnt = int32(r.readU32Leb())
      if cnt > 0:
        let flags = r.readU8()
        m.initMemPages = int32(r.readU32Leb())
        if (flags and 1'u8) != 0:
          discard r.readU32Leb()
    of 6'u8: # Global
      let cnt = int32(r.readU32Leb())
      m.numGlobals = cnt
      for i in 0 ..< cnt:
        let vt = r.readU8()
        let mutFlag = r.readU8() != 0
        var initV = 0'i64
        while r.pos < secEnd:
          let op = r.readU8()
          if op == 0x41'u8: initV = int64(r.readS32Leb())
          elif op == 0x42'u8: initV = r.readS64Leb()
          elif op == 0x0b'u8: break
        m.globals[i] = GuestGlobal(valType: vt, mutable: mutFlag, initVal: initV, curVal: initV)
    of 7'u8: # Export
      let cnt = int32(r.readU32Leb())
      for i in 0 ..< cnt:
        let nlen = int32(r.readU32Leb())
        var isMain = nlen == 4
        if isMain and r.pos + 4 <= secEnd:
          if data[r.pos] != uint8('m') or data[r.pos+1] != uint8('a') or
             data[r.pos+2] != uint8('i') or data[r.pos+3] != uint8('n'):
            isMain = false
        r.pos += nlen
        let kind = r.readU8()
        let idx = int32(r.readU32Leb())
        if kind == 0'u8 and isMain:
          m.mainFuncIdx = idx
    of 9'u8: # Element
      let cnt = int32(r.readU32Leb())
      for i in 0 ..< cnt:
        let flags = r.readU32Leb()
        var offset = 0'i32
        if (flags and 1'u32) == 0:
          while r.pos < secEnd:
            let op = r.readU8()
            if op == 0x41'u8: offset = r.readS32Leb()
            elif op == 0x0b'u8: break
        let nElems = int32(r.readU32Leb())
        for k in 0 ..< nElems:
          let fIdx = int32(r.readU32Leb())
          if offset + k < MAX_TABLE:
            m.table[offset + k] = fIdx
            if offset + k + 1 > m.tableLen:
              m.tableLen = offset + k + 1
    of 10'u8: # Code
      let cnt = int32(r.readU32Leb())
      for i in 0 ..< cnt:
        let bSize = int32(r.readU32Leb())
        let bEnd = r.pos + bSize
        decodeFuncBody(r, bEnd, m, i)
        r.pos = bEnd
    of 11'u8: # Data
      let cnt = int32(r.readU32Leb())
      m.numData = cnt
      for i in 0 ..< cnt:
        let flags = r.readU32Leb()
        var offset = 0'u32
        if flags == 0'u32:
          while r.pos < secEnd:
            let op = r.readU8()
            if op == 0x41'u8: offset = uint32(r.readS32Leb())
            elif op == 0x0b'u8: break
        let dLen = r.readU32Leb()
        m.dataSegs[i] = DataSeg(
          guestOffset: offset,
          hostPtr: cast[ptr UncheckedArray[uint8]](addr data[r.pos]),
          length: dLen
        )
        r.pos += int32(dLen)
    else:
      discard
    r.pos = secEnd
  true
