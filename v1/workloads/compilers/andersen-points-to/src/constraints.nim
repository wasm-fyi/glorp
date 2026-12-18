{.push checks: off.}

const
  MAX_VARS*        = 1024
  MAX_OBJS*        = 1024
  MAX_CONSTRAINTS* = 8192
  MAX_EDGES*       = 32768
  MAX_CALLS*       = 256
  MAX_FUNCS*       = 128

type
  ConstraintKind* = enum
    ckAddrOf,   # lhs = &obj
    ckCopy,     # lhs = rhs
    ckGep,      # lhs = &rhs->offset (pts(lhs) >= shift(pts(rhs), offset))
    ckLoad,     # lhs = *rhs
    ckStore     # *lhs = rhs

  Constraint* = object
    kind*: ConstraintKind
    lhs*: uint32
    rhs*: uint32
    offset*: uint32

  IndirectCall* = object
    fpVar*: uint32
    arg0*: uint32
    arg1*: uint32
    retVar*: uint32

  FuncSig* = object
    fnObjId*: uint32
    param0*: uint32
    param1*: uint32
    retVar*: uint32

  EdgeKind* = enum
    ekCopy, ekGep, ekLoad, ekStore, ekCall

  AdjEdge* = object
    kind*: EdgeKind
    target*: uint32
    aux*: uint32 # field offset for ekGep, or callIdx for ekCall
    next*: int32

  ConstraintSystem* = object
    numVars*: uint32
    numObjs*: uint32
    objFieldSpan*: array[MAX_OBJS, uint16] # number of remaining fields from this obj slot (>=1)
    isFuncObj*: array[MAX_OBJS, uint8]
    funcIdxOfObj*: array[MAX_OBJS, int16]

    constraints*: array[MAX_CONSTRAINTS, Constraint]
    numConstraints*: int32

    calls*: array[MAX_CALLS, IndirectCall]
    numCalls*: int32
    funcs*: array[MAX_FUNCS, FuncSig]
    numFuncs*: int32

    edges*: array[MAX_EDGES, AdjEdge]
    numEdges*: int32
    headCopy*: array[MAX_VARS, int32]
    headGep*: array[MAX_VARS, int32]
    headComplex*: array[MAX_VARS, int32] # Load, Store, Call keyed by deref var

var gSys*: ConstraintSystem

proc resetSystem*(nVars, nObjs: uint32) =
  gSys.numVars = nVars
  gSys.numObjs = nObjs
  gSys.numConstraints = 0
  gSys.numCalls = 0
  gSys.numFuncs = 0
  gSys.numEdges = 0
  for i in 0 ..< int(nObjs):
    gSys.objFieldSpan[i] = 1
    gSys.isFuncObj[i] = 0
    gSys.funcIdxOfObj[i] = -1
  for i in 0 ..< int(nVars):
    gSys.headCopy[i] = -1
    gSys.headGep[i] = -1
    gSys.headComplex[i] = -1

proc declareStructObj*(baseObj, numFields: uint32) =
  for f in 0'u32 ..< numFields:
    if baseObj + f < MAX_OBJS:
      gSys.objFieldSpan[baseObj + f] = uint16(numFields - f)

proc declareFuncObj*(fnObj, p0, p1, retV: uint32) =
  if gSys.numFuncs < MAX_FUNCS and fnObj < MAX_OBJS:
    let fid = gSys.numFuncs
    gSys.numFuncs += 1
    gSys.funcs[fid] = FuncSig(fnObjId: fnObj, param0: p0, param1: p1, retVar: retV)
    gSys.isFuncObj[fnObj] = 1
    gSys.funcIdxOfObj[fnObj] = int16(fid)

proc addConstraint*(kind: ConstraintKind, lhs, rhs: uint32, offset: uint32 = 0) =
  if gSys.numConstraints < MAX_CONSTRAINTS:
    gSys.constraints[gSys.numConstraints] = Constraint(kind: kind, lhs: lhs, rhs: rhs, offset: offset)
    gSys.numConstraints += 1

proc addIndirectCall*(fpVar, arg0, arg1, retVar: uint32) =
  if gSys.numCalls < MAX_CALLS:
    gSys.calls[gSys.numCalls] = IndirectCall(fpVar: fpVar, arg0: arg0, arg1: arg1, retVar: retVar)
    gSys.numCalls += 1

proc hasCopyEdge*(u, v: uint32): bool =
  var e = gSys.headCopy[u]
  while e >= 0:
    if gSys.edges[e].target == v: return true
    e = gSys.edges[e].next
  false

proc addCopyEdge*(u, v: uint32): bool =
  if u == v: return false
  if hasCopyEdge(u, v): return false
  if gSys.numEdges >= MAX_EDGES: return false
  let id = gSys.numEdges
  gSys.numEdges += 1
  gSys.edges[id] = AdjEdge(kind: ekCopy, target: v, aux: 0, next: gSys.headCopy[u])
  gSys.headCopy[u] = id
  true

proc addGepEdge*(u, v, offset: uint32) =
  if gSys.numEdges >= MAX_EDGES: return
  let id = gSys.numEdges
  gSys.numEdges += 1
  gSys.edges[id] = AdjEdge(kind: ekGep, target: v, aux: offset, next: gSys.headGep[u])
  gSys.headGep[u] = id

proc addComplexEdge*(derefVar: uint32, kind: EdgeKind, target, aux: uint32) =
  if gSys.numEdges >= MAX_EDGES: return
  let id = gSys.numEdges
  gSys.numEdges += 1
  gSys.edges[id] = AdjEdge(kind: kind, target: target, aux: aux, next: gSys.headComplex[derefVar])
  gSys.headComplex[derefVar] = id
