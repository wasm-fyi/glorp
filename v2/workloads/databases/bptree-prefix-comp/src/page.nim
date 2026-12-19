{.push checks: off, boundChecks: off, overflowChecks: off.}

proc bptLcpSimd*(a: ptr uint8, b: ptr uint8, maxLen: uint32): uint32 {.importc: "bpt_lcp_simd", header: "simd_page.h".}
proc bptFindHintSimd*(hints: ptr uint32, count: uint32, targetHint: uint32): int32 {.importc: "bpt_find_hint_simd", header: "simd_page.h".}
proc bptMemcpy*(dst: pointer, src: pointer, n: uint32) {.importc: "bpt_memcpy", header: "simd_page.h".}
proc bptMemset*(dst: pointer, val: uint8, n: uint32) {.importc: "bpt_memset", header: "simd_page.h".}

const
  PageSize* = 4096
  MaxKeyLen* = 48
  PageBufSize* = 3920 # 4096 - 176 bytes header+fences

type
  SlotMeta* {.packed.} = object
    headHint*: uint32
    off*: uint16
    suffixLen*: uint8
    flags*: uint8

  BptPage* = object
    isLeaf*: uint8
    dirty*: uint8
    slotCount*: uint16
    prefixLen*: uint16
    lowerFenceLen*: uint8
    upperFenceLen*: uint8
    nextLeaf*: int32
    upperChild*: int32
    heapTop*: uint16
    freeBytes*: uint16
    pad*: array[12, uint8]
    prefix*: array[MaxKeyLen, uint8]
    lowerFence*: array[MaxKeyLen, uint8]
    upperFence*: array[MaxKeyLen, uint8]
    buf*: array[PageBufSize, uint8]

when sizeof(SlotMeta) != 8:
  {.error: "SlotMeta must be 8 bytes".}
when sizeof(BptPage) != PageSize:
  {.error: "BptPage must be 4096 bytes".}

proc initPage*(p: ptr BptPage, isLeaf: bool) =
  bptMemset(p, 0'u8, uint32(PageSize))
  p.isLeaf = if isLeaf: 1'u8 else: 0'u8
  p.nextLeaf = -1
  p.upperChild = -1
  p.heapTop = uint16(PageBufSize)
  p.freeBytes = uint16(PageBufSize)

proc getSlot*(p: ptr BptPage, idx: int): ptr SlotMeta {.inline.} =
  let slotsBase = cast[ptr UncheckedArray[SlotMeta]](addr p.buf[0])
  addr slotsBase[idx]

proc makeHeadHint*(keyPtr: ptr uint8, remLen: uint32): uint32 {.inline.} =
  let ka = cast[ptr UncheckedArray[uint8]](keyPtr)
  var b0, b1, b2, b3: uint32
  if remLen > 0'u32: b0 = uint32(ka[0])
  if remLen > 1'u32: b1 = uint32(ka[1])
  if remLen > 2'u32: b2 = uint32(ka[2])
  if remLen > 3'u32: b3 = uint32(ka[3])
  (b0 shl 24) or (b1 shl 16) or (b2 shl 8) or b3

proc getSlotVal*(p: ptr BptPage, idx: int): uint64 {.inline.} =
  let sl = getSlot(p, idx)
  let valOff = int(sl.off) + int(sl.suffixLen)
  var v: uint64
  bptMemcpy(addr v, addr p.buf[valOff], 8'u32)
  v

proc setSlotVal*(p: ptr BptPage, idx: int, val: uint64) {.inline.} =
  let sl = getSlot(p, idx)
  let valOff = int(sl.off) + int(sl.suffixLen)
  var v = val
  bptMemcpy(addr p.buf[valOff], addr v, 8'u32)

proc reconstructKey*(p: ptr BptPage, idx: int, outKey: ptr uint8): uint32 =
  let sl = getSlot(p, idx)
  let pLen = uint32(p.prefixLen)
  let sLen = uint32(sl.suffixLen)
  if pLen > 0'u32:
    bptMemcpy(outKey, addr p.prefix[0], pLen)
  if sLen > 0'u32:
    let dst = cast[ptr uint8](cast[uint](outKey) + uint(pLen))
    bptMemcpy(dst, addr p.buf[int(sl.off)], sLen)
  pLen + sLen

proc compareFullBytes*(a: ptr uint8, aLen: uint32, b: ptr uint8, bLen: uint32): int32 =
  let aa = cast[ptr UncheckedArray[uint8]](a)
  let bb = cast[ptr UncheckedArray[uint8]](b)
  let m = if aLen < bLen: aLen else: bLen
  var i = 0'u32
  while i < m:
    if aa[i] != bb[i]:
      return if aa[i] < bb[i]: -1'i32 else: 1'i32
    inc i
  if aLen == bLen: 0'i32
  elif aLen < bLen: -1'i32
  else: 1'i32

proc compareSlotWithSuffix*(p: ptr BptPage, idx: int, suffixPtr: ptr uint8, suffixLen: uint32, targetHint: uint32): int32 {.inline.} =
  let sl = getSlot(p, idx)
  if sl.headHint != targetHint:
    return if sl.headHint < targetHint: -1'i32 else: 1'i32
  compareFullBytes(addr p.buf[int(sl.off)], uint32(sl.suffixLen), suffixPtr, suffixLen)

proc searchSlot*(p: ptr BptPage, keyPtr: ptr uint8, keyLen: uint32, found: var bool): int32 =
  found = false
  let count = int32(p.slotCount)
  if count == 0:
    return 0

  let pLen = uint32(p.prefixLen)
  if pLen > 0'u32:
    let cmpLen = if keyLen < pLen: keyLen else: pLen
    let lcp = bptLcpSimd(addr p.prefix[0], keyPtr, cmpLen)
    if lcp < cmpLen:
      let ka = cast[ptr UncheckedArray[uint8]](keyPtr)
      return if ka[lcp] < p.prefix[lcp]: 0'i32 else: count
    if keyLen < pLen:
      return 0'i32

  let suffixPtr = cast[ptr uint8](cast[uint](keyPtr) + uint(pLen))
  let suffixLen = keyLen - pLen
  let targetHint = makeHeadHint(suffixPtr, suffixLen)

  var lo = 0'i32
  var hi = count
  while lo < hi:
    let mid = lo + ((hi - lo) shr 1)
    let c = compareSlotWithSuffix(p, int(mid), suffixPtr, suffixLen, targetHint)
    if c == 0'i32:
      found = true
      return mid
    elif c < 0'i32:
      lo = mid + 1
    else:
      hi = mid
  lo

proc contiguousFreeSpace*(p: ptr BptPage): int32 {.inline.} =
  let slotsEnd = (int32(p.slotCount) + 1) * int32(sizeof(SlotMeta))
  int32(p.heapTop) - slotsEnd

proc canInsert*(p: ptr BptPage, suffixLen: uint32): bool {.inline.} =
  let need = int32(sizeof(SlotMeta)) + int32(suffixLen) + 8
  int32(p.freeBytes) >= need

proc compactPage*(p: ptr BptPage) =
  var tmp: BptPage
  bptMemcpy(addr tmp, p, uint32(PageSize))
  let count = int(tmp.slotCount)
  p.heapTop = uint16(PageBufSize)
  for i in 0 ..< count:
    let srcSlot = getSlot(addr tmp, i)
    let recSize = uint32(srcSlot.suffixLen) + 8'u32
    let newOff = uint16(uint32(p.heapTop) - recSize)
    p.heapTop = newOff
    bptMemcpy(addr p.buf[int(newOff)], addr tmp.buf[int(srcSlot.off)], recSize)
    let dstSlot = getSlot(p, i)
    dstSlot.headHint = srcSlot.headHint
    dstSlot.off = newOff
    dstSlot.suffixLen = srcSlot.suffixLen
    dstSlot.flags = srcSlot.flags
  p.freeBytes = uint16(int(p.heapTop) - count * sizeof(SlotMeta))

proc updatePrefixCompression*(p: ptr BptPage) =
  var newPrefixLen = 0'u32
  if p.lowerFenceLen > 0'u8 and p.upperFenceLen > 0'u8:
    let m = if p.lowerFenceLen < p.upperFenceLen: uint32(p.lowerFenceLen) else: uint32(p.upperFenceLen)
    newPrefixLen = bptLcpSimd(addr p.lowerFence[0], addr p.upperFence[0], m)

  if newPrefixLen == uint32(p.prefixLen):
    return

  var tmp: BptPage
  bptMemcpy(addr tmp, p, uint32(PageSize))

  let count = int(tmp.slotCount)
  p.prefixLen = uint16(newPrefixLen)
  if newPrefixLen > 0'u32:
    bptMemcpy(addr p.prefix[0], addr tmp.lowerFence[0], newPrefixLen)

  p.heapTop = uint16(PageBufSize)
  var keyBuf: array[MaxKeyLen, uint8]
  for i in 0 ..< count:
    let fullLen = reconstructKey(addr tmp, i, addr keyBuf[0])
    let val = getSlotVal(addr tmp, i)
    let sufLen = fullLen - newPrefixLen
    let sufPtr = addr keyBuf[int(newPrefixLen)]
    let recSize = sufLen + 8'u32
    let newOff = uint16(uint32(p.heapTop) - recSize)
    p.heapTop = newOff
    if sufLen > 0'u32:
      bptMemcpy(addr p.buf[int(newOff)], sufPtr, sufLen)
    var v = val
    bptMemcpy(addr p.buf[int(newOff) + int(sufLen)], addr v, 8'u32)

    let dstSlot = getSlot(p, i)
    dstSlot.headHint = makeHeadHint(sufPtr, sufLen)
    dstSlot.off = newOff
    dstSlot.suffixLen = uint8(sufLen)
    dstSlot.flags = getSlot(addr tmp, i).flags

  p.freeBytes = uint16(int(p.heapTop) - count * sizeof(SlotMeta))

proc insertAt*(p: ptr BptPage, pos: int32, keyPtr: ptr uint8, keyLen: uint32, val: uint64): bool =
  let pLen = uint32(p.prefixLen)
  if keyLen < pLen:
    return false
  let sufLen = keyLen - pLen
  let recNeed = int32(sizeof(SlotMeta)) + int32(sufLen) + 8
  if int32(p.freeBytes) < recNeed:
    return false
  if contiguousFreeSpace(p) < int32(sufLen) + 8 + int32(sizeof(SlotMeta)):
    compactPage(p)
    if contiguousFreeSpace(p) < int32(sufLen) + 8 + int32(sizeof(SlotMeta)):
      return false

  let sufPtr = cast[ptr uint8](cast[uint](keyPtr) + uint(pLen))
  let count = int32(p.slotCount)
  if pos < count:
    let slotsBase = cast[ptr UncheckedArray[SlotMeta]](addr p.buf[0])
    var j = count
    while j > pos:
      slotsBase[j] = slotsBase[j - 1]
      dec j

  let recSize = sufLen + 8'u32
  let newOff = uint16(uint32(p.heapTop) - recSize)
  p.heapTop = newOff
  if sufLen > 0'u32:
    bptMemcpy(addr p.buf[int(newOff)], sufPtr, sufLen)
  var v = val
  bptMemcpy(addr p.buf[int(newOff) + int(sufLen)], addr v, 8'u32)

  let sl = getSlot(p, int(pos))
  sl.headHint = makeHeadHint(sufPtr, sufLen)
  sl.off = newOff
  sl.suffixLen = uint8(sufLen)
  sl.flags = 0'u8

  p.slotCount = uint16(count + 1)
  p.freeBytes = uint16(int32(p.freeBytes) - recNeed)
  true

proc deleteAt*(p: ptr BptPage, pos: int32) =
  let count = int32(p.slotCount)
  if pos < 0 or pos >= count:
    return
  let sl = getSlot(p, int(pos))
  let freed = int32(sizeof(SlotMeta)) + int32(sl.suffixLen) + 8
  let slotsBase = cast[ptr UncheckedArray[SlotMeta]](addr p.buf[0])
  var j = pos
  while j + 1 < count:
    slotsBase[j] = slotsBase[j + 1]
    inc j
  p.slotCount = uint16(count - 1)
  p.freeBytes = uint16(int32(p.freeBytes) + freed)

{.pop.}
