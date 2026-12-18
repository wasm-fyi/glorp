{.push checks: off.}

import memory

type
  StoryBuilder* = object
    buf*: array[MEM_CAP, uint8]
    len*: uint32

proc init*(b: var StoryBuilder) =
  for i in 0'u32 ..< MEM_CAP:
    b.buf[i] = 0'u8
  b.len = 36'u32 # Reserve 36-byte Glulx header

proc emit8*(b: var StoryBuilder, v: uint32) {.inline.} =
  b.buf[b.len] = uint8(v and 0xFF'u32)
  b.len += 1'u32

proc emit16*(b: var StoryBuilder, v: uint32) {.inline.} =
  b.buf[b.len] = uint8((v shr 8) and 0xFF'u32)
  b.buf[b.len + 1'u32] = uint8(v and 0xFF'u32)
  b.len += 2'u32

proc emit32*(b: var StoryBuilder, v: uint32) {.inline.} =
  b.buf[b.len] = uint8((v shr 24) and 0xFF'u32)
  b.buf[b.len + 1'u32] = uint8((v shr 16) and 0xFF'u32)
  b.buf[b.len + 2'u32] = uint8((v shr 8) and 0xFF'u32)
  b.buf[b.len + 3'u32] = uint8(v and 0xFF'u32)
  b.len += 4'u32

proc write32At*(b: var StoryBuilder, a: uint32, v: uint32) {.inline.} =
  b.buf[a] = uint8((v shr 24) and 0xFF'u32)
  b.buf[a + 1'u32] = uint8((v shr 16) and 0xFF'u32)
  b.buf[a + 2'u32] = uint8((v shr 8) and 0xFF'u32)
  b.buf[a + 3'u32] = uint8(v and 0xFF'u32)

proc emitOp*(b: var StoryBuilder, op: uint32) =
  if op < 0x80'u32:
    b.emit8(op)
  elif op < 0x4000'u32:
    b.emit16(0x8000'u32 or op)
  else:
    b.emit32(0xC0000000'u32 or op)

proc emitModes2*(b: var StoryBuilder, m0, m1: uint32) {.inline.} =
  b.emit8((m0 and 0xF'u32) or ((m1 and 0xF'u32) shl 4))

proc emitModes3*(b: var StoryBuilder, m0, m1, m2: uint32) {.inline.} =
  b.emit8((m0 and 0xF'u32) or ((m1 and 0xF'u32) shl 4))
  b.emit8(m2 and 0xF'u32)

proc emitModes4*(b: var StoryBuilder, m0, m1, m2, m3: uint32) {.inline.} =
  b.emit8((m0 and 0xF'u32) or ((m1 and 0xF'u32) shl 4))
  b.emit8((m2 and 0xF'u32) or ((m3 and 0xF'u32) shl 4))

proc emitModes7*(b: var StoryBuilder, m0, m1, m2, m3, m4, m5, m6: uint32) =
  b.emitModes4(m0, m1, m2, m3)
  b.emitModes3(m4, m5, m6)

proc emitModes8*(b: var StoryBuilder, m0, m1, m2, m3, m4, m5, m6, m7: uint32) =
  b.emitModes4(m0, m1, m2, m3)
  b.emitModes4(m4, m5, m6, m7)

proc patchBranch2*(b: var StoryBuilder, immPos: uint32, instrEnd: uint32, target: uint32) =
  let off = uint32(int32(target) - int32(instrEnd) + 2)
  b.buf[immPos] = uint8((off shr 8) and 0xFF'u32)
  b.buf[immPos + 1'u32] = uint8(off and 0xFF'u32)

# Operand mode constants
const
  M_ZERO*  = 0'u32
  M_C1*    = 1'u32
  M_C2*    = 2'u32
  M_C4*    = 3'u32
  M_ADDR2* = 6'u32
  M_STK*   = 8'u32
  M_LOC1*  = 9'u32
  M_RAM2*  = 14'u32

# Build a Huffman table supporting 8 symbols:
#   000 -> 'a', 001 -> 'e', 010 -> 'i', 011 -> 'o',
#   100 -> 'r', 101 -> 's', 110 -> ' ', 111 -> END
proc buildHuffmanTable(b: var StoryBuilder, outRoot: var uint32): uint32 =
  let tblAddr = b.len
  b.emit32(0'u32) # table len (patched)
  b.emit32(15'u32) # 15 nodes
  b.emit32(0'u32) # root node addr (patched)

  # Leaf nodes (8 leaves, types: 7 chars + 1 END)
  let chars = [uint32('a'), uint32('e'), uint32('i'), uint32('o'), uint32('r'), uint32('s'), uint32(' ')]
  var leaves: array[8, uint32]
  for i in 0 ..< 7:
    leaves[i] = b.len
    b.emit8(2'u32) # single char
    b.emit8(chars[i])
  leaves[7] = b.len
  b.emit8(1'u32) # END node

  # 4 level-2 internal nodes
  var lvl2: array[4, uint32]
  for i in 0 ..< 4:
    lvl2[i] = b.len
    b.emit8(0'u32)
    b.emit32(leaves[i * 2])
    b.emit32(leaves[i * 2 + 1])

  # 2 level-1 internal nodes
  var lvl1: array[2, uint32]
  for i in 0 ..< 2:
    lvl1[i] = b.len
    b.emit8(0'u32)
    b.emit32(lvl2[i * 2])
    b.emit32(lvl2[i * 2 + 1])

  # Root node
  let root = b.len
  b.emit8(0'u32)
  b.emit32(lvl1[0])
  b.emit32(lvl1[1])

  outRoot = root
  b.write32At(tblAddr, b.len - tblAddr)
  b.write32At(tblAddr + 8'u32, root)
  tblAddr

# Encode string of symbols (0..6 from a,e,i,o,r,s,' ') + END(7) into 0xE1 compressed string
proc emitCompressedStr*(b: var StoryBuilder, syms: openArray[uint8]): uint32 =
  let strAddr = b.len
  b.emit8(0xE1'u32)
  var curByte = 0'u32
  var bitPos = 0'u32
  template pushBit(bit: uint32) =
    if (bit and 1'u32) != 0'u32:
      curByte = curByte or (1'u32 shl bitPos)
    bitPos += 1'u32
    if bitPos == 8'u32:
      b.emit8(curByte)
      curByte = 0'u32
      bitPos = 0'u32

  for s in syms:
    let code = uint32(s)
    # MSB of 3-bit path traverses root -> lvl1 -> lvl2
    pushBit((code shr 2) and 1'u32)
    pushBit((code shr 1) and 1'u32)
    pushBit(code and 1'u32)
  # END symbol = 7 (111)
  pushBit(1'u32)
  pushBit(1'u32)
  pushBit(1'u32)
  if bitPos > 0'u32:
    b.emit8(curByte)
  strAddr

proc buildInteractiveFictionStory*(b: var StoryBuilder, seed: uint32) =
  b.init()

  # 1. Decoding table + compressed 0xE1 strings in ROM
  var rootNode = 0'u32
  let decTbl = b.buildHuffmanTable(rootNode)
  # "area is sore" -> a(0) r(4) e(1) a(0) ' '(6) i(2) s(5) ' '(6) s(5) o(3) r(4) e(1)
  let strRoom = b.emitCompressedStr([0'u8, 4, 1, 0, 6, 2, 5, 6, 5, 3, 4, 1])
  # "roses soar" -> r(4) o(3) s(5) e(1) s(5) ' '(6) s(5) o(3) a(0) r(4)
  let strItem = b.emitCompressedStr([4'u8, 3, 5, 1, 5, 6, 5, 3, 0, 4])

  # Uncompressed 0xE0 string
  let strBanner = b.len
  b.emit8(0xE0'u32)
  for ch in "GLULX-IF:":
    b.emit8(uint32(ch))
  b.emit8(0'u32)

  # 2. Functions in ROM
  # fn_fib(n): 0xC1, 2 4-byte locals (loc0=n, loc4=tmp)
  let fnFib = b.len
  b.emit8(0xC1'u32)
  b.emit8(4'u32); b.emit8(2'u32)
  b.emit8(0'u32); b.emit8(0'u32)
  # if n > 1 jump rec
  b.emitOp(0x28'u32) # jgt
  b.emitModes3(M_LOC1, M_C1, M_C2)
  b.emit8(0'u32); b.emit8(1'u32)
  let fibBr = b.len; b.emit16(0'u32)
  let fibBrEnd = b.len
  # return n
  b.emitOp(0x31'u32); b.emit8(M_LOC1); b.emit8(0'u32)
  # rec: callfi fnFib, n-1 -> stack
  let fibRec = b.len
  b.patchBranch2(fibBr, fibBrEnd, fibRec)
  b.emitOp(0x11'u32) # sub n, 1 -> loc4
  b.emitModes3(M_LOC1, M_C1, M_LOC1)
  b.emit8(0'u32); b.emit8(1'u32); b.emit8(4'u32)
  b.emitOp(0x161'u32) # callfi fnFib, loc4 -> stk
  b.emitModes3(M_C2, M_LOC1, M_STK)
  b.emit16(fnFib); b.emit8(4'u32)
  # sub n, 2 -> loc4
  b.emitOp(0x11'u32)
  b.emitModes3(M_LOC1, M_C1, M_LOC1)
  b.emit8(0'u32); b.emit8(2'u32); b.emit8(4'u32)
  b.emitOp(0x161'u32) # callfi fnFib, loc4 -> stk
  b.emitModes3(M_C2, M_LOC1, M_STK)
  b.emit16(fnFib); b.emit8(4'u32)
  b.emitOp(0x10'u32) # add stk, stk -> loc4
  b.emitModes3(M_STK, M_STK, M_LOC1)
  b.emit8(4'u32)
  b.emitOp(0x31'u32); b.emit8(M_LOC1); b.emit8(4'u32)

  # fn_sum_array(base, count): 0xC1, 3 4-byte locals (loc0=base, loc4=count, loc8=acc)
  let fnSumArr = b.len
  b.emit8(0xC1'u32)
  b.emit8(4'u32); b.emit8(4'u32) # loc0=base, loc4=count, loc8=acc, loc12=i
  b.emit8(0'u32); b.emit8(0'u32)
  let saLoop = b.len
  # if i >= count jump done
  b.emitOp(0x27'u32) # jge
  b.emitModes3(M_LOC1, M_LOC1, M_C2)
  b.emit8(12'u32); b.emit8(4'u32)
  let saBr = b.len; b.emit16(0'u32)
  let saBrEnd = b.len
  # aload base, i -> stk
  b.emitOp(0x48'u32)
  b.emitModes3(M_LOC1, M_LOC1, M_STK)
  b.emit8(0'u32); b.emit8(12'u32)
  # add acc, stk -> acc
  b.emitOp(0x10'u32)
  b.emitModes3(M_LOC1, M_STK, M_LOC1)
  b.emit8(8'u32); b.emit8(8'u32)
  # i = i + 1
  b.emitOp(0x10'u32)
  b.emitModes3(M_LOC1, M_C1, M_LOC1)
  b.emit8(12'u32); b.emit8(1'u32); b.emit8(12'u32)
  # jump saLoop
  b.emitOp(0x20'u32)
  b.emit8(M_C2)
  let saBack = b.len; b.emit16(0'u32)
  b.patchBranch2(saBack, b.len, saLoop)
  let saDone = b.len
  b.patchBranch2(saBr, saBrEnd, saDone)
  b.emitOp(0x31'u32); b.emit8(M_LOC1); b.emit8(8'u32)

  # Align to 4 bytes for RAM start!
  while (b.len and 3'u32) != 0'u32:
    b.emit8(0'u32)
  let ramStart = b.len

  # RAM layout (offsets relative to ramStart):
  #   0x00..0x3F (64 bytes): integer array of 16 uint32s
  #   0x40..0xDF (160 bytes): 10 sorted item structs (16 bytes each: id:4, weight:4, room:4, flags:4)
  #   0xE0..0x13F (96 bytes): 6 linked-list room nodes (16 bytes each: roomId:4, light:4, nextPtr:4, score:4)
  let offArr = 0'u32
  for i in 0'u32 ..< 16'u32:
    b.emit32((i * 7'u32 + seed * 3'u32 + 11'u32) and 0xFFFF'u32)

  let offItems = b.len - ramStart
  for i in 0'u32 ..< 10'u32:
    let itemId = 100'u32 + i * 13'u32
    let weight = 5'u32 + ((i + seed) mod 9'u32)
    let room = (i mod 6'u32) + 1'u32
    let flags = (i * 3'u32) xor seed
    b.emit32(itemId)
    b.emit32(weight)
    b.emit32(room)
    b.emit32(flags)

  let offRooms = b.len - ramStart
  let roomsAbs = ramStart + offRooms
  for i in 0'u32 ..< 6'u32:
    let roomId = 1'u32 + i
    let light = if (i and 1'u32) == 0'u32: 1'u32 else: 0'u32
    let nextPtr = if i + 1'u32 < 6'u32: (roomsAbs + (i + 1'u32) * 16'u32) else: 0'u32
    let score = (i + 1'u32) * 25'u32 + seed
    b.emit32(roomId)
    b.emit32(light)
    b.emit32(nextPtr)
    b.emit32(score)

  # Start function (in ROM? We can put startfunc right after RAM or before RAM! Put startfunc in ROM/RAM, Glulx allows executing anywhere)
  let startFunc = b.len
  b.emit8(0xC1'u32)
  b.emit8(4'u32); b.emit8(6'u32) # loc0..loc20 (6 locals)
  b.emit8(0'u32); b.emit8(0'u32)

  # 1. Stream banner & Huffman compressed strings
  b.emitOp(0x72'u32); b.emit8(M_C2); b.emit16(strBanner)
  b.emitOp(0x72'u32); b.emit8(M_C2); b.emit16(strRoom)
  b.emitOp(0x72'u32); b.emit8(M_C2); b.emit16(strItem)

  # 2. Compute fib(11 + (seed mod 4)) -> loc0 and streamnum
  let fibN = 11'u32 + (seed and 3'u32)
  b.emitOp(0x161'u32)
  b.emitModes3(M_C2, M_C1, M_LOC1)
  b.emit16(fnFib); b.emit8(fibN); b.emit8(0'u32)
  b.emitOp(0x71'u32); b.emit8(M_LOC1); b.emit8(0'u32)

  # 3. Mutate RAM array via astore / aload, then call fnSumArr
  for idx in 0'u32 ..< 4'u32:
    b.emitOp(0x4C'u32) # astore ramStart+offArr, idx, (idx*100 + seed)
    b.emitModes3(M_C2, M_C1, M_C2)
    b.emit16(ramStart + offArr); b.emit8(idx); b.emit16(idx * 100'u32 + seed)
  b.emitOp(0x162'u32) # callfii fnSumArr, ramStart+offArr, 16 -> loc4
  b.emitModes4(M_C2, M_C2, M_C1, M_LOC1)
  b.emit16(fnSumArr); b.emit16(ramStart + offArr); b.emit8(16'u32); b.emit8(4'u32)

  # 4. linearsearch itemId = 100 + 7*13 = 191 in offItems (structSize=16, num=10, keyOff=0, opts=0) -> loc8
  b.emitOp(0x150'u32)
  b.emitModes8(M_C2, M_C1, M_C2, M_C1, M_C1, M_ZERO, M_ZERO, M_LOC1)
  b.emit16(191'u32); b.emit8(4'u32); b.emit16(ramStart + offItems)
  b.emit8(16'u32); b.emit8(10'u32); b.emit8(8'u32)
  # Load item's flags field (index 3) via aload loc8, 3 -> loc12
  b.emitOp(0x48'u32)
  b.emitModes3(M_LOC1, M_C1, M_LOC1)
  b.emit8(8'u32); b.emit8(3'u32); b.emit8(12'u32)

  # 5. binarysearch itemId = 100 + 4*13 = 152 (ReturnIndex=4 -> returns 4) -> stk
  b.emitOp(0x151'u32)
  b.emitModes8(M_C2, M_C1, M_C2, M_C1, M_C1, M_ZERO, M_C1, M_STK)
  b.emit16(152'u32); b.emit8(4'u32); b.emit16(ramStart + offItems)
  b.emit8(16'u32); b.emit8(10'u32); b.emit8(4'u32)

  # 6. linkedsearch roomId = 5 in linked rooms (keyOff=0, nextOff=8, opts=0) -> loc16
  b.emitOp(0x152'u32)
  b.emitModes7(M_C1, M_C1, M_C2, M_ZERO, M_C1, M_ZERO, M_LOC1)
  b.emit8(5'u32); b.emit8(4'u32); b.emit16(roomsAbs); b.emit8(8'u32); b.emit8(16'u32)
  # aload loc16, 3 (score) -> stk
  b.emitOp(0x48'u32)
  b.emitModes3(M_LOC1, M_C1, M_STK)
  b.emit8(16'u32); b.emit8(3'u32)

  # 7. Stack manipulation: push 77, stkcopy 3, stkswap, stkroll 4, 1, combine top 4 items!
  b.emitOp(0x40'u32); b.emitModes2(M_C1, M_STK); b.emit8(77'u32)
  b.emitOp(0x54'u32); b.emit8(M_C1); b.emit8(3'u32) # stkcopy 3 -> now 6 items on stack
  b.emitOp(0x52'u32) # stkswap
  b.emitOp(0x53'u32); b.emitModes2(M_C1, M_C1); b.emit8(4'u32); b.emit8(1'u32) # stkroll 4, 1
  # Pop all 6 items and fold into loc20 (first add pops 2, next 4 pop 1 each)
  b.emitOp(0x10'u32); b.emitModes3(M_STK, M_STK, M_LOC1); b.emit8(20'u32)
  b.emitOp(0x10'u32); b.emitModes3(M_LOC1, M_STK, M_LOC1); b.emit8(20'u32); b.emit8(20'u32)
  b.emitOp(0x10'u32); b.emitModes3(M_LOC1, M_STK, M_LOC1); b.emit8(20'u32); b.emit8(20'u32)
  b.emitOp(0x10'u32); b.emitModes3(M_LOC1, M_STK, M_LOC1); b.emit8(20'u32); b.emit8(20'u32)
  b.emitOp(0x10'u32); b.emitModes3(M_LOC1, M_STK, M_LOC1); b.emit8(20'u32); b.emit8(20'u32)

  # Combine loc0 + loc4 + loc12 + loc20 -> loc0 and return!
  b.emitOp(0x10'u32); b.emitModes3(M_LOC1, M_LOC1, M_LOC1); b.emit8(0'u32); b.emit8(4'u32); b.emit8(0'u32)
  b.emitOp(0x10'u32); b.emitModes3(M_LOC1, M_LOC1, M_LOC1); b.emit8(0'u32); b.emit8(12'u32); b.emit8(0'u32)
  b.emitOp(0x10'u32); b.emitModes3(M_LOC1, M_LOC1, M_LOC1); b.emit8(0'u32); b.emit8(20'u32); b.emit8(0'u32)
  b.emitOp(0x31'u32); b.emit8(M_LOC1); b.emit8(0'u32)

  let endMem = (b.len + 255'u32) and (not 255'u32)
  # Fill Glulx header (36 bytes)
  b.write32At(0'u32, 0x476C756C'u32) # "Glul"
  b.write32At(4'u32, 0x00030102'u32) # Version 3.1.2
  b.write32At(8'u32, ramStart)
  b.write32At(12'u32, endMem)
  b.write32At(16'u32, endMem)
  b.write32At(20'u32, STACK_CAP)
  b.write32At(24'u32, startFunc)
  b.write32At(28'u32, decTbl)
  b.write32At(32'u32, 0'u32)
