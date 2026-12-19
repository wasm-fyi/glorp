import hot_types

proc getBit*(key: ptr UncheckedArray[uint8], keyLen: uint32, bitPos: uint16): uint32 {.inline.} =
  let byteIdx = uint32(bitPos shr 3)
  if byteIdx >= keyLen:
    return 0'u32
  let bitInByte = 7'u32 - uint32(bitPos and 7'u16)
  (uint32(key[byteIdx]) shr bitInByte) and 1'u32

proc firstDiffBit*(a: ptr UncheckedArray[uint8], alen: uint32,
                   b: ptr UncheckedArray[uint8], blen: uint32,
                   outBit: var uint16, outBitA: var uint32, outBitB: var uint32): bool =
  let maxLen = if alen > blen: alen else: blen
  for i in 0'u32 ..< maxLen:
    let ba = if i < alen: a[i] else: 0'u8
    let bb = if i < blen: b[i] else: 0'u8
    if ba != bb:
      let diff = uint32(ba xor bb)
      var bitInByte = 0'u32
      for k in 0'u32 ..< 8'u32:
        if ((diff shr (7'u32 - k)) and 1'u32) != 0'u32:
          bitInByte = k
          break
      outBit = uint16((i shl 3) or bitInByte)
      outBitA = (uint32(ba) shr (7'u32 - bitInByte)) and 1'u32
      outBitB = (uint32(bb) shr (7'u32 - bitInByte)) and 1'u32
      return true
  return false

proc allocNode*(t: var HotTree): uint32 =
  let id = t.numNodes
  t.numNodes = t.numNodes + 1'u32
  var n = addr t.nodes[id]
  n.numEntries = 0'u8
  n.numDiscBits = 0'u8
  n.minBitPos = 0xFFFF'u16
  n.maxBitPos = 0'u16
  n.pad = 0'u16
  return id

proc makeBiNode*(t: var HotTree, diffBit: uint16, child0: uint32, child1: uint32): uint32 =
  let nid = allocNode(t)
  var n = addr t.nodes[nid]
  n.numEntries = 2'u8
  n.numDiscBits = 1'u8
  n.minBitPos = diffBit
  n.maxBitPos = diffBit
  n.discBits[0] = diffBit
  n.prefixMasks[0] = 1'u32
  n.prefixBits[0] = 0'u32
  n.children[0] = child0
  n.prefixMasks[1] = 1'u32
  n.prefixBits[1] = 1'u32
  n.children[1] = child1
  return tagNode(nid)

proc findOrAddDiscBit*(n: ptr HotNode, bitPos: uint16): int =
  let cnt = int(n.numDiscBits)
  for i in 0 ..< cnt:
    if n.discBits[i] == bitPos:
      return i
  if cnt >= HOT_MAX_BITS:
    return -1
  n.discBits[cnt] = bitPos
  n.numDiscBits = uint8(cnt + 1)
  if bitPos < n.minBitPos:
    n.minBitPos = bitPos
  if bitPos > n.maxBitPos:
    n.maxBitPos = bitPos
  return cnt

proc buildSubNodeFromEntries(t: var HotTree, src: ptr HotNode,
                             indices: array[32, int], count: int): uint32 =
  if count == 1:
    return src.children[indices[0]]
  let nid = allocNode(t)
  var dst = addr t.nodes[nid]
  dst.numEntries = uint8(count)

  var unionMask = 0'u32
  for i in 0 ..< count:
    unionMask = unionMask or src.prefixMasks[indices[i]]

  # Collect only active discriminative bits used in this subset
  var bitMap: array[32, int]
  var newBitCount = 0
  for b in 0 ..< int(src.numDiscBits):
    if ((unionMask shr b) and 1'u32) != 0'u32:
      bitMap[b] = newBitCount
      let bp = src.discBits[b]
      dst.discBits[newBitCount] = bp
      if bp < dst.minBitPos: dst.minBitPos = bp
      if bp > dst.maxBitPos: dst.maxBitPos = bp
      newBitCount = newBitCount + 1
    else:
      bitMap[b] = -1
  dst.numDiscBits = uint8(newBitCount)

  for i in 0 ..< count:
    let si = indices[i]
    let sm = src.prefixMasks[si]
    let sb = src.prefixBits[si]
    var nm = 0'u32
    var nb = 0'u32
    for b in 0 ..< int(src.numDiscBits):
      if ((sm shr b) and 1'u32) != 0'u32:
        let nbIdx = bitMap[b]
        nm = nm or (1'u32 shl uint32(nbIdx))
        if ((sb shr b) and 1'u32) != 0'u32:
          nb = nb or (1'u32 shl uint32(nbIdx))
    dst.prefixMasks[i] = nm
    dst.prefixBits[i] = nb
    dst.children[i] = src.children[si]

  return tagNode(nid)

proc splitFullNode*(t: var HotTree, nid: uint32): uint32 =
  t.splits = t.splits + 1'u32
  var n = addr t.nodes[nid]
  let cnt = int(n.numEntries)

  # Find root discriminative bit (smallest bitPos tested by every entry in n)
  var commonMask = 0xFFFFFFFF'u32
  for i in 0 ..< cnt:
    commonMask = commonMask and n.prefixMasks[i]

  var rootBitIdx = 0
  var bestBitPos = 0xFFFF'u16
  for b in 0 ..< int(n.numDiscBits):
    if ((commonMask shr b) and 1'u32) != 0'u32:
      if n.discBits[b] < bestBitPos:
        bestBitPos = n.discBits[b]
        rootBitIdx = b

  var leftIdx: array[32, int]
  var rightIdx: array[32, int]
  var lc = 0
  var rc = 0
  for i in 0 ..< cnt:
    if ((n.prefixBits[i] shr uint32(rootBitIdx)) and 1'u32) == 0'u32:
      leftIdx[lc] = i
      lc = lc + 1
    else:
      rightIdx[rc] = i
      rc = rc + 1

  # Clear rootBitIdx in a temporary copy before compacting sub-nodes
  var tmp = n[]
  let clearBit = not (1'u32 shl uint32(rootBitIdx))
  for i in 0 ..< cnt:
    tmp.prefixMasks[i] = tmp.prefixMasks[i] and clearBit
    tmp.prefixBits[i] = tmp.prefixBits[i] and clearBit

  let leftChild = buildSubNodeFromEntries(t, addr tmp, leftIdx, lc)
  let rightChild = buildSubNodeFromEntries(t, addr tmp, rightIdx, rc)
  return makeBiNode(t, bestBitPos, leftChild, rightChild)
