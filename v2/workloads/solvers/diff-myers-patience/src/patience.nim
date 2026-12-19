import types

proc simdHashBytes(p: ptr uint8, len: cint): uint64 {.importc: "simd_hash_bytes_u64".}
proc simdBytesEq(a, b: ptr uint8, len: cint): cint {.importc: "simd_bytes_eq".}

type
  InternEntry = object
    docTag: uint8   # 0 = docA, 1 = docB
    lineIdx: int32
    hash: uint64
    id: int32
    used: bool

proc internDocuments*(docA, docB: var Document): int =
  let totalLines = docA.lines.len + docB.lines.len
  var cap = 16
  while cap < totalLines * 2:
    cap = cap shl 1
  let mask = cap - 1
  var table = newSeq[InternEntry](cap)
  var nextId = 0'i32

  # Intern docA lines
  for i in 0 ..< docA.lines.len:
    let sp = docA.lines[i]
    let p = if sp.len > 0: addr docA.buf[sp.off] else: nil
    let h = if sp.len > 0: simdHashBytes(p, cint(sp.len)) else: 0x517cc1b727220a95'u64
    docA.lines[i].hash = h
    var slot = int(h and uint64(mask))
    while table[slot].used:
      let e = table[slot]
      if e.hash == h:
        let esp = if e.docTag == 0: docA.lines[e.lineIdx] else: docB.lines[e.lineIdx]
        if esp.len == sp.len:
          if sp.len == 0:
            docA.lines[i].id = e.id
            break
          let ep = if e.docTag == 0: addr docA.buf[esp.off] else: addr docB.buf[esp.off]
          if simdBytesEq(p, ep, cint(sp.len)) != 0:
            docA.lines[i].id = e.id
            break
      slot = (slot + 1) and mask
    if not table[slot].used:
      table[slot] = InternEntry(docTag: 0, lineIdx: int32(i), hash: h, id: nextId, used: true)
      docA.lines[i].id = nextId
      inc nextId

  # Intern docB lines
  for i in 0 ..< docB.lines.len:
    let sp = docB.lines[i]
    let p = if sp.len > 0: addr docB.buf[sp.off] else: nil
    let h = if sp.len > 0: simdHashBytes(p, cint(sp.len)) else: 0x517cc1b727220a95'u64
    docB.lines[i].hash = h
    var slot = int(h and uint64(mask))
    while table[slot].used:
      let e = table[slot]
      if e.hash == h:
        let esp = if e.docTag == 0: docA.lines[e.lineIdx] else: docB.lines[e.lineIdx]
        if esp.len == sp.len:
          if sp.len == 0:
            docB.lines[i].id = e.id
            break
          let ep = if e.docTag == 0: addr docA.buf[esp.off] else: addr docB.buf[esp.off]
          if simdBytesEq(p, ep, cint(sp.len)) != 0:
            docB.lines[i].id = e.id
            break
      slot = (slot + 1) and mask
    if not table[slot].used:
      table[slot] = InternEntry(docTag: 1, lineIdx: int32(i), hash: h, id: nextId, used: true)
      docB.lines[i].id = nextId
      inc nextId

  int(nextId)

type
  Anchor* = object
    aPos*: int32
    bPos*: int32

## Bram Cohen Patience Diff anchoring:
## 1. Keep lines occurring exactly once in A and once in B
## 2. Compute Longest Increasing Subsequence (O(K log K)) over B-positions ordered by A-position
proc findPatienceAnchors*(idsA, idsB: seq[int32], numIds: int,
                          aStart, aEnd, bStart, bEnd: int32): seq[Anchor] =
  var freqA = newSeq[int32](numIds)
  var freqB = newSeq[int32](numIds)
  var posA = newSeq[int32](numIds)
  var posB = newSeq[int32](numIds)

  for i in int(aStart) ..< int(aEnd):
    let id = idsA[i]
    inc freqA[id]
    posA[id] = int32(i)
  for j in int(bStart) ..< int(bEnd):
    let id = idsB[j]
    inc freqB[id]
    posB[id] = int32(j)

  var cands: seq[Anchor] = @[]
  for i in int(aStart) ..< int(aEnd):
    let id = idsA[i]
    if freqA[id] == 1 and freqB[id] == 1:
      cands.add(Anchor(aPos: posA[id], bPos: posB[id]))

  if cands.len == 0:
    return @[]

  # Patience sorting / binary-search LIS on cands[k].bPos
  let kLen = cands.len
  var tailIdx = newSeq[int](kLen)
  var prev = newSeq[int](kLen)
  var lisLen = 0

  for i in 0 ..< kLen:
    let bp = cands[i].bPos
    var lo = 0
    var hi = lisLen
    while lo < hi:
      let mid = (lo + hi) shr 1
      if cands[tailIdx[mid]].bPos < bp:
        lo = mid + 1
      else:
        hi = mid
    prev[i] = if lo > 0: tailIdx[lo - 1] else: -1
    tailIdx[lo] = i
    if lo + 1 > lisLen:
      lisLen = lo + 1

  var anchors = newSeq[Anchor](lisLen)
  var cur = tailIdx[lisLen - 1]
  for outIdx in countdown(lisLen - 1, 0):
    anchors[outIdx] = cands[cur]
    cur = prev[cur]

  anchors
