{.push checks: off.}

import intern

const
  MaxNodes* = 32768
  MaxVecElems* = 16384
  NilNode* = 0'i32

type
  NodeKind* = enum
    nkNil
    nkBool
    nkInt
    nkChar
    nkString
    nkSymbol
    nkCons
    nkVector

  SExprNode* = object
    kind*: NodeKind
    a*: int32 # boolVal, charCode, strOff, symId, car, vecOff
    b*: int32 # strLen, cdr, vecLen
    i64*: int64

var
  nodes*: array[MaxNodes, SExprNode]
  nodeCount*: int32 = 1
  vecElems*: array[MaxVecElems, int32]
  vecElemCount*: int32 = 0

proc resetAst*() =
  nodeCount = 1
  vecElemCount = 0
  nodes[0] = SExprNode(kind: nkNil, a: 0, b: 0, i64: 0)

proc allocNode(n: SExprNode): int32 =
  if nodeCount >= MaxNodes:
    return -1
  let id = nodeCount
  nodeCount += 1
  nodes[id] = n
  id

proc mkBool*(v: bool): int32 =
  allocNode(SExprNode(kind: nkBool, a: (if v: 1'i32 else: 0'i32), b: 0, i64: 0))

proc mkInt*(v: int64): int32 =
  allocNode(SExprNode(kind: nkInt, a: 0, b: 0, i64: v))

proc mkChar*(c: int32): int32 =
  allocNode(SExprNode(kind: nkChar, a: c, b: 0, i64: 0))

proc mkString*(src: ptr UncheckedArray[char], n: int): int32 =
  var off: uint32 = 0
  if not allocStringBytes(src, n, off):
    return -1
  allocNode(SExprNode(kind: nkString, a: int32(off), b: int32(n), i64: 0))

proc mkSymbol*(symId: int32): int32 =
  if symId == InvalidSym:
    return -1
  allocNode(SExprNode(kind: nkSymbol, a: symId, b: 0, i64: 0))

proc mkCons*(carId: int32, cdrId: int32): int32 =
  if carId < 0 or cdrId < 0:
    return -1
  allocNode(SExprNode(kind: nkCons, a: carId, b: cdrId, i64: 0))

proc mkVector*(elems: ptr UncheckedArray[int32], n: int): int32 =
  if vecElemCount + int32(n) > MaxVecElems:
    return -1
  let off = vecElemCount
  for i in 0 ..< n:
    vecElems[off + int32(i)] = elems[i]
  vecElemCount += int32(n)
  allocNode(SExprNode(kind: nkVector, a: off, b: int32(n), i64: 0))

proc wrapUnary*(symId: int32, arg: int32): int32 =
  let tail = mkCons(arg, NilNode)
  if tail < 0:
    return -1
  mkCons(mkSymbol(symId), tail)

proc listLen*(id: int32): int32 =
  var cur = id
  var count: int32 = 0
  while cur > 0 and nodes[cur].kind == nkCons:
    count += 1
    cur = nodes[cur].b
    if count > MaxNodes:
      return -1
  if cur == NilNode:
    return count
  -1 # improper/dotted list

proc sexprEqual*(x: int32, y: int32): bool =
  if x == y:
    return true
  if x < 0 or y < 0:
    return false
  let nx = addr nodes[x]
  let ny = addr nodes[y]
  if nx.kind != ny.kind:
    return false
  case nx.kind
  of nkNil:
    true
  of nkBool, nkChar, nkSymbol:
    nx.a == ny.a
  of nkInt:
    nx.i64 == ny.i64
  of nkString:
    if nx.b != ny.b:
      return false
    let pa = cast[ptr UncheckedArray[char]](addr strPool[nx.a])
    let pb = cast[ptr UncheckedArray[char]](addr strPool[ny.a])
    bytesEq(pa, pb, int(nx.b))
  of nkCons:
    sexprEqual(nx.a, ny.a) and sexprEqual(nx.b, ny.b)
  of nkVector:
    if nx.b != ny.b:
      return false
    for i in 0 ..< nx.b:
      if not sexprEqual(vecElems[nx.a + i], vecElems[ny.a + i]):
        return false
    true

proc mixU64(h: uint64, v: uint64): uint64 {.inline.} =
  var acc = h xor v
  acc *= 1099511628211'u64
  acc = acc xor (acc shr 33)
  acc

proc hashSexpr*(id: int32, depth: int32 = 0): uint64 =
  if id < 0 or depth > 96:
    return 0xdeadbeef'u64
  let n = addr nodes[id]
  var h = mixU64(14695981039346656037'u64, uint64(ord(n.kind)))
  case n.kind
  of nkNil:
    h = mixU64(h, 0x1111'u64)
  of nkBool, nkChar:
    h = mixU64(h, uint64(n.a))
  of nkInt:
    h = mixU64(h, cast[uint64](n.i64))
  of nkString:
    h = mixU64(h, uint64(n.b))
    let p = cast[ptr UncheckedArray[char]](addr strPool[n.a])
    h = mixU64(h, fnv1aBytes(p, int(n.b)))
  of nkSymbol:
    let ent = addr symEntries[n.a]
    h = mixU64(h, ent.hash)
  of nkCons:
    h = mixU64(h, hashSexpr(n.a, depth + 1))
    h = mixU64(h, hashSexpr(n.b, depth + 1))
  of nkVector:
    h = mixU64(h, uint64(n.b))
    for i in 0 ..< n.b:
      h = mixU64(h, hashSexpr(vecElems[n.a + i], depth + 1))
  h

# Expand a quasiquote template at nesting level 1 (preserving nested quasiquotes)
proc expandQuasiquote*(form: int32, level: int32): int32 =
  if form < 0:
    return -1
  let n = addr nodes[form]
  if n.kind == nkCons:
    let head = n.a
    if nodes[head].kind == nkSymbol:
      let sid = nodes[head].a
      if sid == symUnquote:
        if n.b > 0 and nodes[n.b].kind == nkCons and nodes[n.b].b == NilNode:
          if level == 1:
            return nodes[n.b].a
          let inner = expandQuasiquote(nodes[n.b].a, level - 1)
          return wrapUnary(symUnquote, inner)
      elif sid == symQuasiquote:
        if n.b > 0 and nodes[n.b].kind == nkCons and nodes[n.b].b == NilNode:
          let inner = expandQuasiquote(nodes[n.b].a, level + 1)
          return wrapUnary(symQuasiquote, inner)
    # List elements: transform (a . d) into (cons/append ...) representation
    if nodes[head].kind == nkCons:
      let hcar = nodes[head].a
      let hcdr = nodes[head].b
      if nodes[hcar].kind == nkSymbol and nodes[hcar].a == symUnquoteSplicing:
        if level == 1 and hcdr > 0 and nodes[hcdr].kind == nkCons and nodes[hcdr].b == NilNode:
          let rest = expandQuasiquote(n.b, level)
          return mkCons(mkSymbol(symAppend), mkCons(nodes[hcdr].a, mkCons(rest, NilNode)))
    let ea = expandQuasiquote(n.a, level)
    let ed = expandQuasiquote(n.b, level)
    return mkCons(mkSymbol(symCons), mkCons(ea, mkCons(ed, NilNode)))
  elif n.kind == nkVector:
    var tmp: array[256, int32]
    let cnt = min(int(n.b), 256)
    for i in 0 ..< cnt:
      tmp[i] = expandQuasiquote(vecElems[n.a + int32(i)], level)
      if tmp[i] < 0:
        return -1
    return mkVector(cast[ptr UncheckedArray[int32]](addr tmp[0]), cnt)
  wrapUnary(symQuote, form)
