import sym_ast

proc simd_intersect_boxes4(
  loA: ptr int32, hiA: ptr int32,
  loB: ptr int32, hiB: ptr int32
): int32 {.importc, cdecl.}

type
  Interval* = object
    lo*: int32
    hi*: int32

  Box* = object
    lo*: array[MAX_VARS, int32]
    hi*: array[MAX_VARS, int32]

  SolveResult* = object
    sat*: bool
    model*: array[MAX_VARS, int32]

proc initBox*(): Box =
  for i in 0 ..< MAX_VARS:
    result.lo[i] = -1024
    result.hi[i] = 1024

proc evalInterval(p: SymPool, id: int32, box: Box): Interval =
  let n = p.nodes[id]
  case n.kind
  of skConst:
    Interval(lo: n.val, hi: n.val)
  of skVar:
    Interval(lo: box.lo[n.val], hi: box.hi[n.val])
  of skAdd:
    let a = evalInterval(p, n.lhs, box)
    let b = evalInterval(p, n.rhs, box)
    Interval(lo: a.lo + b.lo, hi: a.hi + b.hi)
  of skSub:
    let a = evalInterval(p, n.lhs, box)
    let b = evalInterval(p, n.rhs, box)
    Interval(lo: a.lo - b.hi, hi: a.hi - b.lo)
  of skMul:
    let a = evalInterval(p, n.lhs, box)
    let b = evalInterval(p, n.rhs, box)
    let p0 = a.lo * b.lo
    let p1 = a.lo * b.hi
    let p2 = a.hi * b.lo
    let p3 = a.hi * b.hi
    Interval(lo: min(min(p0, p1), min(p2, p3)), hi: max(max(p0, p1), max(p2, p3)))
  of skAnd:
    let b = evalInterval(p, n.rhs, box)
    if b.lo >= 0 and b.lo == b.hi:
      Interval(lo: 0, hi: b.hi)
    else:
      Interval(lo: -1048576, hi: 1048576)
  of skShl:
    let a = evalInterval(p, n.lhs, box)
    let b = evalInterval(p, n.rhs, box)
    if b.lo >= 0 and b.hi <= 15 and b.lo == b.hi:
      let f = 1'i32 shl b.lo
      Interval(lo: a.lo * f, hi: a.hi * f)
    else:
      Interval(lo: -1048576, hi: 1048576)
  of skEq:
    let a = evalInterval(p, n.lhs, box)
    let b = evalInterval(p, n.rhs, box)
    if a.hi < b.lo or b.hi < a.lo: Interval(lo: 0, hi: 0)
    elif a.lo == a.hi and b.lo == b.hi and a.lo == b.lo: Interval(lo: 1, hi: 1)
    else: Interval(lo: 0, hi: 1)
  of skNe:
    let a = evalInterval(p, n.lhs, box)
    let b = evalInterval(p, n.rhs, box)
    if a.hi < b.lo or b.hi < a.lo: Interval(lo: 1, hi: 1)
    elif a.lo == a.hi and b.lo == b.hi and a.lo == b.lo: Interval(lo: 0, hi: 0)
    else: Interval(lo: 0, hi: 1)
  of skLt:
    let a = evalInterval(p, n.lhs, box)
    let b = evalInterval(p, n.rhs, box)
    if a.hi < b.lo: Interval(lo: 1, hi: 1)
    elif a.lo >= b.hi: Interval(lo: 0, hi: 0)
    else: Interval(lo: 0, hi: 1)
  of skLe:
    let a = evalInterval(p, n.lhs, box)
    let b = evalInterval(p, n.rhs, box)
    if a.hi <= b.lo: Interval(lo: 1, hi: 1)
    elif a.lo > b.hi: Interval(lo: 0, hi: 0)
    else: Interval(lo: 0, hi: 1)
  of skGt:
    let a = evalInterval(p, n.lhs, box)
    let b = evalInterval(p, n.rhs, box)
    if a.lo > b.hi: Interval(lo: 1, hi: 1)
    elif a.hi <= b.lo: Interval(lo: 0, hi: 0)
    else: Interval(lo: 0, hi: 1)
  of skGe:
    let a = evalInterval(p, n.lhs, box)
    let b = evalInterval(p, n.rhs, box)
    if a.lo >= b.hi: Interval(lo: 1, hi: 1)
    elif a.hi < b.lo: Interval(lo: 0, hi: 0)
    else: Interval(lo: 0, hi: 1)
  of skNot:
    let a = evalInterval(p, n.lhs, box)
    if a.lo == 0 and a.hi == 0: Interval(lo: 1, hi: 1)
    elif a.lo > 0 or a.hi < 0: Interval(lo: 0, hi: 0)
    else: Interval(lo: 0, hi: 1)

# Propagate bound tightening on relational constraints and narrow with SIMD128 box intersection.
proc tightenVarBound(p: SymPool, exprId: int32, reqLo, reqHi: int32, b: var Box) =
  let n = p.nodes[exprId]
  case n.kind
  of skVar:
    let v = n.val
    if reqLo > b.lo[v]: b.lo[v] = reqLo
    if reqHi < b.hi[v]: b.hi[v] = reqHi
  of skAdd:
    let ia = evalInterval(p, n.lhs, b)
    let ib = evalInterval(p, n.rhs, b)
    tightenVarBound(p, n.lhs, reqLo - ib.hi, reqHi - ib.lo, b)
    tightenVarBound(p, n.rhs, reqLo - ia.hi, reqHi - ia.lo, b)
  of skSub:
    let ia = evalInterval(p, n.lhs, b)
    let ib = evalInterval(p, n.rhs, b)
    tightenVarBound(p, n.lhs, reqLo + ib.lo, reqHi + ib.hi, b)
    tightenVarBound(p, n.rhs, ia.lo - reqHi, ia.hi - reqLo, b)
  else: discard

proc propagateConstraints(p: SymPool, conds: array[MAX_PATH_CONDS, int32], nConds: int32, box: var Box): bool =
  var targetBox = box
  for pass in 0 ..< 4:
    for i in 0 ..< nConds:
      let iv = evalInterval(p, conds[i], targetBox)
      if iv.hi == 0 and iv.lo == 0:
        return false
      let n = p.nodes[conds[i]]
      case n.kind
      of skEq:
        let ia = evalInterval(p, n.lhs, targetBox)
        let ib = evalInterval(p, n.rhs, targetBox)
        tightenVarBound(p, n.lhs, ib.lo, ib.hi, targetBox)
        tightenVarBound(p, n.rhs, ia.lo, ia.hi, targetBox)
      of skLt:
        let ia = evalInterval(p, n.lhs, targetBox)
        let ib = evalInterval(p, n.rhs, targetBox)
        tightenVarBound(p, n.lhs, targetBox.lo[0], ib.hi - 1, targetBox)
        tightenVarBound(p, n.rhs, ia.lo + 1, targetBox.hi[0], targetBox)
      of skLe:
        let ia = evalInterval(p, n.lhs, targetBox)
        let ib = evalInterval(p, n.rhs, targetBox)
        tightenVarBound(p, n.lhs, -1048576, ib.hi, targetBox)
        tightenVarBound(p, n.rhs, ia.lo, 1048576, targetBox)
      of skGt:
        let ia = evalInterval(p, n.lhs, targetBox)
        let ib = evalInterval(p, n.rhs, targetBox)
        tightenVarBound(p, n.lhs, ib.lo + 1, 1048576, targetBox)
        tightenVarBound(p, n.rhs, -1048576, ia.hi - 1, targetBox)
      of skGe:
        let ia = evalInterval(p, n.lhs, targetBox)
        let ib = evalInterval(p, n.rhs, targetBox)
        tightenVarBound(p, n.lhs, ib.lo, 1048576, targetBox)
        tightenVarBound(p, n.rhs, -1048576, ia.hi, targetBox)
      else: discard

    # Use SIMD128 4-lane intersection on both halves of the 8-var box
    if simd_intersect_boxes4(addr box.lo[0], addr box.hi[0], addr targetBox.lo[0], addr targetBox.hi[0]) != 0:
      return false
    if simd_intersect_boxes4(addr box.lo[4], addr box.hi[4], addr targetBox.lo[4], addr targetBox.hi[4]) != 0:
      return false
    targetBox = box
  true

proc checkConcreteModel(p: SymPool, conds: array[MAX_PATH_CONDS, int32], nConds: int32, m: array[MAX_VARS, int32]): bool =
  for i in 0 ..< nConds:
    if evalConcreteExpr(p, conds[i], m) == 0:
      return false
  true

proc branchAndBound(
  p: SymPool, conds: array[MAX_PATH_CONDS, int32], nConds: int32,
  numVars: int32, box: Box, depth: int32
): SolveResult =
  var b = box
  if not propagateConstraints(p, conds, nConds, b):
    return SolveResult(sat: false)

  # Probe midpoint & boundary points quickly
  var midModel: array[MAX_VARS, int32]
  var loModel: array[MAX_VARS, int32]
  var hiModel: array[MAX_VARS, int32]
  for i in 0 ..< numVars:
    midModel[i] = b.lo[i] + ((b.hi[i] - b.lo[i]) div 2)
    loModel[i] = b.lo[i]
    hiModel[i] = b.hi[i]

  if checkConcreteModel(p, conds, nConds, midModel):
    return SolveResult(sat: true, model: midModel)
  if checkConcreteModel(p, conds, nConds, loModel):
    return SolveResult(sat: true, model: loModel)
  if checkConcreteModel(p, conds, nConds, hiModel):
    return SolveResult(sat: true, model: hiModel)

  if depth >= 16:
    return SolveResult(sat: false)

  # Pick widest variable domain to split
  var bestVar: int32 = -1
  var bestWidth: int32 = 0
  for i in 0 ..< numVars:
    let w = b.hi[i] - b.lo[i]
    if w > bestWidth:
      bestWidth = w
      bestVar = i

  if bestVar < 0:
    return SolveResult(sat: false)

  let mid = b.lo[bestVar] + (bestWidth div 2)
  var leftBox = b
  leftBox.hi[bestVar] = mid
  let rLeft = branchAndBound(p, conds, nConds, numVars, leftBox, depth + 1)
  if rLeft.sat:
    return rLeft

  var rightBox = b
  rightBox.lo[bestVar] = mid + 1
  return branchAndBound(p, conds, nConds, numVars, rightBox, depth + 1)

proc solvePath*(p: SymPool, conds: array[MAX_PATH_CONDS, int32], nConds: int32, numVars: int32): SolveResult =
  let b = initBox()
  branchAndBound(p, conds, nConds, numVars, b, 0)
