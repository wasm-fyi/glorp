type
  OpKind* = enum
    opLocalGet
    opLocalSet
    opI32Const
    opI64Const
    opI32Add
    opI32Sub
    opI32Mul
    opI32Load
    opI32Load8S
    opI32Load8U
    opI32Load16S
    opI32Load16U
    opI32Extend8S
    opI32Extend16S
    opI64Extend32S
    opV128Load
    opV128Load8x8S
    opV128Load8x8U
    opV128Load16x4S
    opV128Load16x4U
    opV128Load32x2S
    opV128Load32x2U
    opV128Load8Splat
    opV128Load16Splat
    opV128Load32Splat
    opV128Load64Zero
    opV128Const
    opV128Store
    opI8x16Splat
    opI16x8Splat
    opI32x4Splat
    opI16x8ExtendLowI8x16S
    opI16x8ExtendLowI8x16U
    opI32x4ExtendLowI16x8S
    opI32x4ExtendLowI16x8U
    opI64x2ExtendLowI32x4S
    opI64x2ExtendLowI32x4U
    opI16x8ReplaceLane
    opI32x4ReplaceLane
    opI64x2ReplaceLane
    opI8x16Shuffle
    opI8x16Swizzle
    opI16x8Add
    opI32x4Add
    opI32x4DotI16x8S
    opV128Xor
    opMemoryCopy
    opMemoryFill
    opReturn
    opDrop

  IrNode* = object
    id*: int32
    op*: OpKind
    imm0*: int64
    align*: uint32
    offset*: uint32
    lane*: uint8
    mask*: array[16, uint8]
    inputs*: seq[int32]
    useCount*: int32
    dead*: bool

  IrGraph* = object
    nodes*: seq[IrNode]
    roots*: seq[int32]
    numLocals*: int32

  ByteWriter* = object
    data*: seq[uint8]

proc writeByte*(w: var ByteWriter, b: uint8) =
  w.data.add(b)

proc writeUleb*(w: var ByteWriter, val: uint32) =
  var v = val
  while true:
    var b = uint8(v and 0x7Fu32)
    v = v shr 7
    if v != 0'u32:
      b = b or 0x80'u8
    w.data.add(b)
    if v == 0'u32:
      break

proc writeSleb*(w: var ByteWriter, val: int64) =
  var v = val
  var more = true
  while more:
    var b = uint8(v and 0x7F'i64)
    v = v shr 7
    let signBit = (b and 0x40'u8) != 0'u8
    if (v == 0'i64 and not signBit) or (v == -1'i64 and signBit):
      more = false
    else:
      b = b or 0x80'u8
    w.data.add(b)

type
  ByteReader* = object
    data*: seq[uint8]
    pos*: int

proc atEnd*(r: ByteReader): bool {.inline.} =
  r.pos >= r.data.len

proc readByte*(r: var ByteReader): uint8 {.inline.} =
  result = r.data[r.pos]
  inc r.pos

proc readUleb*(r: var ByteReader): uint32 =
  var res = 0'u32
  var shift = 0'u32
  while r.pos < r.data.len:
    let b = r.readByte()
    res = res or (uint32(b and 0x7F'u8) shl shift)
    if (b and 0x80'u8) == 0'u8:
      break
    shift += 7'u32
  res

proc readSleb*(r: var ByteReader): int64 =
  var res = 0'i64
  var shift = 0
  var b = 0'u8
  while r.pos < r.data.len:
    b = r.readByte()
    res = res or (int64(b and 0x7F'u8) shl shift)
    shift += 7
    if (b and 0x80'u8) == 0'u8:
      break
  if shift < 64 and (b and 0x40'u8) != 0'u8:
    res = res or (not 0'i64 shl shift)
  res

proc addNode*(g: var IrGraph, node: IrNode): int32 =
  var n = node
  n.id = int32(g.nodes.len)
  g.nodes.add(n)
  n.id

proc emitOpToGraph(g: var IrGraph, stack: var seq[int32], r: var ByteReader) =
  let op = r.readByte()
  case op
  of 0x0F'u8: # return
    var args: seq[int32] = @[]
    if stack.len > 0:
      args.add(stack.pop())
    let nid = g.addNode(IrNode(op: opReturn, inputs: args))
    g.roots.add(nid)
  of 0x1A'u8: # drop
    let v = stack.pop()
    let nid = g.addNode(IrNode(op: opDrop, inputs: @[v]))
    g.roots.add(nid)
  of 0x20'u8: # local.get
    let idx = int64(r.readUleb())
    let nid = g.addNode(IrNode(op: opLocalGet, imm0: idx))
    stack.add(nid)
  of 0x21'u8: # local.set
    let idx = int64(r.readUleb())
    let v = stack.pop()
    let nid = g.addNode(IrNode(op: opLocalSet, imm0: idx, inputs: @[v]))
    g.roots.add(nid)
  of 0x41'u8: # i32.const
    let v = r.readSleb()
    stack.add(g.addNode(IrNode(op: opI32Const, imm0: v)))
  of 0x42'u8: # i64.const
    let v = r.readSleb()
    stack.add(g.addNode(IrNode(op: opI64Const, imm0: v)))
  of 0x6A'u8: # i32.add
    let b = stack.pop()
    let a = stack.pop()
    stack.add(g.addNode(IrNode(op: opI32Add, inputs: @[a, b])))
  of 0x6B'u8: # i32.sub
    let b = stack.pop()
    let a = stack.pop()
    stack.add(g.addNode(IrNode(op: opI32Sub, inputs: @[a, b])))
  of 0x6C'u8: # i32.mul
    let b = stack.pop()
    let a = stack.pop()
    stack.add(g.addNode(IrNode(op: opI32Mul, inputs: @[a, b])))
  of 0x28'u8, 0x2C'u8, 0x2D'u8, 0x2E'u8, 0x2F'u8:
    let align = r.readUleb()
    let offset = r.readUleb()
    let addrId = stack.pop()
    let kind = case op
      of 0x28'u8: opI32Load
      of 0x2C'u8: opI32Load8S
      of 0x2D'u8: opI32Load8U
      of 0x2E'u8: opI32Load16S
      else: opI32Load16U
    stack.add(g.addNode(IrNode(op: kind, align: align, offset: offset, inputs: @[addrId])))
  of 0xC0'u8: # i32.extend8_s
    let a = stack.pop()
    stack.add(g.addNode(IrNode(op: opI32Extend8S, inputs: @[a])))
  of 0xC1'u8: # i32.extend16_s
    let a = stack.pop()
    stack.add(g.addNode(IrNode(op: opI32Extend16S, inputs: @[a])))
  of 0xC4'u8: # i64.extend32_s
    let a = stack.pop()
    stack.add(g.addNode(IrNode(op: opI64Extend32S, inputs: @[a])))
  of 0xFC'u8:
    let sub = r.readUleb()
    case sub
    of 10'u32: # memory.copy
      discard r.readByte()
      discard r.readByte()
      let n = stack.pop()
      let s = stack.pop()
      let d = stack.pop()
      let nid = g.addNode(IrNode(op: opMemoryCopy, inputs: @[d, s, n]))
      g.roots.add(nid)
    of 11'u32: # memory.fill
      discard r.readByte()
      let n = stack.pop()
      let v = stack.pop()
      let d = stack.pop()
      let nid = g.addNode(IrNode(op: opMemoryFill, inputs: @[d, v, n]))
      g.roots.add(nid)
    else:
      discard
  of 0xFD'u8:
    let sub = r.readUleb()
    case sub
    of 0'u32, 1'u32, 2'u32, 3'u32, 4'u32, 5'u32, 6'u32,
       7'u32, 8'u32, 9'u32, 92'u32:
      let align = r.readUleb()
      let offset = r.readUleb()
      let addrId = stack.pop()
      let kind = case sub
        of 0'u32: opV128Load
        of 1'u32: opV128Load8x8S
        of 2'u32: opV128Load8x8U
        of 3'u32: opV128Load16x4S
        of 4'u32: opV128Load16x4U
        of 5'u32: opV128Load32x2S
        of 6'u32: opV128Load32x2U
        of 7'u32: opV128Load8Splat
        of 8'u32: opV128Load16Splat
        of 9'u32: opV128Load32Splat
        else: opV128Load64Zero
      stack.add(g.addNode(IrNode(op: kind, align: align, offset: offset, inputs: @[addrId])))
    of 11'u32: # v128.store
      let align = r.readUleb()
      let offset = r.readUleb()
      let val = stack.pop()
      let addrId = stack.pop()
      let nid = g.addNode(IrNode(op: opV128Store, align: align, offset: offset, inputs: @[addrId, val]))
      g.roots.add(nid)
    of 12'u32: # v128.const
      var mask: array[16, uint8]
      for i in 0 ..< 16:
        mask[i] = r.readByte()
      stack.add(g.addNode(IrNode(op: opV128Const, mask: mask)))
    of 13'u32: # i8x16.shuffle
      var mask: array[16, uint8]
      for i in 0 ..< 16:
        mask[i] = r.readByte()
      let b = stack.pop()
      let a = stack.pop()
      stack.add(g.addNode(IrNode(op: opI8x16Shuffle, mask: mask, inputs: @[a, b])))
    of 14'u32: # i8x16.swizzle
      let b = stack.pop()
      let a = stack.pop()
      stack.add(g.addNode(IrNode(op: opI8x16Swizzle, inputs: @[a, b])))
    of 15'u32, 16'u32, 17'u32:
      let a = stack.pop()
      let kind = case sub
        of 15'u32: opI8x16Splat
        of 16'u32: opI16x8Splat
        else: opI32x4Splat
      stack.add(g.addNode(IrNode(op: kind, inputs: @[a])))
    of 24'u32, 26'u32, 28'u32: # replace_lane i16x8 / i32x4 / i64x2
      let lane = r.readByte()
      let val = stack.pop()
      let vec = stack.pop()
      let kind = case sub
        of 24'u32: opI16x8ReplaceLane
        of 26'u32: opI32x4ReplaceLane
        else: opI64x2ReplaceLane
      stack.add(g.addNode(IrNode(op: kind, lane: lane, inputs: @[vec, val])))
    of 135'u32, 136'u32, 167'u32, 168'u32, 199'u32, 200'u32:
      let a = stack.pop()
      let kind = case sub
        of 135'u32: opI16x8ExtendLowI8x16S
        of 136'u32: opI16x8ExtendLowI8x16U
        of 167'u32: opI32x4ExtendLowI16x8S
        of 168'u32: opI32x4ExtendLowI16x8U
        of 199'u32: opI64x2ExtendLowI32x4S
        else: opI64x2ExtendLowI32x4U
      stack.add(g.addNode(IrNode(op: kind, inputs: @[a])))
    of 142'u32: # i16x8.add
      let b = stack.pop()
      let a = stack.pop()
      stack.add(g.addNode(IrNode(op: opI16x8Add, inputs: @[a, b])))
    of 174'u32: # i32x4.add
      let b = stack.pop()
      let a = stack.pop()
      stack.add(g.addNode(IrNode(op: opI32x4Add, inputs: @[a, b])))
    of 186'u32: # i32x4.dot_i16x8_s
      let b = stack.pop()
      let a = stack.pop()
      stack.add(g.addNode(IrNode(op: opI32x4DotI16x8S, inputs: @[a, b])))
    of 81'u32: # v128.xor
      let b = stack.pop()
      let a = stack.pop()
      stack.add(g.addNode(IrNode(op: opV128Xor, inputs: @[a, b])))
    else:
      discard
  else:
    discard

proc decodeFuncToIr*(bytecode: seq[uint8], numLocals: int32): IrGraph =
  var g = IrGraph(numLocals: numLocals)
  var r = ByteReader(data: bytecode, pos: 0)
  var stack: seq[int32] = @[]
  while not r.atEnd():
    let b = r.data[r.pos]
    if b == 0x0B'u8:
      inc r.pos
      break
    emitOpToGraph(g, stack, r)
  while stack.len > 0:
    let top = stack.pop()
    let nid = g.addNode(IrNode(op: opDrop, inputs: @[top]))
    g.roots.add(nid)
  g

proc emitNodeRec(g: IrGraph, nid: int32, w: var ByteWriter) =
  let n = g.nodes[nid]
  for inp in n.inputs:
    emitNodeRec(g, inp, w)
  case n.op
  of opLocalGet:
    w.writeByte(0x20'u8)
    w.writeUleb(uint32(n.imm0))
  of opLocalSet:
    w.writeByte(0x21'u8)
    w.writeUleb(uint32(n.imm0))
  of opI32Const:
    w.writeByte(0x41'u8)
    w.writeSleb(n.imm0)
  of opI64Const:
    w.writeByte(0x42'u8)
    w.writeSleb(n.imm0)
  of opI32Add: w.writeByte(0x6A'u8)
  of opI32Sub: w.writeByte(0x6B'u8)
  of opI32Mul: w.writeByte(0x6C'u8)
  of opI32Load:
    w.writeByte(0x28'u8); w.writeUleb(n.align); w.writeUleb(n.offset)
  of opI32Load8S:
    w.writeByte(0x2C'u8); w.writeUleb(n.align); w.writeUleb(n.offset)
  of opI32Load8U:
    w.writeByte(0x2D'u8); w.writeUleb(n.align); w.writeUleb(n.offset)
  of opI32Load16S:
    w.writeByte(0x2E'u8); w.writeUleb(n.align); w.writeUleb(n.offset)
  of opI32Load16U:
    w.writeByte(0x2F'u8); w.writeUleb(n.align); w.writeUleb(n.offset)
  of opI32Extend8S: w.writeByte(0xC0'u8)
  of opI32Extend16S: w.writeByte(0xC1'u8)
  of opI64Extend32S: w.writeByte(0xC4'u8)
  of opV128Load:
    w.writeByte(0xFD'u8); w.writeUleb(0'u32); w.writeUleb(n.align); w.writeUleb(n.offset)
  of opV128Load8x8S:
    w.writeByte(0xFD'u8); w.writeUleb(1'u32); w.writeUleb(n.align); w.writeUleb(n.offset)
  of opV128Load8x8U:
    w.writeByte(0xFD'u8); w.writeUleb(2'u32); w.writeUleb(n.align); w.writeUleb(n.offset)
  of opV128Load16x4S:
    w.writeByte(0xFD'u8); w.writeUleb(3'u32); w.writeUleb(n.align); w.writeUleb(n.offset)
  of opV128Load16x4U:
    w.writeByte(0xFD'u8); w.writeUleb(4'u32); w.writeUleb(n.align); w.writeUleb(n.offset)
  of opV128Load32x2S:
    w.writeByte(0xFD'u8); w.writeUleb(5'u32); w.writeUleb(n.align); w.writeUleb(n.offset)
  of opV128Load32x2U:
    w.writeByte(0xFD'u8); w.writeUleb(6'u32); w.writeUleb(n.align); w.writeUleb(n.offset)
  of opV128Load8Splat:
    w.writeByte(0xFD'u8); w.writeUleb(7'u32); w.writeUleb(n.align); w.writeUleb(n.offset)
  of opV128Load16Splat:
    w.writeByte(0xFD'u8); w.writeUleb(8'u32); w.writeUleb(n.align); w.writeUleb(n.offset)
  of opV128Load32Splat:
    w.writeByte(0xFD'u8); w.writeUleb(9'u32); w.writeUleb(n.align); w.writeUleb(n.offset)
  of opV128Load64Zero:
    w.writeByte(0xFD'u8); w.writeUleb(92'u32); w.writeUleb(n.align); w.writeUleb(n.offset)
  of opV128Const:
    w.writeByte(0xFD'u8); w.writeUleb(12'u32)
    for b in n.mask: w.writeByte(b)
  of opV128Store:
    w.writeByte(0xFD'u8); w.writeUleb(11'u32); w.writeUleb(n.align); w.writeUleb(n.offset)
  of opI8x16Splat: w.writeByte(0xFD'u8); w.writeUleb(15'u32)
  of opI16x8Splat: w.writeByte(0xFD'u8); w.writeUleb(16'u32)
  of opI32x4Splat: w.writeByte(0xFD'u8); w.writeUleb(17'u32)
  of opI16x8ExtendLowI8x16S: w.writeByte(0xFD'u8); w.writeUleb(135'u32)
  of opI16x8ExtendLowI8x16U: w.writeByte(0xFD'u8); w.writeUleb(136'u32)
  of opI32x4ExtendLowI16x8S: w.writeByte(0xFD'u8); w.writeUleb(167'u32)
  of opI32x4ExtendLowI16x8U: w.writeByte(0xFD'u8); w.writeUleb(168'u32)
  of opI64x2ExtendLowI32x4S: w.writeByte(0xFD'u8); w.writeUleb(199'u32)
  of opI64x2ExtendLowI32x4U: w.writeByte(0xFD'u8); w.writeUleb(200'u32)
  of opI16x8ReplaceLane:
    w.writeByte(0xFD'u8); w.writeUleb(24'u32); w.writeByte(n.lane)
  of opI32x4ReplaceLane:
    w.writeByte(0xFD'u8); w.writeUleb(26'u32); w.writeByte(n.lane)
  of opI64x2ReplaceLane:
    w.writeByte(0xFD'u8); w.writeUleb(28'u32); w.writeByte(n.lane)
  of opI8x16Shuffle:
    w.writeByte(0xFD'u8); w.writeUleb(13'u32)
    for b in n.mask: w.writeByte(b)
  of opI8x16Swizzle: w.writeByte(0xFD'u8); w.writeUleb(14'u32)
  of opI16x8Add: w.writeByte(0xFD'u8); w.writeUleb(142'u32)
  of opI32x4Add: w.writeByte(0xFD'u8); w.writeUleb(174'u32)
  of opI32x4DotI16x8S: w.writeByte(0xFD'u8); w.writeUleb(186'u32)
  of opV128Xor: w.writeByte(0xFD'u8); w.writeUleb(81'u32)
  of opMemoryCopy:
    w.writeByte(0xFC'u8); w.writeUleb(10'u32); w.writeByte(0'u8); w.writeByte(0'u8)
  of opMemoryFill:
    w.writeByte(0xFC'u8); w.writeUleb(11'u32); w.writeByte(0'u8)
  of opReturn: w.writeByte(0x0F'u8)
  of opDrop: w.writeByte(0x1A'u8)

proc encodeIrToWasm*(g: IrGraph): seq[uint8] =
  var w = ByteWriter(data: @[])
  for rid in g.roots:
    if not g.nodes[rid].dead:
      emitNodeRec(g, rid, w)
  w.writeByte(0x0B'u8)
  w.data
