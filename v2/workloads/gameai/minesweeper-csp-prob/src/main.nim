import csp_solver

proc glorp_heap_reset() {.importc.}

proc fnv1a64(h, v: uint64): uint64 {.inline.} =
  var x = h
  var w = v
  for _ in 0 ..< 8:
    x = (x xor (w and 0xFF'u64)) * 1099511628211'u64
    w = w shr 8
  x

proc quantF64(x, scale: float64): uint64 {.inline.} =
  let s = x * scale
  let r = if s >= 0.0: int64(s + 0.5) else: int64(s - 0.5)
  cast[uint64](r)

proc nextU64(rng: var uint64): uint64 {.inline.} =
  rng += 0x9E3779B97F4A7C15'u64
  var z = rng
  z = (z xor (z shr 30)) * 0xBF58476D1CE4E5B9'u64
  z = (z xor (z shr 27)) * 0x94D049BB133111EB'u64
  z xor (z shr 31)

proc makeTruthBoard(w, h, numMines: int, safeX, safeY: int, seed: uint64): seq[uint8] =
  var rng = seed
  let n = w * h
  result = newSeq[uint8](n)
  var candidates = newSeqOfCap[int32](n)
  for y in 0 ..< h:
    for x in 0 ..< w:
      if abs(x - safeX) <= 1 and abs(y - safeY) <= 1:
        continue
      candidates.add(int32(y * w + x))
  for i in countdown(candidates.len - 1, 1):
    let j = int(nextU64(rng) mod uint64(i + 1))
    swap(candidates[i], candidates[j])
  for i in 0 ..< numMines:
    result[candidates[i]] = 1'u8

proc revealFlood(b: var BoardState, truth: seq[uint8], startIdx: int): bool =
  if truth[startIdx] != 0'u8:
    return false
  var inQ = newSeq[uint8](b.w * b.h)
  var q = @[int32(startIdx)]
  inQ[startIdx] = 1'u8
  var qh = 0
  while qh < q.len:
    let cur = int(q[qh])
    qh += 1
    if b.clues[cur] >= 0'i8: continue
    var cnt = 0'i8
    let nbs = neighbors(b, cur)
    for nb in nbs:
      if truth[nb] != 0'u8:
        cnt += 1'i8
    b.clues[cur] = cnt
    b.safe[cur] = 0'u8
    if cnt == 0'i8:
      for nb in nbs:
        if b.clues[nb] < 0'i8 and b.flags[nb] == 0'u8 and inQ[nb] == 0'u8:
          inQ[nb] = 1'u8
          q.add(nb)
  true

proc benchmark*(): uint64 {.exportc.} =
  glorp_heap_reset()
  var h = 14695981039346656037'u64

  # 1. Classic 1-2-1 coupled pattern (row 0 unrevealed, row 1 clues [1, 2, 1])
  var b121 = initBoard(3, 2, 2)
  b121.clues[3] = 1; b121.clues[4] = 2; b121.clues[5] = 1
  let r121 = solveMinesweeperProb(b121)
  if abs(r121.probs[0] - 1.0) > 1e-9 or abs(r121.probs[1]) > 1e-9 or abs(r121.probs[2] - 1.0) > 1e-9:
    return 0xDEAD0001'u64

  # 2. Classic 1-2-2-1 coupled pattern (row 0 unrevealed, row 1 clues [1, 2, 2, 1])
  var b1221 = initBoard(4, 2, 2)
  b1221.clues[4] = 1; b1221.clues[5] = 2; b1221.clues[6] = 2; b1221.clues[7] = 1
  let r1221 = solveMinesweeperProb(b1221)
  if abs(r1221.probs[0]) > 1e-9 or abs(r1221.probs[1] - 1.0) > 1e-9 or
     abs(r1221.probs[2] - 1.0) > 1e-9 or abs(r1221.probs[3]) > 1e-9:
    return 0xDEAD0002'u64

  # 3. Disconnected 2-component mine-count coupling test (totalMines = 2):
  #    Comp A: 2 unknown tiles with clue=1 (exactly 1 mine)
  #    Comp B: 3 unknown tiles with clue >=1 (1 or 2 mines depending on global budget, here 1)
  #    Interior: 2 unconstrained tiles. Total = 2 -> Comp A=1, Comp B=1, Interior=0!
  var bCoupled = initBoard(7, 2, 2)
  # Comp A: cols 0,1 row 0 unknown; col 0 row 1 = clue 1, col 1 row 1 = clue 0 (wait: make col 2..3 wall)
  bCoupled.clues[7] = 1; bCoupled.clues[8] = 1
  bCoupled.clues[9] = 0; bCoupled.clues[2] = 0; bCoupled.clues[10] = 0
  # Comp B: cols 4,5 row 0 unknown; col 4 row 1 = clue 1, col 5 row 1 = clue 1
  bCoupled.clues[3] = 0
  bCoupled.clues[11] = 1; bCoupled.clues[12] = 1
  # Interior: col 6 row 0 & col 6 row 1 unrevealed, disconnected from clues
  # Wait: col 5 row 1 touches col 6 row 0/1! Put 0 buffer at col 3 and use 9x2 board:
  var bC = initBoard(9, 2, 2)
  # Comp A: (0,0),(1,0) unknown, (0,1)=1, (1,1)=1, (2,0)=0, (2,1)=0
  bC.clues[9] = 1; bC.clues[10] = 1; bC.clues[2] = 0; bC.clues[11] = 0
  # Comp B: (3,0),(4,0) unknown, (3,1)=1, (4,1)=1, (5,0)=0, (5,1)=0
  bC.clues[12] = 1; bC.clues[13] = 1; bC.clues[5] = 0; bC.clues[14] = 0
  # Interior: (6,0),(6,1),(7,0),(7,1),(8,0),(8,1) unknown
  bC.clues[6] = -1; bC.clues[7] = -1; bC.clues[8] = -1
  bC.clues[15] = -1; bC.clues[16] = -1; bC.clues[17] = -1
  let rC = solveMinesweeperProb(bC)
  if not rC.usedGlobalCount or rC.numComponents != 2 or rC.probSumErr > 1e-9:
    return 0xDEAD0003'u64
  if abs(rC.interiorProb) > 1e-9 or abs(rC.probs[0] - 0.5) > 1e-9:
    return 0xDEAD0004'u64

  h = fnv1a64(h, uint64(rC.numComponents))
  h = fnv1a64(h, quantF64(rC.probs[0], 1e6))
  h = fnv1a64(h, quantF64(rC.interiorProb, 1e6))

  # 4. Automated Minesweeper AI playouts across 6 curated 12x12 (22 mines) & 16x16 (36 mines) boards
  let scenarios = [
    (12, 12, 22, 5, 5, 0x1010202030304040'u64),
    (12, 12, 22, 6, 4, 0x2233445566778899'u64),
    (12, 12, 22, 3, 8, 0xCAFEBABE12345678'u64),
    (16, 16, 36, 7, 7, 0xDEADBEEF87654321'u64),
    (16, 16, 36, 8, 6, 0xA1B2C3D4E5F60718'u64),
    (16, 16, 36, 4, 11, 0x9988776655443322'u64)
  ]

  for sIdx, sc in scenarios:
    let (w, ht, mines, sx, sy, seed) = sc
    let truth = makeTruthBoard(w, ht, mines, sx, sy, seed)
    var b = initBoard(w, ht, mines)
    discard revealFlood(b, truth, sy * w + sx)

    var steps = 0
    var hitMine = false
    while steps < w * ht:
      # Check win
      var unrevSafe = 0
      for i in 0 ..< w * ht:
        if b.clues[i] < 0'i8 and truth[i] == 0'u8:
          unrevSafe += 1
      if unrevSafe == 0:
        break

      let res = solveMinesweeperProb(b)
      if res.usedGlobalCount and res.probSumErr > 1e-5:
        return 0xDEAD1000'u64 or uint64(sIdx)

      # Open all guaranteed safe tiles first
      var openedAny = false
      for i in 0 ..< w * ht:
        if b.clues[i] < 0'i8 and (b.safe[i] != 0'u8 or (res.usedGlobalCount and res.probs[i] < 1e-9)):
          if not revealFlood(b, truth, i):
            hitMine = true
            break
          openedAny = true
          steps += 1
      if hitMine:
        break
      if openedAny:
        h = fnv1a64(h, uint64(res.numComponents))
        h = fnv1a64(h, uint64(res.frontierCount))
        continue

      # Otherwise pick minimum-probability unknown tile
      var bestIdx = -1
      var bestP = 2.0
      for i in 0 ..< w * ht:
        if b.clues[i] < 0'i8 and b.flags[i] == 0'u8:
          let p = res.probs[i]
          if p < bestP - 1e-12:
            bestP = p
            bestIdx = i
      if bestIdx < 0:
        break
      h = fnv1a64(h, uint64(bestIdx))
      h = fnv1a64(h, quantF64(bestP, 1e6))
      if not revealFlood(b, truth, bestIdx):
        hitMine = true
        break
      steps += 1

    h = fnv1a64(h, uint64(steps))
    h = fnv1a64(h, if hitMine: 0'u64 else: 1'u64)

  h
