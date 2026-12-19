import std/algorithm

proc simd_board_summary(clues: ptr int8, flags: ptr uint8, n: cint,
                        outRev, outFlg, outUnk: ptr cint) {.importc.}
proc simd_poly_mul_add(dst: ptr float64, src: ptr float64, len: cint, mult: float64) {.importc.}

type
  Constraint* = object
    vars*: seq[int32]   # sorted cell indices
    mines*: int32

  BoardState* = object
    w*, h*, totalMines*: int
    clues*: seq[int8]   # -1 = unrevealed, 0..8 = revealed clue
    flags*: seq[uint8]  # 1 = known/flagged mine
    safe*: seq[uint8]   # 1 = known safe (not yet revealed)

  ProbResult* = object
    probs*: seq[float64]          # per-cell mine probability (-1.0 if already revealed)
    interiorProb*: float64
    numComponents*: int
    frontierCount*: int
    interiorCount*: int
    detSafeCount*: int
    detMineCount*: int
    validConfigs*: float64
    probSumErr*: float64
    usedGlobalCount*: bool

proc initBoard*(w, h, totalMines: int): BoardState =
  let n = w * h
  result = BoardState(
    w: w,
    h: h,
    totalMines: totalMines,
    clues: newSeq[int8](n),
    flags: newSeq[uint8](n),
    safe: newSeq[uint8](n)
  )
  for i in 0 ..< n:
    result.clues[i] = -1'i8

proc neighbors*(b: BoardState, idx: int): seq[int32] =
  let x = idx mod b.w
  let y = idx div b.w
  result = newSeqOfCap[int32](8)
  for dy in -1 .. 1:
    let ny = y + dy
    if ny < 0 or ny >= b.h: continue
    for dx in -1 .. 1:
      if dx == 0 and dy == 0: continue
      let nx = x + dx
      if nx < 0 or nx >= b.w: continue
      result.add(int32(ny * b.w + nx))

proc isSubset(a, b: seq[int32]): bool =
  if a.len >= b.len or a.len == 0:
    return false
  var i = 0
  var j = 0
  while i < a.len and j < b.len:
    if a[i] == b[j]:
      i += 1
      j += 1
    elif a[i] > b[j]:
      j += 1
    else:
      return false
  i == a.len

proc subtractVars(b, a: seq[int32]): seq[int32] =
  result = newSeqOfCap[int32](b.len - a.len)
  var i = 0
  var j = 0
  while i < b.len:
    if j < a.len and b[i] == a[j]:
      i += 1
      j += 1
    else:
      result.add(b[i])
      i += 1

proc combFloat(n, k: int): float64 =
  if k < 0 or k > n:
    return 0.0
  var kk = k
  if kk > n - kk:
    kk = n - kk
  result = 1.0
  for i in 1 .. kk:
    result = result * float64(n - kk + i) / float64(i)

proc solveMinesweeperProb*(b: var BoardState): ProbResult =
  let n = b.w * b.h
  var detSafe = 0
  var detMine = 0

  # 1. Iterative local + subset-difference constraint propagation
  var cons: seq[Constraint]
  for i in 0 ..< n:
    if b.clues[i] <= 0'i8:
      continue
    var rem = int32(b.clues[i])
    var vars: seq[int32]
    for nb in neighbors(b, i):
      if b.flags[nb] != 0'u8:
        rem -= 1
      elif b.clues[nb] < 0'i8 and b.safe[nb] == 0'u8:
        vars.add(nb)
    if vars.len > 0:
      sort(vars)
      cons.add(Constraint(vars: vars, mines: rem))

  var changed = true
  while changed:
    changed = false
    # Strip already-resolved vars & apply trivial rules
    for ci in 0 ..< cons.len:
      if cons[ci].vars.len == 0: continue
      var nextVars: seq[int32]
      var rem = cons[ci].mines
      for v in cons[ci].vars:
        if b.flags[v] != 0'u8:
          rem -= 1
        elif b.safe[v] == 0'u8 and b.clues[v] < 0'i8:
          nextVars.add(v)
      if nextVars.len != cons[ci].vars.len or rem != cons[ci].mines:
        cons[ci].vars = nextVars
        cons[ci].mines = rem
        changed = true
      if cons[ci].vars.len == 0: continue
      if cons[ci].mines <= 0:
        for v in cons[ci].vars:
          if b.safe[v] == 0'u8:
            b.safe[v] = 1'u8
            detSafe += 1
            changed = true
        cons[ci].vars.setLen(0)
      elif cons[ci].mines >= int32(cons[ci].vars.len):
        for v in cons[ci].vars:
          if b.flags[v] == 0'u8:
            b.flags[v] = 1'u8
            detMine += 1
            changed = true
        cons[ci].vars.setLen(0)

    if changed:
      continue

    # Deduplicate identical constraints and run pairwise subset subtraction in-place
    if cons.len > 1:
      for i in 0 ..< cons.len:
        if cons[i].vars.len == 0: continue
        for j in 0 ..< cons.len:
          if i == j or cons[j].vars.len == 0: continue
          if cons[i].vars == cons[j].vars:
            cons[j].vars.setLen(0)
          elif isSubset(cons[i].vars, cons[j].vars):
            let diffVars = subtractVars(cons[j].vars, cons[i].vars)
            let diffMines = cons[j].mines - cons[i].mines
            cons[j].vars = diffVars
            cons[j].mines = diffMines
            changed = true
            if diffMines <= 0:
              for v in diffVars:
                if b.safe[v] == 0'u8:
                  b.safe[v] = 1'u8
                  detSafe += 1
              cons[j].vars.setLen(0)
            elif diffMines >= int32(diffVars.len):
              for v in diffVars:
                if b.flags[v] == 0'u8:
                  b.flags[v] = 1'u8
                  detMine += 1
              cons[j].vars.setLen(0)

  # Rebuild clean active constraints after fixpoint
  var activeCons: seq[Constraint]
  for c in cons:
    if c.vars.len > 0:
      var dup = false
      for prev in activeCons:
        if prev.vars == c.vars:
          dup = true
          break
      if not dup:
        activeCons.add(c)

  # Identify frontier variables and unconstrained interior count
  var varToLocal = newSeq[int32](n)
  for i in 0 ..< n: varToLocal[i] = -1'i32
  var frontierVars: seq[int32]
  for c in activeCons:
    for v in c.vars:
      if varToLocal[v] < 0:
        varToLocal[v] = int32(frontierVars.len)
        frontierVars.add(v)

  var revCnt, flgCnt, unkCnt: cint
  simd_board_summary(addr b.clues[0], addr b.flags[0], cint(n),
                     addr revCnt, addr flgCnt, addr unkCnt)

  var knownSafeUnrev = 0
  for i in 0 ..< n:
    if b.clues[i] < 0'i8 and b.flags[i] == 0'u8 and b.safe[i] != 0'u8:
      knownSafeUnrev += 1

  let remTotalMines = b.totalMines - int(flgCnt)
  let interiorCount = int(unkCnt) - knownSafeUnrev - frontierVars.len

  # 2. Decompose frontier into connected components via BFS
  let numVars = frontierVars.len
  let numCons = activeCons.len
  var varCons = newSeq[seq[int32]](numVars)
  for ci, c in activeCons:
    for v in c.vars:
      varCons[varToLocal[v]].add(int32(ci))

  var varComp = newSeq[int32](numVars)
  for i in 0 ..< numVars: varComp[i] = -1'i32
  var compVarsList: seq[seq[int32]]
  var compConsList: seq[seq[int32]]
  var conVisited = newSeq[bool](numCons)

  for startV in 0 ..< numVars:
    if varComp[startV] >= 0: continue
    let cid = int32(compVarsList.len)
    var cVars: seq[int32]
    var cCons: seq[int32]
    var q: seq[int32]
    varComp[startV] = cid
    q.add(int32(startV))
    var qh = 0
    while qh < q.len:
      let lv = q[qh]
      qh += 1
      cVars.add(lv)
      for ci in varCons[lv]:
        if not conVisited[ci]:
          conVisited[ci] = true
          cCons.add(ci)
          for gv in activeCons[ci].vars:
            let nlv = varToLocal[gv]
            if varComp[nlv] < 0:
              varComp[nlv] = cid
              q.add(nlv)
    compVarsList.add(cVars)
    compConsList.add(cCons)

  # 3. Exact backtracking tally per component, binned by mine count k
  type CompTally = object
    vars: seq[int32]        # global cell indices
    ways: seq[float64]      # ways[k] = valid configs with k mines
    mineWays: seq[seq[float64]] # mineWays[localIdx][k]
    maxK: int

  var tallies = newSeq[CompTally](compVarsList.len)
  var exactOk = true

  for cid in 0 ..< compVarsList.len:
    var cVars = compVarsList[cid]
    let cCons = compConsList[cid]
    let m = cVars.len
    if m > 20:
      # Safety guard for unexpectedly huge coupled component
      exactOk = false
      break

    # Order variables by highest constraint degree for tight pruning
    cVars.sort(proc(a, b: int32): int =
      cmp(varCons[b].len, varCons[a].len))

    var localOfGlobal = newSeq[int32](n)
    for i in 0 ..< n: localOfGlobal[i] = -1'i32
    for i, lv in cVars:
      localOfGlobal[frontierVars[lv]] = int32(i)

    let nc = cCons.len
    var cReq = newSeq[int32](nc)
    var cRem = newSeq[int32](nc)
    var cCur = newSeq[int32](nc)
    var vAdj = newSeq[seq[int32]](m)

    for ciIdx, gci in cCons:
      cReq[ciIdx] = activeCons[gci].mines
      cRem[ciIdx] = int32(activeCons[gci].vars.len)
      for gv in activeCons[gci].vars:
        let idxInComp = localOfGlobal[gv]
        vAdj[idxInComp].add(int32(ciIdx))

    var ways = newSeq[float64](m + 1)
    var mineWays = newSeq[seq[float64]](m)
    for i in 0 ..< m: mineWays[i] = newSeq[float64](m + 1)
    var assign = newSeq[uint8](m)

    proc backtrack(pos, minesUsed: int) =
      if minesUsed > remTotalMines:
        return
      if pos == m:
        ways[minesUsed] += 1.0
        for i in 0 ..< m:
          if assign[i] != 0'u8:
            mineWays[i][minesUsed] += 1.0
        return

      for ci in vAdj[pos]:
        cRem[ci] -= 1

      # Try mine = 0, then mine = 1
      for val in 0 .. 1:
        var feasible = true
        for ci in vAdj[pos]:
          let nextCur = cCur[ci] + int32(val)
          if nextCur > cReq[ci] or nextCur + cRem[ci] < cReq[ci]:
            feasible = false
            break
        if feasible:
          for ci in vAdj[pos]:
            cCur[ci] += int32(val)
          assign[pos] = uint8(val)
          backtrack(pos + 1, minesUsed + val)
          for ci in vAdj[pos]:
            cCur[ci] -= int32(val)

      for ci in vAdj[pos]:
        cRem[ci] += 1

    backtrack(0, 0)

    var globalVars = newSeq[int32](m)
    for i in 0 ..< m:
      globalVars[i] = frontierVars[cVars[i]]
    tallies[cid] = CompTally(vars: globalVars, ways: ways, mineWays: mineWays, maxK: m)

  # 4. Global mine-count polynomial convolution across all components + C(U, rem - k)
  var probs = newSeq[float64](n)
  for i in 0 ..< n:
    if b.clues[i] >= 0'i8:
      probs[i] = -1.0
    elif b.flags[i] != 0'u8:
      probs[i] = 1.0
    elif b.safe[i] != 0'u8:
      probs[i] = 0.0
    else:
      probs[i] = 0.0

  var interiorProb = 0.0
  var totalWeight = 0.0
  var probSumErr = 0.0

  if exactOk:
    let maxDeg = min(remTotalMines, frontierVars.len)
    var poly = newSeq[float64](maxDeg + 1)
    poly[0] = 1.0
    var curDeg = 0

    for cid in 0 ..< tallies.len:
      let t = tallies[cid]
      let nextDeg = min(maxDeg, curDeg + t.maxK)
      var nextPoly = newSeq[float64](nextDeg + 1)
      for kc in 0 .. t.maxK:
        let w = t.ways[kc]
        if w == 0.0: continue
        let avail = min(curDeg, nextDeg - kc)
        if avail >= 0:
          simd_poly_mul_add(addr nextPoly[kc], addr poly[0], cint(avail + 1), w)
      poly = nextPoly
      curDeg = nextDeg

    var interiorMineWeight = 0.0
    for k in 0 .. curDeg:
      let pk = poly[k]
      if pk == 0.0: continue
      let remU = remTotalMines - k
      if remU >= 0 and remU <= interiorCount:
        let cw = combFloat(interiorCount, remU)
        totalWeight += pk * cw
        if interiorCount > 0:
          interiorMineWeight += pk * cw * (float64(remU) / float64(interiorCount))

    if interiorCount > 0 and totalWeight > 0.0:
      interiorProb = interiorMineWeight / totalWeight

    for i in 0 ..< n:
      if b.clues[i] < 0'i8 and b.flags[i] == 0'u8 and b.safe[i] == 0'u8 and varToLocal[i] < 0:
        probs[i] = interiorProb

    # Marginalize each component by convolving all OTHER components
    for cid in 0 ..< tallies.len:
      var other = newSeq[float64](maxDeg + 1)
      other[0] = 1.0
      var otherDeg = 0
      for o in 0 ..< tallies.len:
        if o == cid: continue
        let t = tallies[o]
        let nextDeg = min(maxDeg, otherDeg + t.maxK)
        var nextOther = newSeq[float64](nextDeg + 1)
        for kc in 0 .. t.maxK:
          let w = t.ways[kc]
          if w == 0.0: continue
          let avail = min(otherDeg, nextDeg - kc)
          if avail >= 0:
            simd_poly_mul_add(addr nextOther[kc], addr other[0], cint(avail + 1), w)
        other = nextOther
        otherDeg = nextDeg

      let tc = tallies[cid]
      for li, gv in tc.vars:
        var mWeight = 0.0
        for kc in 0 .. tc.maxK:
          let mw = tc.mineWays[li][kc]
          if mw == 0.0: continue
          for ko in 0 .. otherDeg:
            let ow = other[ko]
            if ow == 0.0: continue
            let remU = remTotalMines - kc - ko
            if remU >= 0 and remU <= interiorCount:
              mWeight += mw * ow * combFloat(interiorCount, remU)
        if totalWeight > 0.0:
          probs[gv] = mWeight / totalWeight

    # Verify sum of probabilities equals remTotalMines
    var sumUnrev = 0.0
    for i in 0 ..< n:
      if b.clues[i] < 0'i8 and b.flags[i] == 0'u8:
        sumUnrev += probs[i]
    probSumErr = abs(sumUnrev - float64(remTotalMines))
  else:
    # Fallback local clue-density estimate if a frontier component exceeded exact DP budget
    let baseP = if unkCnt > 0: float64(remTotalMines) / float64(unkCnt) else: 0.5
    for i in 0 ..< n:
      if b.clues[i] < 0'i8 and b.flags[i] == 0'u8 and b.safe[i] == 0'u8:
        probs[i] = baseP
    for c in activeCons:
      let p = float64(c.mines) / float64(c.vars.len)
      for gv in c.vars:
        if p > probs[gv]:
          probs[gv] = p

  ProbResult(
    probs: probs,
    interiorProb: interiorProb,
    numComponents: compVarsList.len,
    frontierCount: frontierVars.len,
    interiorCount: interiorCount,
    detSafeCount: detSafe,
    detMineCount: detMine,
    validConfigs: totalWeight,
    probSumErr: probSumErr,
    usedGlobalCount: exactOk
  )
