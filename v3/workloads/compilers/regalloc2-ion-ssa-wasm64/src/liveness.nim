import ssa_ir

const
  MAX_RANGES* = 512
  MAX_USES* = 512

type
  BitSet* = array[2, uint64] # supports up to 128 VRegs

  UsePos* = object
    pt*: int32
    vreg*: int16
    constraint*: OperandConstraint
    weight*: uint32

  LiveRange* = object
    vreg*: int16
    startPt*: int32
    endPt*: int32
    bundleId*: int16
    weight*: uint32
    fixedPref*: int8
    hasFixed*: bool
    useStart*: int16
    useCount*: int16

  LivenessInfo* = object
    liveIn*: array[MAX_BLOCKS, BitSet]
    liveOut*: array[MAX_BLOCKS, BitSet]
    ranges*: array[MAX_RANGES, LiveRange]
    numRanges*: int16
    uses*: array[MAX_USES, UsePos]
    numUses*: int16
    clobberPts*: array[64, int32]
    numClobbers*: int16
    blockStartPt*: array[MAX_BLOCKS, int32]
    blockEndPt*: array[MAX_BLOCKS, int32]

proc bsClear*(s: var BitSet) =
  s[0] = 0'u64
  s[1] = 0'u64

proc bsSet*(s: var BitSet, idx: int16) =
  let w = idx shr 6
  let b = idx and 63
  s[w] = s[w] or (1'u64 shl b)

proc bsUnset*(s: var BitSet, idx: int16) =
  let w = idx shr 6
  let b = idx and 63
  s[w] = s[w] and (not (1'u64 shl b))

proc bsTest*(s: BitSet, idx: int16): bool =
  let w = idx shr 6
  let b = idx and 63
  return ((s[w] shr b) and 1'u64) != 0'u64

proc bsOr*(dst: var BitSet, src: BitSet): bool =
  let o0 = dst[0]
  let o1 = dst[1]
  dst[0] = o0 or src[0]
  dst[1] = o1 or src[1]
  return (dst[0] != o0) or (dst[1] != o1)

var gVis: array[MAX_BLOCKS, uint8]
var gPost: array[MAX_BLOCKS, int16]
var gPostLen: int16

proc dfsRpo(fn: SsaFunc, bb: int16) =
  if gVis[bb] != 0: return
  gVis[bb] = 1
  for i in 0..<int(fn.blocks[bb].numSuccs):
    dfsRpo(fn, fn.blocks[bb].succs[i])
  gPost[gPostLen] = bb
  gPostLen += 1

proc computeRpo*(fn: var SsaFunc) =
  for i in 0..<MAX_BLOCKS:
    gVis[i] = 0
  gPostLen = 0
  dfsRpo(fn, 0)
  fn.rpoLen = gPostLen
  for i in 0..<int(gPostLen):
    fn.rpo[i] = gPost[int(gPostLen) - 1 - i]

proc loopWeight(depth: uint8): uint32 =
  var w = 10'u32
  for i in 0..<int(depth):
    w *= 8'u32
  return w

proc computeLiveness*(fn: var SsaFunc, lv: var LivenessInfo) =
  computeRpo(fn)
  lv.numRanges = 0
  lv.numUses = 0
  lv.numClobbers = 0

  for b in 0..<int(fn.numBlocks):
    bsClear(lv.liveIn[b])
    bsClear(lv.liveOut[b])
    lv.blockStartPt[b] = int32(fn.blocks[b].instStart) * 3
    lv.blockEndPt[b] = int32(fn.blocks[b].instEnd) * 3

  # Iterative backward dataflow over CFG
  var changed = true
  var iters = 0
  while changed and iters < 64:
    changed = false
    iters += 1
    for r in countdown(int(fn.rpoLen) - 1, 0):
      let bb = fn.rpo[r]
      var outSet: BitSet
      bsClear(outSet)

      # LiveOut[bb] = union over succs (LiveIn[succ] \ params[succ])
      # plus branch args used on outgoing edges
      let blk = fn.blocks[bb]
      for sIdx in 0..<int(blk.numSuccs):
        let succ = blk.succs[sIdx]
        var sIn = lv.liveIn[succ]
        for p in 0..<int(fn.blocks[succ].numParams):
          bsUnset(sIn, fn.blocks[succ].params[p])
        discard bsOr(outSet, sIn)

      if blk.instEnd > blk.instStart:
        let termIdx = blk.instEnd - 1
        let term = fn.insts[termIdx]
        if term.op == opJump:
          for a in 0..<int(term.numBranchArgs0):
            bsSet(outSet, term.branchArgs0[a])
        elif term.op == opBranch:
          for a in 0..<int(term.numBranchArgs0):
            bsSet(outSet, term.branchArgs0[a])
          for a in 0..<int(term.numBranchArgs1):
            bsSet(outSet, term.branchArgs1[a])

      discard bsOr(lv.liveOut[bb], outSet)

      var inSet = lv.liveOut[bb]
      for iIdx in countdown(int(blk.instEnd) - 1, int(blk.instStart)):
        let ins = fn.insts[iIdx]
        if ins.hasDef:
          bsUnset(inSet, ins.defVreg)
        for u in 0..<int(ins.numUses):
          bsSet(inSet, ins.uses[u])
      if bsOr(lv.liveIn[bb], inSet):
        changed = true

  # Build per-VReg single contiguous span [minPt, maxPt) across RPO blocks for soundness,
  # plus per-block spans merged into LiveRanges, and record exact UsePos & clobber points.
  var vMinPt: array[MAX_VREGS, int32]
  var vMaxPt: array[MAX_VREGS, int32]
  var vWeight: array[MAX_VREGS, uint32]
  var vFixed: array[MAX_VREGS, int8]
  var vHasFixed: array[MAX_VREGS, bool]

  for v in 0..<int(fn.numVregs):
    vMinPt[v] = 0x3FFFFFFF
    vMaxPt[v] = -1
    vWeight[v] = 0
    vFixed[v] = -1
    vHasFixed[v] = false

  for b in 0..<int(fn.numBlocks):
    let blk = fn.blocks[b]
    let w = loopWeight(blk.loopDepth)
    let bStart = lv.blockStartPt[b]
    let bEnd = lv.blockEndPt[b]

    for p in 0..<int(blk.numParams):
      let pv = blk.params[p]
      if bStart < vMinPt[pv]: vMinPt[pv] = bStart
      if bStart + 1 > vMaxPt[pv]: vMaxPt[pv] = bStart + 1
      vWeight[pv] += w

    for v in 0..<int(fn.numVregs):
      if bsTest(lv.liveIn[b], int16(v)):
        if bStart < vMinPt[v]: vMinPt[v] = bStart
      if bsTest(lv.liveOut[b], int16(v)):
        if bEnd > vMaxPt[v]: vMaxPt[v] = bEnd

    for iIdx in int(blk.instStart)..<int(blk.instEnd):
      let ins = fn.insts[iIdx]
      let earlyPt = int32(iIdx) * 3
      let clobPt = earlyPt + 1
      let latePt = earlyPt + 2

      if ins.op == opCallClobber and lv.numClobbers < 64:
        lv.clobberPts[lv.numClobbers] = clobPt
        lv.numClobbers += 1

      if ins.hasDef:
        let dv = ins.defVreg
        if latePt < vMinPt[dv]: vMinPt[dv] = latePt
        if latePt + 1 > vMaxPt[dv]: vMaxPt[dv] = latePt + 1
        vWeight[dv] += w
        if ins.defConstraint.kind == ckFixedReg:
          vHasFixed[dv] = true
          vFixed[dv] = ins.defConstraint.fixedReg
        if lv.numUses < MAX_USES:
          lv.uses[lv.numUses] = UsePos(pt: latePt, vreg: dv, constraint: ins.defConstraint, weight: w)
          lv.numUses += 1

      for u in 0..<int(ins.numUses):
        let uv = ins.uses[u]
        if earlyPt < vMinPt[uv]: vMinPt[uv] = earlyPt
        if earlyPt + 1 > vMaxPt[uv]: vMaxPt[uv] = earlyPt + 1
        vWeight[uv] += w
        if ins.useConstraints[u].kind == ckFixedReg and not vHasFixed[uv]:
          vHasFixed[uv] = true
          vFixed[uv] = ins.useConstraints[u].fixedReg
        if lv.numUses < MAX_USES:
          lv.uses[lv.numUses] = UsePos(pt: earlyPt, vreg: uv, constraint: ins.useConstraints[u], weight: w)
          lv.numUses += 1

      # Branch arguments are read at earlyPt of terminator
      if ins.op == opJump or ins.op == opBranch:
        for a in 0..<int(ins.numBranchArgs0):
          let av = ins.branchArgs0[a]
          if earlyPt + 1 > vMaxPt[av]: vMaxPt[av] = earlyPt + 1
          vWeight[av] += w
        for a in 0..<int(ins.numBranchArgs1):
          let av = ins.branchArgs1[a]
          if earlyPt + 1 > vMaxPt[av]: vMaxPt[av] = earlyPt + 1
          vWeight[av] += w

  # Materialize one initial LiveRange per VReg
  for v in 0..<int(fn.numVregs):
    if vMaxPt[v] > vMinPt[v] and lv.numRanges < MAX_RANGES:
      let rIdx = lv.numRanges
      lv.ranges[rIdx] = LiveRange(
        vreg: int16(v),
        startPt: vMinPt[v],
        endPt: vMaxPt[v],
        bundleId: -1,
        weight: vWeight[v],
        fixedPref: vFixed[v],
        hasFixed: vHasFixed[v],
        useStart: 0,
        useCount: 0
      )
      lv.numRanges += 1
