import wasm_ir

proc emitLocalGet(w: var ByteWriter, idx: uint32) =
  w.writeByte(0x20'u8); w.writeUleb(idx)

proc emitI32Const(w: var ByteWriter, v: int64) =
  w.writeByte(0x41'u8); w.writeSleb(v)

proc emitI32Load8(w: var ByteWriter, signed: bool, offset: uint32) =
  w.writeByte(if signed: 0x2C'u8 else: 0x2D'u8)
  w.writeUleb(0'u32); w.writeUleb(offset)

proc emitI32Load16(w: var ByteWriter, signed: bool, offset: uint32) =
  w.writeByte(if signed: 0x2E'u8 else: 0x2F'u8)
  w.writeUleb(1'u32); w.writeUleb(offset)

proc emitSimdZeroVec(w: var ByteWriter) =
  w.writeByte(0xFD'u8); w.writeUleb(12'u32)
  for _ in 0 ..< 16: w.writeByte(0'u8)

proc emitLoad64Zero(w: var ByteWriter, offset: uint32) =
  w.writeByte(0xFD'u8); w.writeUleb(92'u32)
  w.writeUleb(3'u32); w.writeUleb(offset)

proc emitShuffle(w: var ByteWriter, mask: array[16, uint8]) =
  w.writeByte(0xFD'u8); w.writeUleb(13'u32)
  for b in mask: w.writeByte(b)

proc emitReplaceLane(w: var ByteWriter, sub: uint32, lane: uint8) =
  w.writeByte(0xFD'u8); w.writeUleb(sub); w.writeByte(lane)

proc buildKernelCorpus*(): seq[seq[uint8]] =
  result = @[]

  # 1. Scalar 8x i32.load8_u + i16x8.replace_lane -> v128.load8x8_u + dot_i16x8_s
  block:
    var w = ByteWriter(data: @[])
    emitLocalGet(w, 2'u32) # v128.store address
    emitSimdZeroVec(w)
    for k in 0'u8 ..< 8'u8:
      emitLocalGet(w, 0'u32)
      emitI32Const(w, int64(k))
      w.writeByte(0x6A'u8) # i32.add
      emitI32Load8(w, false, 64'u32)
      emitReplaceLane(w, 24'u32, k)
    emitLocalGet(w, 1'u32)
    emitLoad64Zero(w, 0'u32)
    w.writeByte(0xFD'u8); w.writeUleb(135'u32) # i16x8.extend_low_i8x16_s -> v128.load8x8_s
    w.writeByte(0xFD'u8); w.writeUleb(186'u32) # i32x4.dot_i16x8_s
    w.writeByte(0xFD'u8); w.writeUleb(11'u32); w.writeUleb(4'u32); w.writeUleb(0'u32)
    w.writeByte(0x0B'u8)
    result.add(w.data)

  # 2. 4x i32.load16_s + i32x4.replace_lane -> v128.load16x4_s + load32_splat
  block:
    var w = ByteWriter(data: @[])
    emitLocalGet(w, 2'u32) # store addr
    emitSimdZeroVec(w)
    for k in 0'u8 ..< 4'u8:
      emitLocalGet(w, 0'u32)
      emitI32Load16(w, true, 128'u32 + uint32(k) * 2'u32)
      emitReplaceLane(w, 26'u32, k)
    emitLocalGet(w, 1'u32)
    w.writeByte(0x28'u8); w.writeUleb(2'u32); w.writeUleb(16'u32) # i32.load
    w.writeByte(0xFD'u8); w.writeUleb(17'u32) # i32x4.splat -> v128.load32_splat
    w.writeByte(0xFD'u8); w.writeUleb(174'u32) # i32x4.add
    w.writeByte(0xFD'u8); w.writeUleb(11'u32); w.writeUleb(4'u32); w.writeUleb(0'u32)
    w.writeByte(0x0B'u8)
    result.add(w.data)

  # 3. Triple-nested i8x16.shuffle transpose & byte-reverse cascade + identity shuffle
  block:
    var w = ByteWriter(data: @[])
    emitLocalGet(w, 2'u32) # store addr
    emitLocalGet(w, 0'u32)
    w.writeByte(0xFD'u8); w.writeUleb(0'u32); w.writeUleb(4'u32); w.writeUleb(0'u32) # v128.load
    emitLocalGet(w, 1'u32)
    w.writeByte(0xFD'u8); w.writeUleb(0'u32); w.writeUleb(4'u32); w.writeUleb(16'u32) # v128.load
    var m1: array[16, uint8]
    for i in 0 ..< 16:
      m1[i] = uint8((i * 2) mod 32)
    emitShuffle(w, m1)
    emitLocalGet(w, 0'u32)
    w.writeByte(0xFD'u8); w.writeUleb(0'u32); w.writeUleb(4'u32); w.writeUleb(0'u32)
    var m2: array[16, uint8]
    for i in 0 ..< 16:
      m2[i] = uint8(15 - i)
    emitShuffle(w, m2)
    emitLocalGet(w, 1'u32)
    w.writeByte(0xFD'u8); w.writeUleb(0'u32); w.writeUleb(4'u32); w.writeUleb(16'u32)
    var mIdent: array[16, uint8]
    for i in 0 ..< 16: mIdent[i] = uint8(i)
    emitShuffle(w, mIdent)
    w.writeByte(0xFD'u8); w.writeUleb(11'u32); w.writeUleb(4'u32); w.writeUleb(0'u32)
    w.writeByte(0x0B'u8)
    result.add(w.data)

  # 4. Sign-extension constant folding + v128.load64_zero widen chains + memory.copy
  block:
    var w = ByteWriter(data: @[])
    emitLocalGet(w, 0'u32)
    emitLocalGet(w, 1'u32)
    emitI32Const(w, 0xFF'i64)
    w.writeByte(0xC0'u8) # i32.extend8_s -> -1
    emitI32Const(w, 0x8001'i64)
    w.writeByte(0xC1'u8) # i32.extend16_s -> -32767
    w.writeByte(0x6B'u8) # i32.sub
    w.writeByte(0xFC'u8); w.writeUleb(10'u32); w.writeByte(0'u8); w.writeByte(0'u8) # memory.copy

    emitLocalGet(w, 2'u32)
    emitLocalGet(w, 1'u32)
    emitLoad64Zero(w, 32'u32)
    w.writeByte(0xFD'u8); w.writeUleb(168'u32) # i32x4.extend_low_i16x8_u -> v128.load16x4_u
    emitLocalGet(w, 0'u32)
    w.writeByte(0x2D'u8); w.writeUleb(0'u32); w.writeUleb(8'u32) # load8_u
    w.writeByte(0xFD'u8); w.writeUleb(15'u32) # i8x16.splat -> v128.load8_splat
    w.writeByte(0xFD'u8); w.writeUleb(81'u32) # v128.xor
    w.writeByte(0xFD'u8); w.writeUleb(11'u32); w.writeUleb(4'u32); w.writeUleb(0'u32)
    w.writeByte(0x0B'u8)
    result.add(w.data)
