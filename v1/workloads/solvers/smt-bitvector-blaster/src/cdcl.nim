{.push checks: off.}

type
  SatResult* = object
    sat*: bool
    model*: seq[bool] # 1-indexed
    conflicts*: uint64
    decisions*: uint64
    propagations*: uint64
    learned*: uint64

  Clause = object
    lits: seq[int32]
    learned: bool

  CdclSolver = object
    numVars: int32
    clauses: seq[Clause]
    watches: seq[seq[int32]] # indexed by litIdx = (v shl 1) or sign
    assign: seq[int8]        # 0 = unassigned, 1 = true, -1 = false
    level: seq[int32]
    reason: seq[int32]       # clause index or -1
    trail: seq[int32]        # signed lits
    trailLim: seq[int32]
    qhead: int32
    phase: seq[int8]
    activity: seq[float64]
    varInc: float64
    seen: seq[bool]
    conflicts: uint64
    decisions: uint64
    propagations: uint64
    learnedCount: uint64

proc litIdx(lit: int32): int {.inline.} =
  if lit > 0: int((lit shl 1))
  else: int(((-lit) shl 1) or 1)

proc litValue(s: CdclSolver, lit: int32): int8 {.inline.} =
  let v = if lit > 0: lit else: -lit
  let a = s.assign[v]
  if a == 0: 0'i8
  elif lit > 0: a
  else: -a

proc enqueue(s: var CdclSolver, lit: int32, rsn: int32): bool =
  let val = s.litValue(lit)
  if val != 0:
    return val > 0
  let v = if lit > 0: lit else: -lit
  s.assign[v] = if lit > 0: 1'i8 else: -1'i8
  s.level[v] = int32(s.trailLim.len)
  s.reason[v] = rsn
  s.phase[v] = s.assign[v]
  s.trail.add(lit)
  true

proc bumpVar(s: var CdclSolver, v: int32) =
  s.activity[v] += s.varInc
  if s.activity[v] > 1e100:
    for i in 1 .. int(s.numVars):
      s.activity[i] *= 1e-100
    s.varInc *= 1e-100

proc decayVars(s: var CdclSolver) {.inline.} =
  s.varInc *= (1.0 / 0.95)

proc propagate(s: var CdclSolver): int32 =
  while int(s.qhead) < s.trail.len:
    let p = s.trail[s.qhead]
    s.qhead += 1
    s.propagations += 1
    let falseLit = -p
    let wIdx = litIdx(falseLit)
    var i = 0
    while i < s.watches[wIdx].len:
      let cIdx = s.watches[wIdx][i]
      if s.clauses[cIdx].lits.len == 1:
        i += 1
        continue
      if s.clauses[cIdx].lits[0] == falseLit:
        s.clauses[cIdx].lits[0] = s.clauses[cIdx].lits[1]
        s.clauses[cIdx].lits[1] = falseLit
      let first = s.clauses[cIdx].lits[0]
      if s.litValue(first) > 0:
        i += 1
        continue
      var foundNew = false
      for k in 2 ..< s.clauses[cIdx].lits.len:
        let lk = s.clauses[cIdx].lits[k]
        if s.litValue(lk) >= 0:
          s.clauses[cIdx].lits[1] = lk
          s.clauses[cIdx].lits[k] = falseLit
          s.watches[litIdx(lk)].add(cIdx)
          s.watches[wIdx][i] = s.watches[wIdx][^1]
          discard s.watches[wIdx].pop()
          foundNew = true
          break
      if foundNew:
        continue
      # Unit or conflict
      if not s.enqueue(first, cIdx):
        return cIdx
      i += 1
  -1'i32

proc backtrack(s: var CdclSolver, targetLevel: int32) =
  while int32(s.trailLim.len) > targetLevel:
    let lim = s.trailLim.pop()
    while s.trail.len > int(lim):
      let lit = s.trail.pop()
      let v = if lit > 0: lit else: -lit
      s.assign[v] = 0
      s.reason[v] = -1
  s.qhead = int32(s.trail.len)

proc analyze(s: var CdclSolver, conflIn: int32, outClause: var seq[int32], outLevel: var int32) =
  outClause.setLen(0)
  outClause.add(0) # placeholder for asserting lit
  var pathC = 0
  var p: int32 = 0
  var idx = s.trail.len - 1
  var confl = conflIn
  let curLevel = int32(s.trailLim.len)

  while true:
    let lits = s.clauses[confl].lits
    let startJ = if p == 0: 0 else: 1
    for j in startJ ..< lits.len:
      let q = lits[j]
      let qv = if q > 0: q else: -q
      if not s.seen[qv] and s.level[qv] > 0:
        s.seen[qv] = true
        s.bumpVar(qv)
        if s.level[qv] == curLevel:
          pathC += 1
        else:
          outClause.add(q)

    while idx >= 0:
      let cand = s.trail[idx]
      idx -= 1
      let cv = if cand > 0: cand else: -cand
      if s.seen[cv]:
        p = cand
        break
    let pv = if p > 0: p else: -p
    s.seen[pv] = false
    pathC -= 1
    if pathC <= 0:
      break
    confl = s.reason[pv]

  outClause[0] = -p
  for i in 1 ..< outClause.len:
    let l = outClause[i]
    let v = if l > 0: l else: -l
    s.seen[v] = false

  outLevel = 0
  var maxPos = 1
  for i in 1 ..< outClause.len:
    let l = outClause[i]
    let v = if l > 0: l else: -l
    if s.level[v] > outLevel:
      outLevel = s.level[v]
      maxPos = i
  if outClause.len > 1 and maxPos != 1:
    swap(outClause[1], outClause[maxPos])

proc pickBranchLit(s: CdclSolver): int32 =
  var bestV: int32 = 0
  var bestAct = -1.0
  for v in 1 .. int(s.numVars):
    if s.assign[v] == 0 and s.activity[v] > bestAct:
      bestAct = s.activity[v]
      bestV = int32(v)
  if bestV == 0:
    return 0
  if s.phase[bestV] >= 0: bestV else: -bestV

proc luby(y: uint64): uint64 =
  var size = 1'u64
  var seqIdx = 0'u64
  while size < y + 1:
    seqIdx += 1
    size = 2 * size + 1
  var yy = y
  while size - 1 != yy:
    size = (size - 1) shr 1
    seqIdx -= 1
    yy = yy mod size
  1'u64 shl seqIdx

proc solveCnf*(numVars: int32, inClauses: seq[seq[int32]]): SatResult =
  var s: CdclSolver
  s.numVars = numVars
  s.watches = newSeq[seq[int32]](int(numVars + 1) * 2)
  s.assign = newSeq[int8](numVars + 1)
  s.level = newSeq[int32](numVars + 1)
  s.reason = newSeq[int32](numVars + 1)
  s.phase = newSeq[int8](numVars + 1)
  s.activity = newSeq[float64](numVars + 1)
  s.seen = newSeq[bool](numVars + 1)
  s.varInc = 1.0
  for v in 1 .. int(numVars):
    s.reason[v] = -1
    s.phase[v] = -1
    s.activity[v] = 0.0

  for raw in inClauses:
    if raw.len == 0:
      return SatResult(sat: false)
    if raw.len == 1:
      if not s.enqueue(raw[0], -1):
        return SatResult(sat: false)
      continue
    let cIdx = int32(s.clauses.len)
    s.clauses.add(Clause(lits: raw, learned: false))
    s.watches[litIdx(raw[0])].add(cIdx)
    s.watches[litIdx(raw[1])].add(cIdx)

  var restartIdx = 0'u64
  var conflBudget = 64'u64 * luby(restartIdx)
  var conflSinceRestart = 0'u64
  var learnedClause: seq[int32] = @[]

  while true:
    let confl = s.propagate()
    if confl >= 0:
      s.conflicts += 1
      conflSinceRestart += 1
      if s.trailLim.len == 0:
        return SatResult(
          sat: false,
          conflicts: s.conflicts,
          decisions: s.decisions,
          propagations: s.propagations,
          learned: s.learnedCount,
        )
      var btLevel: int32 = 0
      s.analyze(confl, learnedClause, btLevel)
      s.backtrack(btLevel)
      if learnedClause.len == 1:
        discard s.enqueue(learnedClause[0], -1)
      else:
        let cIdx = int32(s.clauses.len)
        s.clauses.add(Clause(lits: learnedClause, learned: true))
        s.watches[litIdx(learnedClause[0])].add(cIdx)
        s.watches[litIdx(learnedClause[1])].add(cIdx)
        discard s.enqueue(learnedClause[0], cIdx)
        s.learnedCount += 1
      s.decayVars()
    else:
      if conflSinceRestart >= conflBudget:
        s.backtrack(0)
        conflSinceRestart = 0
        restartIdx += 1
        conflBudget = 64'u64 * luby(restartIdx)
        continue
      let nextLit = s.pickBranchLit()
      if nextLit == 0:
        var model = newSeq[bool](numVars + 1)
        for v in 1 .. int(numVars):
          model[v] = s.assign[v] > 0
        return SatResult(
          sat: true,
          model: model,
          conflicts: s.conflicts,
          decisions: s.decisions,
          propagations: s.propagations,
          learned: s.learnedCount,
        )
      s.decisions += 1
      s.trailLim.add(int32(s.trail.len))
      discard s.enqueue(nextLit, -1)

{.pop.}
