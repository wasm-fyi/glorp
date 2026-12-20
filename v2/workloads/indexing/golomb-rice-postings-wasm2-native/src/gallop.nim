{.push checks: off.}

import bitstream, codec

type
  PostingCursor* = object
    meta*: ptr EncodedList
    reader*: BitReader
    curIdx*: int
    curDoc*: uint32
    exhausted*: bool

proc initCursor*(c: var PostingCursor, meta: ptr EncodedList, buf: ptr BitStreamBuf) =
  c.meta = meta
  initReader(c.reader, buf, meta[].baseByte, meta[].totalBits)
  if meta[].count <= 0:
    c.curIdx = 0
    c.curDoc = 0'u32
    c.exhausted = true
  else:
    # Positioned at anchor 0 (first posting) without decoding from bit 0
    c.curIdx = 0
    c.curDoc = meta[].anchors[0].docId
    c.reader.seek(meta[].anchors[0].bitOffset)
    c.exhausted = false

proc stepNext*(c: var PostingCursor): bool {.inline.} =
  let nextIdx = c.curIdx + 1
  if nextIdx >= c.meta[].count:
    c.exhausted = true
    return false
  let k = c.meta[].k
  let q = c.reader.readUnary()
  let r = if k > 0: c.reader.readBits(k) else: 0'u32
  let gap = (q shl uint32(k)) or r
  c.curDoc = c.curDoc + 1'u32 + gap
  c.curIdx = nextIdx
  true

proc advanceTo*(c: var PostingCursor, target: uint32): bool =
  if c.exhausted:
    return false
  if c.curDoc >= target:
    return true

  let numAnchors = c.meta[].anchorCount
  let curAnchor = c.curIdx div SKIP_INTERVAL

  # Exponential galloping over skip anchors
  var lo = curAnchor
  var step = 1
  while lo + step < numAnchors and c.meta[].anchors[lo + step].docId <= target:
    lo += step
    step = step shl 1

  var hi = lo + step
  if hi >= numAnchors:
    hi = numAnchors - 1

  # Binary search in [lo, hi] for last anchor with docId <= target
  var best = lo
  var l = lo
  var r = hi
  while l <= r:
    let mid = l + ((r - l) shr 1)
    if c.meta[].anchors[mid].docId <= target:
      best = mid
      l = mid + 1
    else:
      r = mid - 1

  if best > curAnchor:
    c.curIdx = best * SKIP_INTERVAL
    c.curDoc = c.meta[].anchors[best].docId
    c.reader.seek(c.meta[].anchors[best].bitOffset)

  while c.curDoc < target:
    if not c.stepNext():
      return false
  true

proc intersectGallop*(metas: openArray[ptr EncodedList], buf: ptr BitStreamBuf,
                      outDocs: var openArray[uint32], maxOut: int): int =
  let kCount = metas.len
  if kCount == 0:
    return 0

  var cursors: array[8, PostingCursor]
  var order: array[8, int]
  for i in 0 ..< kCount:
    order[i] = i
  # Insertion sort by posting list length ascending (rarest term drives)
  for i in 1 ..< kCount:
    let key = order[i]
    var j = i - 1
    while j >= 0 and metas[order[j]][].count > metas[key][].count:
      order[j + 1] = order[j]
      dec j
    order[j + 1] = key

  for i in 0 ..< kCount:
    initCursor(cursors[i], metas[order[i]], buf)
    if cursors[i].exhausted:
      return 0

  var outCount = 0
  var candidate = cursors[0].curDoc

  while true:
    var matched = true
    for i in 1 ..< kCount:
      if not cursors[i].advanceTo(candidate):
        return outCount
      if cursors[i].curDoc > candidate:
        candidate = cursors[i].curDoc
        matched = false
        break
    if matched:
      if outCount < maxOut:
        outDocs[outCount] = candidate
        inc outCount
      if not cursors[0].stepNext():
        return outCount
      candidate = cursors[0].curDoc
    else:
      if not cursors[0].advanceTo(candidate):
        return outCount
      candidate = cursors[0].curDoc
