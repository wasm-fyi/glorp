{.push checks: off, boundChecks: off, overflowChecks: off.}

import page

const
  MaxPages* = 320
  MaxTreeDepth* = 8

type
  BptStats* = object
    pageAllocs*: uint32
    splits*: uint32
    prefixBytesSaved*: uint64
    hintLookups*: uint32
    simdScans*: uint32
    compactions*: uint32

  BptTree* = object
    rootId*: int32
    height*: uint32
    pageCount*: int32
    entryCount*: uint32
    stats*: BptStats
    pages*: array[MaxPages, BptPage]

proc initTree*(t: var BptTree) =
  t.rootId = 0
  t.height = 1
  t.pageCount = 1
  t.entryCount = 0
  t.stats = BptStats()
  initPage(addr t.pages[0], true)

proc allocPage(t: var BptTree, isLeaf: bool): int32 =
  if t.pageCount >= MaxPages:
    return -1
  let pid = t.pageCount
  inc t.pageCount
  initPage(addr t.pages[pid], isLeaf)
  inc t.stats.pageAllocs
  pid

proc computeSeparator(leftKey: ptr uint8, leftLen: uint32, rightKey: ptr uint8, rightLen: uint32, sepOut: ptr uint8): uint32 =
  # Shortest distinguishing prefix separator: leftKey < sep <= rightKey
  let minL = if leftLen < rightLen: leftLen else: rightLen
  let lcp = bptLcpSimd(leftKey, rightKey, minL)
  let sepLen = if lcp < rightLen: lcp + 1'u32 else: rightLen
  bptMemcpy(sepOut, rightKey, sepLen)
  sepLen

proc lookup*(t: var BptTree, keyPtr: ptr uint8, keyLen: uint32, valOut: var uint64): bool =
  var pid = t.rootId
  while pid >= 0:
    let p = addr t.pages[pid]
    var found = false
    let pos = searchSlot(p, keyPtr, keyLen, found)
    inc t.stats.hintLookups
    if p.isLeaf != 0'u8:
      if found:
        valOut = getSlotVal(p, int(pos))
        return true
      return false
    # Inner page: keys < slot[pos] go to child(slot[pos]), else if found go right (pos+1)
    let childIdx = if found: pos + 1 else: pos
    if childIdx < int32(p.slotCount):
      pid = int32(getSlotVal(p, int(childIdx)))
    else:
      pid = p.upperChild
  false

var
  gSplitKeys: array[256, array[MaxKeyLen, uint8]]
  gSplitLens: array[256, uint32]
  gSplitVals: array[256, uint64]
  gParentKeys: array[256, array[MaxKeyLen, uint8]]
  gParentLens: array[256, uint32]
  gParentChildren: array[257, int32]
  gHintsScratch: array[256, uint32]

proc splitLeafAndPromote(t: var BptTree, path: array[MaxTreeDepth, int32], pathPos: array[MaxTreeDepth, int32], depth: int32,
                         keyPtr: ptr uint8, keyLen: uint32, val: uint64): bool =
  let leftPid = path[depth]
  let rightPid = allocPage(t, true)
  if rightPid < 0:
    return false
  inc t.stats.splits

  let leftPage = addr t.pages[leftPid]
  let oldCount = int32(leftPage.slotCount)

  var found = false
  let insPos = searchSlot(leftPage, keyPtr, keyLen, found)

  var total = 0
  for i in 0 ..< int(oldCount):
    if int32(i) == insPos:
      bptMemcpy(addr gSplitKeys[total][0], keyPtr, keyLen)
      gSplitLens[total] = keyLen
      gSplitVals[total] = val
      inc total
    gSplitLens[total] = reconstructKey(leftPage, i, addr gSplitKeys[total][0])
    gSplitVals[total] = getSlotVal(leftPage, i)
    inc total
  if insPos == oldCount:
    bptMemcpy(addr gSplitKeys[total][0], keyPtr, keyLen)
    gSplitLens[total] = keyLen
    gSplitVals[total] = val
    inc total

  let mid = total div 2
  var sepKey: array[MaxKeyLen, uint8]
  let sepLen = computeSeparator(addr gSplitKeys[mid - 1][0], gSplitLens[mid - 1], addr gSplitKeys[mid][0], gSplitLens[mid], addr sepKey[0])

  let rightPage = addr t.pages[rightPid]
  rightPage.nextLeaf = leftPage.nextLeaf
  leftPage.nextLeaf = rightPid

  # Update fences before inserting so prefix compression engages immediately
  rightPage.lowerFenceLen = uint8(sepLen)
  bptMemcpy(addr rightPage.lowerFence[0], addr sepKey[0], sepLen)
  rightPage.upperFenceLen = leftPage.upperFenceLen
  if leftPage.upperFenceLen > 0'u8:
    bptMemcpy(addr rightPage.upperFence[0], addr leftPage.upperFence[0], uint32(leftPage.upperFenceLen))

  leftPage.upperFenceLen = uint8(sepLen)
  bptMemcpy(addr leftPage.upperFence[0], addr sepKey[0], sepLen)

  # Reinitialize both pages with compressed prefix
  let savedLNext = leftPage.nextLeaf
  let savedLFenceL = leftPage.lowerFenceLen
  var savedLFence: array[MaxKeyLen, uint8]
  if savedLFenceL > 0'u8: bptMemcpy(addr savedLFence[0], addr leftPage.lowerFence[0], uint32(savedLFenceL))

  initPage(leftPage, true)
  leftPage.nextLeaf = savedLNext
  leftPage.lowerFenceLen = savedLFenceL
  if savedLFenceL > 0'u8: bptMemcpy(addr leftPage.lowerFence[0], addr savedLFence[0], uint32(savedLFenceL))
  leftPage.upperFenceLen = uint8(sepLen)
  bptMemcpy(addr leftPage.upperFence[0], addr sepKey[0], sepLen)
  updatePrefixCompression(leftPage)

  updatePrefixCompression(rightPage)

  for i in 0 ..< mid:
    discard insertAt(leftPage, int32(i), addr gSplitKeys[i][0], gSplitLens[i], gSplitVals[i])
  for i in mid ..< total:
    discard insertAt(rightPage, int32(i - mid), addr gSplitKeys[i][0], gSplitLens[i], gSplitVals[i])

  t.stats.prefixBytesSaved += uint64(leftPage.prefixLen) * uint64(leftPage.slotCount) +
                            uint64(rightPage.prefixLen) * uint64(rightPage.slotCount)

  # Propagate separator up the tree
  var curSep: array[MaxKeyLen, uint8]
  bptMemcpy(addr curSep[0], addr sepKey[0], sepLen)
  var curSepLen = sepLen
  var curRightPid = rightPid
  var curLeftPid = leftPid
  var d = depth - 1

  while d >= 0:
    let parentPid = path[d]
    let parent = addr t.pages[parentPid]
    var pFound = false
    let pPos = searchSlot(parent, addr curSep[0], curSepLen, pFound)
    if insertAt(parent, pPos, addr curSep[0], curSepLen, uint64(curLeftPid)):
      if pPos + 1 < int32(parent.slotCount):
        setSlotVal(parent, int(pPos + 1), uint64(curRightPid))
      else:
        parent.upperChild = curRightPid
      return true

    # Parent is full: split inner page
    let newRightParent = allocPage(t, false)
    if newRightParent < 0:
      return false
    inc t.stats.splits

    let pCount = int(parent.slotCount)
    for i in 0 ..< pCount:
      gParentLens[i] = reconstructKey(parent, i, addr gParentKeys[i][0])
      gParentChildren[i] = int32(getSlotVal(parent, i))
    gParentChildren[pCount] = parent.upperChild

    # Insert (curSep, curLeftPid, curRightPid) at pPos
    var j = pCount
    while j > int(pPos):
      bptMemcpy(addr gParentKeys[j][0], addr gParentKeys[j - 1][0], gParentLens[j - 1])
      gParentLens[j] = gParentLens[j - 1]
      gParentChildren[j + 1] = gParentChildren[j]
      dec j
    bptMemcpy(addr gParentKeys[int(pPos)][0], addr curSep[0], curSepLen)
    gParentLens[int(pPos)] = curSepLen
    gParentChildren[int(pPos)] = curLeftPid
    gParentChildren[int(pPos) + 1] = curRightPid

    let totalKeys = pCount + 1
    let pMid = totalKeys div 2
    var promotedSep: array[MaxKeyLen, uint8]
    let promotedLen = gParentLens[pMid]
    bptMemcpy(addr promotedSep[0], addr gParentKeys[pMid][0], promotedLen)

    let rp = addr t.pages[newRightParent]
    rp.lowerFenceLen = uint8(promotedLen)
    bptMemcpy(addr rp.lowerFence[0], addr promotedSep[0], promotedLen)
    rp.upperFenceLen = parent.upperFenceLen
    if parent.upperFenceLen > 0'u8:
      bptMemcpy(addr rp.upperFence[0], addr parent.upperFence[0], uint32(parent.upperFenceLen))

    let pSavedLFenceL = parent.lowerFenceLen
    var pSavedLFence: array[MaxKeyLen, uint8]
    if pSavedLFenceL > 0'u8: bptMemcpy(addr pSavedLFence[0], addr parent.lowerFence[0], uint32(pSavedLFenceL))

    initPage(parent, false)
    parent.lowerFenceLen = pSavedLFenceL
    if pSavedLFenceL > 0'u8: bptMemcpy(addr parent.lowerFence[0], addr pSavedLFence[0], uint32(pSavedLFenceL))
    parent.upperFenceLen = uint8(promotedLen)
    bptMemcpy(addr parent.upperFence[0], addr promotedSep[0], promotedLen)
    updatePrefixCompression(parent)
    updatePrefixCompression(rp)

    for i in 0 ..< pMid:
      discard insertAt(parent, int32(i), addr gParentKeys[i][0], gParentLens[i], uint64(gParentChildren[i]))
    parent.upperChild = gParentChildren[pMid]

    for i in (pMid + 1) ..< totalKeys:
      discard insertAt(rp, int32(i - pMid - 1), addr gParentKeys[i][0], gParentLens[i], uint64(gParentChildren[i]))
    rp.upperChild = gParentChildren[totalKeys]

    bptMemcpy(addr curSep[0], addr promotedSep[0], promotedLen)
    curSepLen = promotedLen
    curLeftPid = parentPid
    curRightPid = newRightParent
    dec d

  # Root split: allocate new root
  let newRoot = allocPage(t, false)
  if newRoot < 0:
    return false
  let nr = addr t.pages[newRoot]
  discard insertAt(nr, 0'i32, addr curSep[0], curSepLen, uint64(curLeftPid))
  nr.upperChild = curRightPid
  t.rootId = newRoot
  inc t.height
  true

proc insert*(t: var BptTree, keyPtr: ptr uint8, keyLen: uint32, val: uint64): bool =
  var path: array[MaxTreeDepth, int32]
  var pathPos: array[MaxTreeDepth, int32]
  var depth = 0'i32
  var pid = t.rootId

  while true:
    path[depth] = pid
    let p = addr t.pages[pid]
    var found = false
    let pos = searchSlot(p, keyPtr, keyLen, found)
    pathPos[depth] = pos
    if p.isLeaf != 0'u8:
      if found:
        setSlotVal(p, int(pos), val)
        return true
      if insertAt(p, pos, keyPtr, keyLen, val):
        inc t.entryCount
        return true
      inc t.entryCount
      return splitLeafAndPromote(t, path, pathPos, depth, keyPtr, keyLen, val)
    let childIdx = if found: pos + 1 else: pos
    if childIdx < int32(p.slotCount):
      pid = int32(getSlotVal(p, int(childIdx)))
    else:
      pid = p.upperChild
    inc depth

proc erase*(t: var BptTree, keyPtr: ptr uint8, keyLen: uint32): bool =
  var pid = t.rootId
  while pid >= 0:
    let p = addr t.pages[pid]
    var found = false
    let pos = searchSlot(p, keyPtr, keyLen, found)
    if p.isLeaf != 0'u8:
      if not found:
        return false
      deleteAt(p, pos)
      dec t.entryCount
      if contiguousFreeSpace(p) < 64 and p.slotCount > 4'u16:
        compactPage(p)
        inc t.stats.compactions
      return true
    let childIdx = if found: pos + 1 else: pos
    if childIdx < int32(p.slotCount):
      pid = int32(getSlotVal(p, int(childIdx)))
    else:
      pid = p.upperChild
  false

proc rangeScan*(t: var BptTree, lowPtr: ptr uint8, lowLen: uint32,
                highPtr: ptr uint8, highLen: uint32,
                outCount: var uint32, outSum: var uint64, outOrderOk: var bool) =
  outCount = 0
  outSum = 0
  outOrderOk = true

  var pid = t.rootId
  while pid >= 0:
    let p = addr t.pages[pid]
    var found = false
    let pos = searchSlot(p, lowPtr, lowLen, found)
    if p.isLeaf != 0'u8:
      break
    let childIdx = if found: pos + 1 else: pos
    if childIdx < int32(p.slotCount):
      pid = int32(getSlotVal(p, int(childIdx)))
    else:
      pid = p.upperChild

  var prevKey: array[MaxKeyLen, uint8]
  var prevLen = 0'u32
  var curKey: array[MaxKeyLen, uint8]

  while pid >= 0:
    let p = addr t.pages[pid]
    # Use SIMD hint filter to find first hint >= lowHint when prefix matches
    var startIdx = 0'i32
    if p.slotCount > 0'u16 and lowLen >= uint32(p.prefixLen):
      let pLen = uint32(p.prefixLen)
      if pLen == 0'u32 or bptLcpSimd(addr p.prefix[0], lowPtr, pLen) == pLen:
        let sufPtr = cast[ptr uint8](cast[uint](lowPtr) + uint(pLen))
        let lowHint = makeHeadHint(sufPtr, lowLen - pLen)
        if lowHint > 0'u32:
          let cnt = int(p.slotCount)
          for k in 0 ..< cnt:
            gHintsScratch[k] = getSlot(p, k).headHint
          inc t.stats.simdScans
          startIdx = bptFindHintSimd(addr gHintsScratch[0], uint32(cnt), lowHint - 1'u32)

    for i in int(startIdx) ..< int(p.slotCount):
      let curLen = reconstructKey(p, i, addr curKey[0])
      if compareFullBytes(addr curKey[0], curLen, lowPtr, lowLen) < 0:
        continue
      if compareFullBytes(addr curKey[0], curLen, highPtr, highLen) > 0:
        return
      if outCount > 0'u32:
        if compareFullBytes(addr prevKey[0], prevLen, addr curKey[0], curLen) >= 0:
          outOrderOk = false
          return
      bptMemcpy(addr prevKey[0], addr curKey[0], curLen)
      prevLen = curLen
      outSum += getSlotVal(p, i)
      inc outCount
    pid = p.nextLeaf

{.pop.}
