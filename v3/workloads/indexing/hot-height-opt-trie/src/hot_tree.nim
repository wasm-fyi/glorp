import hot_types
import hot_node

proc initHotTree*(maxLeaves: uint32, arenaBytes: uint32): HotTree =
  result.capNodes = maxLeaves * 2'u32 + 64'u32
  result.nodes = cast[ptr UncheckedArray[HotNode]](glorp_malloc(csize_t(result.capNodes) * csize_t(sizeof(HotNode))))
  result.numNodes = 1'u32 # node 0 reserved as null sentinel
  result.capLeaves = maxLeaves + 16'u32
  result.leaves = cast[ptr UncheckedArray[HotLeaf]](glorp_malloc(csize_t(result.capLeaves) * csize_t(sizeof(HotLeaf))))
  result.numLeaves = 1'u32 # leaf 0 reserved
  result.arenaCap = arenaBytes
  result.keyArena = cast[ptr UncheckedArray[uint8]](glorp_malloc(csize_t(arenaBytes)))
  result.arenaUsed = 0'u32
  result.root = 0'u32
  result.splits = 0'u32

proc allocLeaf(t: var HotTree, key: ptr UncheckedArray[uint8], keyLen: uint32, val: uint64): uint32 =
  let lid = t.numLeaves
  t.numLeaves = t.numLeaves + 1'u32
  let off = t.arenaUsed
  for i in 0'u32 ..< keyLen:
    t.keyArena[off + i] = key[i]
  t.keyArena[off + keyLen] = 0'u8 # sentinel terminator
  t.arenaUsed = off + keyLen + 1'u32
  t.leaves[lid].keyOff = off
  t.leaves[lid].keyLen = uint16(keyLen + 1'u32)
  t.leaves[lid].val = val
  return lid

proc keysEqual(a: ptr UncheckedArray[uint8], alen: uint32,
               b: ptr UncheckedArray[uint8], blen: uint32): bool =
  if alen != blen: return false
  for i in 0'u32 ..< alen:
    if a[i] != b[i]: return false
  return true

proc hotLookup*(t: HotTree, key: ptr UncheckedArray[uint8], keyLen: uint32, outVal: var uint64): bool =
  if t.root == 0'u32: return false
  # Add +1 sentinel length view via stack copy up to 128 bytes
  var kbuf: array[128, uint8]
  let n = if keyLen < 127'u32: keyLen else: 127'u32
  for i in 0'u32 ..< n: kbuf[i] = key[i]
  kbuf[n] = 0'u8
  let totalLen = n + 1'u32

  let leafTag = hot_descend_tail(t.nodes, t.root, addr kbuf[0], totalLen)
  if leafTag == 0'u32 or not isLeafTag(leafTag):
    return false
  let lid = untagId(leafTag)
  let lf = addr t.leaves[lid]
  let lptr = cast[ptr UncheckedArray[uint8]](addr t.keyArena[lf.keyOff])
  if keysEqual(cast[ptr UncheckedArray[uint8]](addr kbuf[0]), totalLen, lptr, uint32(lf.keyLen)):
    outVal = lf.val
    return true
  return false

proc hotInsert*(t: var HotTree, key: ptr UncheckedArray[uint8], keyLen: uint32, val: uint64): bool =
  var kbuf: array[128, uint8]
  let nlen = if keyLen < 127'u32: keyLen else: 127'u32
  for i in 0'u32 ..< nlen: kbuf[i] = key[i]
  kbuf[nlen] = 0'u8
  let totalLen = nlen + 1'u32
  let kptr = cast[ptr UncheckedArray[uint8]](addr kbuf[0])

  if t.root == 0'u32:
    let lid = allocLeaf(t, key, nlen, val)
    t.root = tagLeaf(lid)
    return true

  let existTag = hot_descend_tail(t.nodes, t.root, addr kbuf[0], totalLen)
  let existLid = untagId(existTag)
  let elf = addr t.leaves[existLid]
  let eptr = cast[ptr UncheckedArray[uint8]](addr t.keyArena[elf.keyOff])

  var diffBit: uint16 = 0
  var bitNew: uint32 = 0
  var bitExist: uint32 = 0
  if not firstDiffBit(kptr, totalLen, eptr, uint32(elf.keyLen), diffBit, bitNew, bitExist):
    elf.val = val
    return false

  let newLid = allocLeaf(t, key, nlen, val)
  let newTag = tagLeaf(newLid)

  # Walk down to find exact insertion site; split full compound nodes along the way if needed
  while true:
    var parentNid = 0'u32
    var parentCidx = -1
    var cur = t.root

    while true:
      if isLeafTag(cur):
        let bi = if bitNew == 0'u32: makeBiNode(t, diffBit, newTag, cur)
                 else: makeBiNode(t, diffBit, cur, newTag)
        if parentNid == 0'u32:
          t.root = bi
        else:
          t.nodes[parentNid].children[parentCidx] = bi
        return true

      let nid = untagId(cur)
      var node = addr t.nodes[nid]
      if diffBit < node.minBitPos:
        let bi = if bitNew == 0'u32: makeBiNode(t, diffBit, newTag, cur)
                 else: makeBiNode(t, diffBit, cur, newTag)
        if parentNid == 0'u32:
          t.root = bi
        else:
          t.nodes[parentNid].children[parentCidx] = bi
        return true

      let qmask = hot_extract_bits_c(addr kbuf[0], totalLen, addr node.discBits[0], uint32(node.numDiscBits))
      let cidx = int(hot_simd_match_child(qmask, addr node.prefixMasks[0], addr node.prefixBits[0], uint32(node.numEntries)))
      let childTag = node.children[cidx]

      let insertHere = isLeafTag(childTag) or (diffBit < t.nodes[untagId(childTag)].minBitPos)
      if insertHere:
        var hasBit = false
        for b in 0 ..< int(node.numDiscBits):
          if node.discBits[b] == diffBit:
            hasBit = true
            break
        let needSplit = (int(node.numEntries) >= HOT_MAX_FANOUT) or (not hasBit and int(node.numDiscBits) >= HOT_MAX_BITS)
        if needSplit:
          let replacement = splitFullNode(t, nid)
          if parentNid == 0'u32:
            t.root = replacement
          else:
            t.nodes[parentNid].children[parentCidx] = replacement
          break # restart from root after splitting

        let bpos = findOrAddDiscBit(node, diffBit)
        let bitMask = 1'u32 shl uint32(bpos)
        let oldMask = node.prefixMasks[cidx]
        let oldBits = node.prefixBits[cidx]
        let cnt = int(node.numEntries)

        # Shift entries [cidx+1 .. cnt-1] right by 1 to preserve lexicographic child order
        var j = cnt
        while j > cidx + 1:
          node.prefixMasks[j] = node.prefixMasks[j - 1]
          node.prefixBits[j] = node.prefixBits[j - 1]
          node.children[j] = node.children[j - 1]
          j = j - 1

        let newMask = oldMask or bitMask
        let newBitsA = if bitNew == 0'u32: (oldBits and (not bitMask)) else: (oldBits or bitMask)
        let oldBitsA = if bitExist == 0'u32: (oldBits and (not bitMask)) else: (oldBits or bitMask)

        if bitNew == 0'u32:
          node.prefixMasks[cidx] = newMask
          node.prefixBits[cidx] = newBitsA
          node.children[cidx] = newTag
          node.prefixMasks[cidx + 1] = newMask
          node.prefixBits[cidx + 1] = oldBitsA
          node.children[cidx + 1] = childTag
        else:
          node.prefixMasks[cidx] = newMask
          node.prefixBits[cidx] = oldBitsA
          node.children[cidx] = childTag
          node.prefixMasks[cidx + 1] = newMask
          node.prefixBits[cidx + 1] = newBitsA
          node.children[cidx + 1] = newTag

        node.numEntries = uint8(cnt + 1)
        return true

      parentNid = nid
      parentCidx = cidx
      cur = childTag

proc cmpLeaves(a: ptr UncheckedArray[uint8], alen: uint32,
               b: ptr UncheckedArray[uint8], blen: uint32): int =
  let minl = if alen < blen: alen else: blen
  for i in 0'u32 ..< minl:
    if a[i] < b[i]: return -1
    if a[i] > b[i]: return 1
  if alen < blen: return -1
  if alen > blen: return 1
  return 0

proc dfsCollect(t: HotTree, cur: uint32, count: var uint32, sortedOk: var uint32,
                prevLid: var uint32, digest: var uint64, maxHeight: var uint32, depth: uint32) =
  if cur == 0'u32: return
  if depth > maxHeight: maxHeight = depth
  if isLeafTag(cur):
    let lid = untagId(cur)
    let lf = addr t.leaves[lid]
    if prevLid != 0'u32:
      let plf = addr t.leaves[prevLid]
      let pptr = cast[ptr UncheckedArray[uint8]](addr t.keyArena[plf.keyOff])
      let cptr = cast[ptr UncheckedArray[uint8]](addr t.keyArena[lf.keyOff])
      if cmpLeaves(pptr, uint32(plf.keyLen), cptr, uint32(lf.keyLen)) < 0:
        sortedOk = sortedOk + 1'u32
    prevLid = lid
    count = count + 1'u32
    digest = (digest xor lf.val) * 1099511628211'u64
    return

  let nid = untagId(cur)
  let node = addr t.nodes[nid]
  for i in 0 ..< int(node.numEntries):
    dfsCollect(t, node.children[i], count, sortedOk, prevLid, digest, maxHeight, depth + 1'u32)

proc hotVerifyOrdered*(t: HotTree, outCount: var uint32, outSortedOk: var uint32,
                       outMaxHeight: var uint32): uint64 =
  var count = 0'u32
  var sortedOk = 0'u32
  var prevLid = 0'u32
  var digest = 14695981039346656037'u64
  var maxH = 0'u32
  dfsCollect(t, t.root, count, sortedOk, prevLid, digest, maxH, 0'u32)
  outCount = count
  outSortedOk = sortedOk
  outMaxHeight = maxH
  return digest
