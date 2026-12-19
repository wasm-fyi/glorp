import types
import patience

type
  Snake = object
    x0, y0, x1, y1: int32

  MyersWorkspace = object
    vf: seq[int32]
    vb: seq[int32]

proc findMiddleSnake(ws: var MyersWorkspace, idsA, idsB: seq[int32],
                     a0, a1, b0, b1: int32): Snake =
  let n = a1 - a0
  let m = b1 - b0
  let maxD = n + m
  let off = maxD + 2
  let need = 2 * off + 4
  if ws.vf.len < need:
    ws.vf = newSeq[int32](need)
    ws.vb = newSeq[int32](need)

  let delta = n - m
  let odd = (delta and 1) != 0
  let halfMax = (maxD + 1) shr 1

  ws.vf[1 + off] = 0
  ws.vb[-1 + off] = n

  for d in 0 .. halfMax:
    # Forward search
    var k = -d
    while k <= d:
      var x: int32
      if k == -d or (k != d and ws.vf[k - 1 + off] < ws.vf[k + 1 + off]):
        x = ws.vf[k + 1 + off]
      else:
        x = ws.vf[k - 1 + off] + 1
      var y = x - k
      let x0 = x
      let y0 = y
      while x >= 0 and y >= 0 and x < n and y < m and idsA[a0 + x] == idsB[b0 + y]:
        inc x
        inc y
      ws.vf[k + off] = x
      if odd and k >= delta - (d - 1) and k <= delta + (d - 1):
        let c = k - delta
        if x >= ws.vb[c + off]:
          return Snake(x0: a0 + x0, y0: b0 + y0, x1: a0 + x, y1: b0 + y)
      k += 2

    # Backward search
    var c = -d
    while c <= d:
      let kb = c + delta
      var x: int32
      if c == d or (c != -d and ws.vb[c - 1 + off] < ws.vb[c + 1 + off]):
        x = ws.vb[c - 1 + off]
      else:
        x = ws.vb[c + 1 + off] - 1
      var y = x - kb
      let x1 = x
      let y1 = y
      while x > 0 and y > 0 and x <= n and y <= m and idsA[a0 + x - 1] == idsB[b0 + y - 1]:
        dec x
        dec y
      ws.vb[c + off] = x
      if (not odd) and kb >= -d and kb <= d:
        if ws.vf[kb + off] >= x:
          return Snake(x0: a0 + x, y0: b0 + y, x1: a0 + x1, y1: b0 + y1)
      c += 2

  Snake(x0: a0, y0: b0, x1: a0, y1: b0)

proc myersRange(ws: var MyersWorkspace, idsA, idsB: seq[int32],
                a0In, a1In, b0In, b1In: int32, ops: var seq[EditOp]) =
  var a0 = a0In
  var a1 = a1In
  var b0 = b0In
  var b1 = b1In

  # Trim common prefix
  while a0 < a1 and b0 < b1 and idsA[a0] == idsB[b0]:
    ops.add(EditOp(kind: ekKeep, aIdx: a0, bIdx: b0))
    inc a0
    inc b0

  # Trim common suffix
  var sufCount = 0'i32
  while a1 > a0 and b1 > b0 and idsA[a1 - 1] == idsB[b1 - 1]:
    dec a1
    dec b1
    inc sufCount

  if a0 == a1:
    for j in b0 ..< b1:
      ops.add(EditOp(kind: ekInsert, aIdx: a0, bIdx: j))
  elif b0 == b1:
    for i in a0 ..< a1:
      ops.add(EditOp(kind: ekDelete, aIdx: i, bIdx: b0))
  else:
    let sn = findMiddleSnake(ws, idsA, idsB, a0, a1, b0, b1)
    myersRange(ws, idsA, idsB, a0, sn.x0, b0, sn.y0, ops)
    var sx = sn.x0
    var sy = sn.y0
    while sx < sn.x1 and sy < sn.y1:
      ops.add(EditOp(kind: ekKeep, aIdx: sx, bIdx: sy))
      inc sx
      inc sy
    myersRange(ws, idsA, idsB, sn.x1, a1, sn.y1, b1, ops)

  for s in 0 ..< sufCount:
    ops.add(EditOp(kind: ekKeep, aIdx: a1 + s, bIdx: b1 + s))

proc diffPatienceMyers*(docA, docB: var Document): (seq[EditOp], DiffStats) =
  let numIds = internDocuments(docA, docB)
  let nA = docA.lines.len
  let nB = docB.lines.len
  var idsA = newSeq[int32](nA)
  var idsB = newSeq[int32](nB)
  for i in 0 ..< nA: idsA[i] = docA.lines[i].id
  for j in 0 ..< nB: idsB[j] = docB.lines[j].id

  let anchors = findPatienceAnchors(idsA, idsB, numIds, 0, int32(nA), 0, int32(nB))
  var ws = MyersWorkspace(vf: @[], vb: @[])
  var ops: seq[EditOp] = @[]

  var prevA = 0'i32
  var prevB = 0'i32
  for ai in 0 ..< anchors.len:
    let anc = anchors[ai]
    if prevA < anc.aPos or prevB < anc.bPos:
      myersRange(ws, idsA, idsB, prevA, anc.aPos, prevB, anc.bPos, ops)
    ops.add(EditOp(kind: ekKeep, aIdx: anc.aPos, bIdx: anc.bPos))
    prevA = anc.aPos + 1
    prevB = anc.bPos + 1

  if prevA < int32(nA) or prevB < int32(nB):
    myersRange(ws, idsA, idsB, prevA, int32(nA), prevB, int32(nB), ops)

  var stats = DiffStats(
    anchorsFound: int32(anchors.len),
    lisLen: int32(anchors.len),
    keeps: 0,
    deletes: 0,
    inserts: 0,
    hunks: 0
  )
  var inChange = false
  var keepGap = 0
  for i in 0 ..< ops.len:
    case ops[i].kind
    of ekKeep:
      inc stats.keeps
      if inChange:
        inc keepGap
        if keepGap > 6:
          inChange = false
    of ekDelete:
      inc stats.deletes
      if not inChange:
        inc stats.hunks
        inChange = true
      keepGap = 0
    of ekInsert:
      inc stats.inserts
      if not inChange:
        inc stats.hunks
        inChange = true
      keepGap = 0

  (ops, stats)

proc verifyEditScript*(docA, docB: Document, ops: seq[EditOp]): bool =
  var curA = 0'i32
  var curB = 0'i32
  for i in 0 ..< ops.len:
    let op = ops[i]
    case op.kind
    of ekKeep:
      if op.aIdx != curA or op.bIdx != curB: return false
      if curA >= int32(docA.lines.len) or curB >= int32(docB.lines.len): return false
      if docA.lines[curA].id != docB.lines[curB].id: return false
      inc curA
      inc curB
    of ekDelete:
      if op.aIdx != curA or curA >= int32(docA.lines.len): return false
      inc curA
    of ekInsert:
      if op.bIdx != curB or curB >= int32(docB.lines.len): return false
      inc curB
  curA == int32(docA.lines.len) and curB == int32(docB.lines.len)
