{.push checks: off.}

import index

const
  MAX_JOIN_OUT* = 2048

type
  JoinBuffer* = object
    ids*: array[MAX_JOIN_OUT, uint32]
    len*: int32

  JoinPair* = object
    a*: uint32
    b*: uint32

  JoinPairBuffer* = object
    pairs*: array[MAX_JOIN_OUT, JoinPair]
    len*: int32

# Extract sorted unique k2 values from a range2 slice (all k0,k1 fixed -> k2 is strictly sorted!)
proc collectK2*(idx: PermIndex, r: TripleRange, dst: var JoinBuffer) =
  dst.len = 0'i32
  for i in r.lo ..< r.hi:
    let v = idx.data[i].k2
    if dst.len == 0'i32 or dst.ids[dst.len - 1'i32] != v:
      if dst.len < int32(MAX_JOIN_OUT):
        dst.ids[dst.len] = v
        dst.len += 1'i32

# Extract sorted unique k2 values from a range1 slice filtered by k1 == predFilter
# When scanning e.g. POS(p, ?, s) or SPO(s, ?, o)
proc collectK2FromRange1*(idx: PermIndex, r: TripleRange, dst: var JoinBuffer) =
  # Note: inside range1(k0), entries are sorted by (k1, k2); collect & sort+dedup k2
  dst.len = 0'i32
  for i in r.lo ..< r.hi:
    if dst.len < int32(MAX_JOIN_OUT):
      dst.ids[dst.len] = idx.data[i].k2
      dst.len += 1'i32
  # Insertion/shell sort + dedup for small/medium slices
  var gap = dst.len shr 1
  while gap > 0'i32:
    for i in gap ..< dst.len:
      let tmp = dst.ids[i]
      var j = i
      while j >= gap and dst.ids[j - gap] > tmp:
        dst.ids[j] = dst.ids[j - gap]
        j -= gap
      dst.ids[j] = tmp
    gap = gap shr 1
  if dst.len > 1'i32:
    var outL = 1'i32
    for i in 1'i32 ..< dst.len:
      if dst.ids[i] != dst.ids[outL - 1'i32]:
        dst.ids[outL] = dst.ids[i]
        outL += 1'i32
    dst.len = outL

# 2-way sorted merge intersection (Gallop / two-pointer)
proc intersect2*(a, b: JoinBuffer, dst: var JoinBuffer) =
  dst.len = 0'i32
  var i = 0'i32
  var j = 0'i32
  while i < a.len and j < b.len:
    let va = a.ids[i]
    let vb = b.ids[j]
    if va < vb:
      i += 1'i32
    elif vb < va:
      j += 1'i32
    else:
      if dst.len < int32(MAX_JOIN_OUT):
        dst.ids[dst.len] = va
        dst.len += 1'i32
      i += 1'i32
      j += 1'i32

# 3-way sorted Leapfrog merge intersection across 3 sorted lists
proc leapfrog3*(a, b, c: JoinBuffer, dst: var JoinBuffer) =
  dst.len = 0'i32
  var i = 0'i32
  var j = 0'i32
  var k = 0'i32
  while i < a.len and j < b.len and k < c.len:
    let va = a.ids[i]
    let vb = b.ids[j]
    let vc = c.ids[k]
    if va == vb and vb == vc:
      if dst.len < int32(MAX_JOIN_OUT):
        dst.ids[dst.len] = va
        dst.len += 1'i32
      i += 1'i32
      j += 1'i32
      k += 1'i32
    else:
      var mx = va
      if vb > mx: mx = vb
      if vc > mx: mx = vc
      while i < a.len and a.ids[i] < mx: i += 1'i32
      while j < b.len and b.ids[j] < mx: j += 1'i32
      while k < c.len and c.ids[k] < mx: k += 1'i32

# Star join: find all ?x matching (?x, p1, o1) AND (?x, p2, o2) AND (?x, p3, o3)
# Uses POS index where k0=p, k1=o, k2=s (so ?x is strictly sorted in k2!)
proc queryStar3*(
  ts: TripleStore,
  p1, o1, p2, o2, p3, o3: uint32,
  dst: var JoinBuffer,
  b1, b2, b3: var JoinBuffer
) =
  let r1 = range2(ts.pos, p1, o1)
  let r2 = range2(ts.pos, p2, o2)
  let r3 = range2(ts.pos, p3, o3)
  collectK2(ts.pos, r1, b1)
  collectK2(ts.pos, r2, b2)
  collectK2(ts.pos, r3, b3)
  leapfrog3(b1, b2, b3, dst)

# 2-hop sorted merge join: (?a, p1, ?mid) JOIN (?mid, p2, o2) -> sorted pairs (?a, ?mid)
# Uses POS(p1) sorted by (o=?mid, s=?a) merged with POS(p2, o2) sorted by s=?mid!
proc queryPathJoinMerge*(
  ts: TripleStore,
  p1, p2, o2: uint32,
  outPairs: var JoinPairBuffer,
  midsBuf: var JoinBuffer
) =
  outPairs.len = 0'i32
  let r2 = range2(ts.pos, p2, o2)
  collectK2(ts.pos, r2, midsBuf) # sorted ?mid values

  let r1 = range1(ts.pos, p1) # sorted by (k1=o=?mid, k2=s=?a)!
  var i = r1.lo
  var j = 0'i32
  while i < r1.hi and j < midsBuf.len:
    let mid1 = ts.pos.data[i].k1
    let mid2 = midsBuf.ids[j]
    if mid1 < mid2:
      i += 1'i32
    elif mid2 < mid1:
      j += 1'i32
    else:
      # Emit all ?a sharing this ?mid
      while i < r1.hi and ts.pos.data[i].k1 == mid2:
        if outPairs.len < int32(MAX_JOIN_OUT):
          outPairs.pairs[outPairs.len] = JoinPair(a: ts.pos.data[i].k2, b: mid2)
          outPairs.len += 1'i32
        i += 1'i32
      j += 1'i32

# Directed triangle query: (?a, pred, ?b) . (?b, pred, ?c) . (?c, pred, ?a)
# Uses SPO(a, pred) -> sorted ?b, SPO(b, pred) -> sorted ?c, and OSP(a, ..., pred) -> sorted ?c!
proc queryTriangles*(
  ts: TripleStore,
  pred: uint32,
  outCount: var uint64,
  outHash: var uint64,
  bNeighbors: var JoinBuffer,
  cOutNeighbors: var JoinBuffer,
  cInNeighbors: var JoinBuffer,
  interBuf: var JoinBuffer
) =
  outCount = 0'u64
  var h = 14695981039346656037'u64
  let rAll = range1(ts.pos, pred) # (pred, o, s)
  # Iterate over unique subjects `a` having outgoing `pred`
  var prevA = 0xFFFF_FFFF'u32
  # Scan SPO entries where k1 == pred by using distinct subjects from POS(pred)
  # Collect all subjects in POS(pred) into interBuf? Better: iterate range1(ts.pos, pred) and probe SPO(s, pred)
  # To avoid duplicate `a`, scan all triples in spo (or collect unique subjects)
  for idx in 0'i32 ..< ts.spo.len:
    let a = ts.spo.data[idx].k0
    if a == prevA or ts.spo.data[idx].k1 != pred:
      continue
    prevA = a

    # Outgoing neighbors of a via SPO(a, pred, ?b) -> sorted ?b
    let rB = range2(ts.spo, a, pred)
    if rB.hi <= rB.lo:
      continue
    collectK2(ts.spo, rB, bNeighbors)

    # Incoming neighbors of a via OSP(o=a, ?c, ?p) filtered for ?p == pred -> sorted ?c
    let rIn = range1(ts.osp, a)
    cInNeighbors.len = 0'i32
    for j in rIn.lo ..< rIn.hi:
      if ts.osp.data[j].k2 == pred:
        let c = ts.osp.data[j].k1
        if cInNeighbors.len < int32(MAX_JOIN_OUT):
          # Note: OSP(o=a) is ALREADY sorted by k1=s (`c`)!
          if cInNeighbors.len == 0'i32 or cInNeighbors.ids[cInNeighbors.len - 1'i32] != c:
            cInNeighbors.ids[cInNeighbors.len] = c
            cInNeighbors.len += 1'i32

    if cInNeighbors.len == 0'i32:
      continue

    for bi in 0'i32 ..< bNeighbors.len:
      let b = bNeighbors.ids[bi]
      if b <= a:
        continue # Canonicalize triangle anchor `a < b` and `a < c` to count directed cycles once!
      let rC = range2(ts.spo, b, pred)
      if rC.hi <= rC.lo:
        continue
      collectK2(ts.spo, rC, cOutNeighbors)
      intersect2(cOutNeighbors, cInNeighbors, interBuf)
      for ci in 0'i32 ..< interBuf.len:
        let c = interBuf.ids[ci]
        if c > a and c != b:
          outCount += 1'u64
          h = (h xor uint64(a)) * 1099511628211'u64
          h = (h xor uint64(b)) * 1099511628211'u64
          h = (h xor uint64(c)) * 1099511628211'u64
  discard rAll
  outHash = h
