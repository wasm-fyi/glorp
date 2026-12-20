{.push checks: off.}

import bitset
import constraints
import scc
import solver

proc splitmix64(state: var uint64): uint64 {.inline.} =
  state += 0x9e3779b97f4a7c15'u64
  var z = state
  z = (z xor (z shr 30)) * 0xbf58476d1ce4e5b9'u64
  z = (z xor (z shr 27)) * 0x94d049bb133111eb'u64
  z xor (z shr 31)

proc fnv1a64U64(h: uint64, v: uint64): uint64 {.inline.} =
  var acc = h
  for s in 0 ..< 8:
    acc = acc xor ((v shr (s * 8)) and 0xff'u64)
    acc *= 1099511628211'u64
  acc

# Unit verification of field sensitivity, pointer cycles, dereferences, and indirect calls
proc verifyGoldenAliasSystem(checksum: var uint64): bool =
  # Objects 0..31: note object variables must be disjoint from object slots?
  # Note: in our model, object o's slot for Load/Store is variable index o (0 ..< nObjs).
  # Let's use vars 0..31 as object-memory cells and vars 32..63 as SSA pointer variables!
  resetSystem(64, 32)

  # Struct S at obj 4 with 3 fields: field0=4, field1=5, field2=6
  declareStructObj(4, 3)
  # Targets a=10, b=11, c=12
  # Function objects 20, 21
  declareFuncObj(20, 40, 41, 42)
  declareFuncObj(21, 43, 44, 45)

  let
    pStruct = 32'u32
    pF0     = 33'u32
    pF1     = 34'u32
    pLoad0  = 35'u32
    pLoad1  = 36'u32
    cycA    = 37'u32
    cycB    = 38'u32
    cycC    = 39'u32
    fp      = 46'u32
    argA    = 47'u32
    argB    = 48'u32
    callRet = 49'u32

  # pStruct = &S; pF0 = &pStruct->0; pF1 = &pStruct->1
  addConstraint(ckAddrOf, pStruct, 4)
  addConstraint(ckGep, pF0, pStruct, 0)
  addConstraint(ckGep, pF1, pStruct, 1)

  # *pF0 = &a; *pF1 = &b
  addConstraint(ckAddrOf, argA, 10)
  addConstraint(ckAddrOf, argB, 11)
  addConstraint(ckStore, pF0, argA)
  addConstraint(ckStore, pF1, argB)

  # pLoad0 = *pF0; pLoad1 = *pF1
  addConstraint(ckLoad, pLoad0, pF0)
  addConstraint(ckLoad, pLoad1, pF1)

  # Copy cycle cycA -> cycB -> cycC -> cycA fed by pLoad0
  addConstraint(ckCopy, cycA, pLoad0)
  addConstraint(ckCopy, cycB, cycA)
  addConstraint(ckCopy, cycC, cycB)
  addConstraint(ckCopy, cycA, cycC)

  # Indirect call: fp = &fn20 | &fn21; fn20 returns p0; fn21 returns &c
  addConstraint(ckAddrOf, fp, 20)
  addConstraint(ckAddrOf, fp, 21)
  addConstraint(ckCopy, 42, 40) # fn20: ret = param0
  addConstraint(ckAddrOf, 45, 12) # fn21: ret = &c
  addIndirectCall(fp, pLoad0, pLoad1, callRet)

  let st = solveAndersen()
  if not verifyFixpoint(): return false

  # Field sensitivity check: pLoad0 must contain 10 and NOT 11; pLoad1 must contain 11 and NOT 10
  let rl0 = findRep(pLoad0)
  let rl1 = findRep(pLoad1)
  if not sbTest(gUf.pts[rl0], 10) or sbTest(gUf.pts[rl0], 11): return false
  if not sbTest(gUf.pts[rl1], 11) or sbTest(gUf.pts[rl1], 10): return false

  # Cycle collapsing check: cycA, cycB, cycC must share the same representative
  if findRep(cycA) != findRep(cycB) or findRep(cycB) != findRep(cycC): return false

  # Indirect call resolution: callRet must point to {10, 12}
  let rret = findRep(callRet)
  if not sbTest(gUf.pts[rret], 10) or not sbTest(gUf.pts[rret], 12): return false
  if sbTest(gUf.pts[rret], 11): return false

  checksum = fnv1a64U64(checksum, uint64(st.collapsedScc))
  checksum = fnv1a64U64(checksum, uint64(st.callsResolved))
  checksum = sbHash(gUf.pts[rret], checksum)
  true

# Procedurally synthesizes a realistic large pointer-constraint system with struct fields,
# multi-level loads/stores, copy cycles, and indirect function-pointer calls.
proc runProceduralWorkload(round: uint32, checksum: var uint64): bool =
  var rng = 0x414E44455253454E'u64 xor (uint64(round + 1) * 0x9e3779b97f4a7c15'u64)

  let nObjs = 220'u32 + round * 24'u32
  let nVars = 560'u32 + round * 48'u32
  resetSystem(nVars, nObjs)

  # Partition objects into structs (4 fields each), function objects, and scalar targets
  var objCursor = 0'u32
  let numStructs = 24'u32
  for s in 0'u32 ..< numStructs:
    let fields = 2'u32 + (s and 3'u32)
    declareStructObj(objCursor, fields)
    objCursor += fields

  let fnBase = objCursor
  let numFuncs = 12'u32
  let fnVarBase = nObjs + 16'u32
  for f in 0'u32 ..< numFuncs:
    let p0 = fnVarBase + f * 3'u32
    let p1 = p0 + 1'u32
    let rv = p0 + 2'u32
    declareFuncObj(fnBase + f, p0, p1, rv)
    # Function bodies connect params/structs to return var
    addConstraint(ckCopy, rv, if (f and 1'u32) == 0'u32: p0 else: p1)
    if (f and 3'u32) == 0'u32:
      addConstraint(ckGep, rv, p0, 1)
    objCursor += 1

  let ssaBase = fnVarBase + numFuncs * 3'u32
  let ssaSpan = nVars - ssaBase

  # 1. Seed AddrOf constraints
  for i in 0'u32 ..< 96'u32:
    let v = ssaBase + uint32(splitmix64(rng) mod uint64(ssaSpan))
    let o = uint32(splitmix64(rng) mod uint64(nObjs))
    addConstraint(ckAddrOf, v, o)

  # 2. Copy chains & deliberate SCC cycles (both 3-cycles and 5-cycles)
  for c in 0'u32 ..< 16'u32:
    let baseV = ssaBase + (c * 7'u32) mod (ssaSpan - 6'u32)
    let clen = if (c and 1'u32) == 0'u32: 3'u32 else: 5'u32
    for k in 0'u32 ..< clen:
      let a = baseV + k
      let b = baseV + ((k + 1'u32) mod clen)
      addConstraint(ckCopy, b, a)

  for i in 0'u32 ..< 360'u32:
    let dst = ssaBase + uint32(splitmix64(rng) mod uint64(ssaSpan))
    let src = ssaBase + uint32(splitmix64(rng) mod uint64(ssaSpan))
    addConstraint(ckCopy, dst, src)

  # 3. Field-sensitive GEP edges
  for i in 0'u32 ..< 110'u32:
    let dst = ssaBase + uint32(splitmix64(rng) mod uint64(ssaSpan))
    let src = ssaBase + uint32(splitmix64(rng) mod uint64(ssaSpan))
    let off = 1'u32 + uint32(splitmix64(rng) mod 3'u64)
    addConstraint(ckGep, dst, src, off)

  # 4. Complex Load & Store dereferences
  for i in 0'u32 ..< 180'u32:
    let lhs = ssaBase + uint32(splitmix64(rng) mod uint64(ssaSpan))
    let rhs = ssaBase + uint32(splitmix64(rng) mod uint64(ssaSpan))
    if (i and 1'u32) == 0'u32:
      addConstraint(ckStore, lhs, rhs)
    else:
      addConstraint(ckLoad, lhs, rhs)

  # 5. Indirect function-pointer call sites
  for i in 0'u32 ..< 14'u32:
    let fpV = ssaBase + ((i * 11'u32) mod ssaSpan)
    addConstraint(ckAddrOf, fpV, fnBase + (i mod numFuncs))
    addConstraint(ckAddrOf, fpV, fnBase + ((i + 3'u32) mod numFuncs))
    let a0 = ssaBase + ((i * 13'u32 + 1'u32) mod ssaSpan)
    let a1 = ssaBase + ((i * 17'u32 + 2'u32) mod ssaSpan)
    let rv = ssaBase + ((i * 19'u32 + 3'u32) mod ssaSpan)
    addIndirectCall(fpV, a0, a1, rv)

  let st = solveAndersen()
  if not verifyFixpoint(): return false

  checksum = fnv1a64U64(checksum, uint64(st.iterations))
  checksum = fnv1a64U64(checksum, uint64(st.edgesAdded))
  checksum = fnv1a64U64(checksum, uint64(st.collapsedScc))
  checksum = fnv1a64U64(checksum, uint64(st.callsResolved))

  var totalPts = 0'u64
  for v in 0'u32 ..< nVars:
    let r = findRep(v)
    totalPts += uint64(sbCount(gUf.pts[r]))
    if (v and 15'u32) == 0'u32:
      checksum = sbHash(gUf.pts[r], checksum)
  checksum = fnv1a64U64(checksum, totalPts)
  true

proc benchmark*(): uint64 {.exportc.} =
  var checksum = 14695981039346656037'u64
  if not verifyGoldenAliasSystem(checksum):
    return 0xDEAD0001'u64

  for round in 0'u32 ..< 6'u32:
    if not runProceduralWorkload(round, checksum):
      return 0xDEAD0002'u64 xor uint64(round)

  checksum
