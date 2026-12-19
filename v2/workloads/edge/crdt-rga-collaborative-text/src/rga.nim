import lamport

const
  MaxSpanLen* = 8
  HashCap* = 16384
  HashMask* = HashCap - 1

type
  RgaNode* = object
    id*: LamportId
    len*: uint8
    deleted*: bool
    next*: int32
    data*: array[MaxSpanLen, uint8]

  HashSlot = object
    key*: uint64
    nodeIdx*: int32

  RgaDoc* = object
    replicaId*: uint16
    clock*: uint32
    head*: int32
    visibleCount*: uint32
    tombstones*: uint32
    splitCount*: uint32
    nodes*: seq[RgaNode]
    ht*: seq[HashSlot]
    pending*: seq[RgaOp]

proc hashU64(k: uint64): uint32 {.inline.} =
  var x = k
  x = (x xor (x shr 30)) * 0xBF58476D1CE4E5B9'u64
  x = (x xor (x shr 27)) * 0x94D049BB133111EB'u64
  uint32((x xor (x shr 31)) and uint64(HashMask))

proc htSet(ht: var seq[HashSlot], id: LamportId, nodeIdx: int32) =
  let k = packLamport(id)
  if k == 0'u64:
    return
  var idx = hashU64(k)
  for _ in 0 ..< HashCap:
    if ht[idx].key == 0'u64 or ht[idx].key == k:
      ht[idx].key = k
      ht[idx].nodeIdx = nodeIdx
      return
    idx = (idx + 1'u32) and uint32(HashMask)

proc htGet(ht: seq[HashSlot], id: LamportId): int32 =
  let k = packLamport(id)
  if k == 0'u64:
    return -1'i32
  var idx = hashU64(k)
  for _ in 0 ..< HashCap:
    if ht[idx].key == 0'u64:
      return -1'i32
    if ht[idx].key == k:
      return ht[idx].nodeIdx
    idx = (idx + 1'u32) and uint32(HashMask)
  -1'i32

proc initRgaDoc*(replicaId: uint16): RgaDoc =
  result.replicaId = replicaId
  result.clock = 0'u32
  result.head = 0'i32
  result.visibleCount = 0'u32
  result.tombstones = 0'u32
  result.splitCount = 0'u32
  result.nodes = newSeq[RgaNode](1)
  result.nodes[0] = RgaNode(id: RootId, len: 0'u8, deleted: false, next: -1'i32)
  result.ht = newSeq[HashSlot](HashCap)
  result.pending = @[]

proc registerSpan(doc: var RgaDoc, nodeIdx: int32) =
  let id = doc.nodes[nodeIdx].id
  let n = int(doc.nodes[nodeIdx].len)
  for k in 0 ..< n:
    htSet(doc.ht, LamportId(ts: id.ts + uint32(k), replica: id.replica), nodeIdx)

proc splitNodeAt(doc: var RgaDoc, nodeIdx: int32, leftLen: int): int32 =
  ## Splits `nodeIdx` into `[0 .. leftLen-1]` and a newly allocated right sibling
  ## `[leftLen .. len-1]`. Returns `nodeIdx` (left half).
  let oldLen = int(doc.nodes[nodeIdx].len)
  if leftLen <= 0 or leftLen >= oldLen:
    return nodeIdx
  let rightLen = oldLen - leftLen
  var rightNode = RgaNode(
    id: LamportId(ts: doc.nodes[nodeIdx].id.ts + uint32(leftLen), replica: doc.nodes[nodeIdx].id.replica),
    len: uint8(rightLen),
    deleted: doc.nodes[nodeIdx].deleted,
    next: doc.nodes[nodeIdx].next
  )
  for k in 0 ..< rightLen:
    rightNode.data[k] = doc.nodes[nodeIdx].data[leftLen + k]
  doc.nodes[nodeIdx].len = uint8(leftLen)
  let rightIdx = int32(doc.nodes.len)
  doc.nodes.add(rightNode)
  doc.nodes[nodeIdx].next = rightIdx
  registerSpan(doc, rightIdx)
  inc(doc.splitCount)
  nodeIdx

proc resolveLeftAnchor(doc: var RgaDoc, originLeft: LamportId): int32 =
  if isRoot(originLeft):
    return doc.head
  let idx = htGet(doc.ht, originLeft)
  if idx < 0'i32:
    return -1'i32
  let offset = int(originLeft.ts - doc.nodes[idx].id.ts)
  let spanLen = int(doc.nodes[idx].len)
  if offset + 1 < spanLen:
    discard splitNodeAt(doc, idx, offset + 1)
  idx

proc integrateInsert(doc: var RgaDoc, op: RgaOp): bool =
  if htGet(doc.ht, op.id) >= 0'i32:
    return true # idempotent duplicate op
  let anchor = resolveLeftAnchor(doc, op.originLeft)
  if anchor < 0'i32:
    return false

  var prev = anchor
  var cur = doc.nodes[prev].next
  while cur >= 0'i32:
    if rgaGreater(doc.nodes[cur].id, op.id):
      prev = cur
      cur = doc.nodes[cur].next
    else:
      break

  var node = RgaNode(
    id: op.id,
    len: op.len,
    deleted: false,
    next: cur,
    data: op.data
  )
  let newIdx = int32(doc.nodes.len)
  doc.nodes.add(node)
  doc.nodes[prev].next = newIdx
  registerSpan(doc, newIdx)

  let endTs = op.id.ts + uint32(op.len) - 1'u32
  if endTs > doc.clock:
    doc.clock = endTs
  doc.visibleCount += uint32(op.len)
  true

proc integrateDelete(doc: var RgaDoc, op: RgaOp): bool =
  var remaining = int(op.len)
  var curTs = op.id.ts
  let rep = op.id.replica

  # Check all targets exist before mutating
  for k in 0 ..< remaining:
    if htGet(doc.ht, LamportId(ts: curTs + uint32(k), replica: rep)) < 0'i32:
      return false

  while remaining > 0:
    let idx = htGet(doc.ht, LamportId(ts: curTs, replica: rep))
    let startOffset = int(curTs - doc.nodes[idx].id.ts)
    if startOffset > 0:
      discard splitNodeAt(doc, idx, startOffset)
      continue
    let spanLen = int(doc.nodes[idx].len)
    if remaining < spanLen:
      discard splitNodeAt(doc, idx, remaining)
    let delLen = int(doc.nodes[idx].len)
    if not doc.nodes[idx].deleted:
      doc.nodes[idx].deleted = true
      doc.visibleCount -= uint32(delLen)
      doc.tombstones += uint32(delLen)
    curTs += uint32(delLen)
    remaining -= delLen
  true

proc drainPending(doc: var RgaDoc) =
  var progressed = true
  while progressed and doc.pending.len > 0:
    progressed = false
    var nextPending: seq[RgaOp] = @[]
    for i in 0 ..< doc.pending.len:
      let op = doc.pending[i]
      let ok = if op.kind == opInsert: integrateInsert(doc, op) else: integrateDelete(doc, op)
      if ok:
        progressed = true
      else:
        nextPending.add(op)
    doc.pending = nextPending

proc applyOp*(doc: var RgaDoc, op: RgaOp) =
  let ok = if op.kind == opInsert: integrateInsert(doc, op) else: integrateDelete(doc, op)
  if ok:
    drainPending(doc)
  else:
    doc.pending.add(op)

proc findOriginAtPos(doc: RgaDoc, pos: uint32): LamportId =
  if pos == 0'u32:
    return RootId
  var seen = 0'u32
  var cur = doc.nodes[doc.head].next
  while cur >= 0'i32:
    if not doc.nodes[cur].deleted:
      let n = uint32(doc.nodes[cur].len)
      if seen + n >= pos:
        let offset = pos - seen - 1'u32
        return LamportId(ts: doc.nodes[cur].id.ts + offset, replica: doc.nodes[cur].id.replica)
      seen += n
    cur = doc.nodes[cur].next
  # Fallback to last visible node
  cur = doc.nodes[doc.head].next
  var lastId = RootId
  while cur >= 0'i32:
    if not doc.nodes[cur].deleted and doc.nodes[cur].len > 0'u8:
      lastId = LamportId(
        ts: doc.nodes[cur].id.ts + uint32(doc.nodes[cur].len) - 1'u32,
        replica: doc.nodes[cur].id.replica
      )
    cur = doc.nodes[cur].next
  lastId

proc localInsert*(doc: var RgaDoc, pos: uint32, text: openArray[uint8]): seq[RgaOp] =
  result = @[]
  var leftId = findOriginAtPos(doc, pos)
  var offset = 0
  while offset < text.len:
    let chunk = min(MaxSpanLen, text.len - offset)
    let startTs = doc.clock + 1'u32
    doc.clock += uint32(chunk)
    var op = RgaOp(
      kind: opInsert,
      id: LamportId(ts: startTs, replica: doc.replicaId),
      originLeft: leftId,
      len: uint8(chunk)
    )
    for k in 0 ..< chunk:
      op.data[k] = text[offset + k]
    applyOp(doc, op)
    result.add(op)
    leftId = LamportId(ts: startTs + uint32(chunk) - 1'u32, replica: doc.replicaId)
    offset += chunk

proc localDelete*(doc: var RgaDoc, pos: uint32, count: uint32): seq[RgaOp] =
  result = @[]
  if count == 0'u32 or doc.visibleCount == 0'u32:
    return
  var targets: seq[LamportId] = @[]
  var seen = 0'u32
  var cur = doc.nodes[doc.head].next
  while cur >= 0'i32 and uint32(targets.len) < count:
    if not doc.nodes[cur].deleted:
      let n = uint32(doc.nodes[cur].len)
      for k in 0'u32 ..< n:
        if seen >= pos and uint32(targets.len) < count:
          targets.add(LamportId(ts: doc.nodes[cur].id.ts + k, replica: doc.nodes[cur].id.replica))
        inc(seen)
    cur = doc.nodes[cur].next

  # Coalesce contiguous same-replica timestamps into span delete ops
  var i = 0
  while i < targets.len:
    let base = targets[i]
    var run = 1
    while i + run < targets.len and run < MaxSpanLen:
      let nxt = targets[i + run]
      if nxt.replica == base.replica and nxt.ts == base.ts + uint32(run):
        inc(run)
      else:
        break
    let op = RgaOp(kind: opDelete, id: base, originLeft: RootId, len: uint8(run))
    applyOp(doc, op)
    result.add(op)
    i += run

proc materialize*(doc: RgaDoc): seq[uint8] =
  result = newSeqOfCap[uint8](int(doc.visibleCount))
  var cur = doc.nodes[doc.head].next
  while cur >= 0'i32:
    if not doc.nodes[cur].deleted:
      let n = int(doc.nodes[cur].len)
      for k in 0 ..< n:
        result.add(doc.nodes[cur].data[k])
    cur = doc.nodes[cur].next
