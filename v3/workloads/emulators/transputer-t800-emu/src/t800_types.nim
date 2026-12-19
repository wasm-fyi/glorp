const
  MEM_SIZE* = 65536
  MEM_MASK* = 65535'u32
  NUM_NODES* = 4

  # T800 special constants (0x80000000 = MinInt / NotProcess.p)
  MINT* = cast[int32](0x80000000'u32)
  NOT_PROCESS_P* = MINT
  ENABLING_P* = cast[int32](0x80000001'u32)
  WAITING_P* = cast[int32](0x80000002'u32)
  DISABLING_P* = cast[int32](0x80000003'u32)
  TIME_SET_P* = cast[int32](0x80000001'u32)
  TIME_NOT_SET_P* = cast[int32](0x80000002'u32)
  READY_P* = cast[int32](0x80000003'u32)

  # External hardware link base addresses in T800 memory map (word offsets 0..3 = links 0..3 out, 4..7 = links 0..3 in)
  LINK0_OUT* = cast[int32](0x80000000'u32)
  LINK1_OUT* = cast[int32](0x80000004'u32)
  LINK2_OUT* = cast[int32](0x80000008'u32)
  LINK3_OUT* = cast[int32](0x8000000C'u32)
  LINK0_IN*  = cast[int32](0x80000010'u32)
  LINK1_IN*  = cast[int32](0x80000014'u32)
  LINK2_IN*  = cast[int32](0x80000018'u32)
  LINK3_IN*  = cast[int32](0x8000001C'u32)

  # Workspace negative slot offsets (in 4-byte words)
  WS_IPTR* = -1
  WS_LINK* = -2
  WS_STATE* = -3
  WS_TLINK* = -4
  WS_ALT_CHAN* = -5

type
  ExtLink* = object
    ## Bidirectional point-to-point Occam hardware link connecting (srcNode, srcLink) <-> (dstNode, dstLink)
    outWaiting*: bool
    inWaiting*: bool
    outNode*: int32
    outWptr*: int32
    outAddr*: int32
    outLen*: int32
    inNode*: int32
    inWptr*: int32
    inAddr*: int32
    inLen*: int32

  T800Node* = object
    id*: int32
    mem*: array[MEM_SIZE, uint8]
    # Integer evaluation stack & registers
    areg*: int32
    breg*: int32
    creg*: int32
    oreg*: int32
    wptr*: int32
    iptr*: int32
    # 3-register IEEE-754 FPU stack
    fareg*: float32
    fbreg*: float32
    fcreg*: float32
    # Dual-priority hardware scheduler queues (0 = High, 1 = Low)
    pri*: int32
    highFptr*: int32
    highBptr*: int32
    lowFptr*: int32
    lowBptr*: int32
    timerQ*: int32
    hiTimer*: uint32
    loTimer*: uint32
    sliceTicks*: int32
    idle*: bool
    halted*: bool
    errFlag*: bool
    # Link mapping: link 0..3 -> link index in global ExtLink array + side (0=A, 1=B)
    linkIdx*: array[4, int32]
    linkSide*: array[4, int32]

  T800Cluster* = object
    nodes*: array[NUM_NODES, T800Node]
    links*: array[4, ExtLink] # 4 ring links: 0<->1, 1<->2, 2<->3, 3<->0
    statInstrs*: uint64
    statRendezvous*: uint64
    statExtLinks*: uint64
    statAltSelects*: uint64
    statPreemptions*: uint64
    statMove2d*: uint64
    statFpuOps*: uint64
    statSpawns*: uint64

proc glorp_heap_reset*() {.importc, cdecl.}
proc XXH64*(input: pointer, length: csize_t, seed: uint64): uint64 {.importc, cdecl.}
proc t800_move2d_simd*(
  mem: ptr uint8, memMask: uint32,
  srcAddr, dstAddr, srcStride, dstStride, width, height: uint32,
  mode: int32
) {.importc, cdecl.}
proc t800_scan_channels_mask*(chanWords4: ptr int32, notProcP: int32): uint32 {.importc, cdecl.}

proc readU8*(n: var T800Node, addr32: int32): uint8 {.inline.} =
  n.mem[int(cast[uint32](addr32) and MEM_MASK)]

proc writeU8*(n: var T800Node, addr32: int32, v: uint8) {.inline.} =
  n.mem[int(cast[uint32](addr32) and MEM_MASK)] = v

proc readI32*(n: var T800Node, addr32: int32): int32 {.inline.} =
  let a = cast[uint32](addr32) and MEM_MASK
  let b0 = uint32(n.mem[int(a)])
  let b1 = uint32(n.mem[int((a + 1'u32) and MEM_MASK)])
  let b2 = uint32(n.mem[int((a + 2'u32) and MEM_MASK)])
  let b3 = uint32(n.mem[int((a + 3'u32) and MEM_MASK)])
  cast[int32](b0 or (b1 shl 8) or (b2 shl 16) or (b3 shl 24))

proc writeI32*(n: var T800Node, addr32: int32, v: int32) {.inline.} =
  let a = cast[uint32](addr32) and MEM_MASK
  let u = cast[uint32](v)
  n.mem[int(a)] = uint8(u and 0xFF'u32)
  n.mem[int((a + 1'u32) and MEM_MASK)] = uint8((u shr 8) and 0xFF'u32)
  n.mem[int((a + 2'u32) and MEM_MASK)] = uint8((u shr 16) and 0xFF'u32)
  n.mem[int((a + 3'u32) and MEM_MASK)] = uint8((u shr 24) and 0xFF'u32)

proc readF32*(n: var T800Node, addr32: int32): float32 {.inline.} =
  cast[float32](readI32(n, addr32))

proc writeF32*(n: var T800Node, addr32: int32, v: float32) {.inline.} =
  writeI32(n, addr32, cast[int32](v))

proc initCluster*(c: var T800Cluster) =
  for i in 0 ..< NUM_NODES:
    c.nodes[i].id = int32(i)
    for k in 0 ..< int(MEM_SIZE):
      c.nodes[i].mem[k] = 0
    c.nodes[i].areg = 0
    c.nodes[i].breg = 0
    c.nodes[i].creg = 0
    c.nodes[i].oreg = 0
    c.nodes[i].wptr = 0
    c.nodes[i].iptr = 0
    c.nodes[i].fareg = 0.0'f32
    c.nodes[i].fbreg = 0.0'f32
    c.nodes[i].fcreg = 0.0'f32
    c.nodes[i].pri = 1
    c.nodes[i].highFptr = NOT_PROCESS_P
    c.nodes[i].highBptr = NOT_PROCESS_P
    c.nodes[i].lowFptr = NOT_PROCESS_P
    c.nodes[i].lowBptr = NOT_PROCESS_P
    c.nodes[i].timerQ = NOT_PROCESS_P
    c.nodes[i].hiTimer = 0
    c.nodes[i].loTimer = 0
    c.nodes[i].sliceTicks = 0
    c.nodes[i].idle = true
    c.nodes[i].halted = false
    c.nodes[i].errFlag = false
    # Ring topology: link 0 -> clockwise (i -> (i+1)&3), link 1 -> counter-clockwise (i -> (i+3)&3)
    c.nodes[i].linkIdx[0] = int32(i)
    c.nodes[i].linkSide[0] = 0
    c.nodes[i].linkIdx[1] = int32((i + 3) and 3)
    c.nodes[i].linkSide[1] = 1
    c.nodes[i].linkIdx[2] = int32(i)
    c.nodes[i].linkSide[2] = 0
    c.nodes[i].linkIdx[3] = int32((i + 3) and 3)
    c.nodes[i].linkSide[3] = 1

  for i in 0 ..< 4:
    c.links[i].outWaiting = false
    c.links[i].inWaiting = false
    c.links[i].outNode = 0
    c.links[i].outWptr = 0
    c.links[i].outAddr = 0
    c.links[i].outLen = 0
    c.links[i].inNode = 0
    c.links[i].inWptr = 0
    c.links[i].inAddr = 0
    c.links[i].inLen = 0

  c.statInstrs = 0
  c.statRendezvous = 0
  c.statExtLinks = 0
  c.statAltSelects = 0
  c.statPreemptions = 0
  c.statMove2d = 0
  c.statFpuOps = 0
  c.statSpawns = 0
