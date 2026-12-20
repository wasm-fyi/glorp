{.push checks: off.}

import unicode_words

type
  ActiveNode* = object
    pos*: int32
    line*: int32
    fitness*: int32
    totalWidth*: float64
    totalStretch*: float64
    totalShrink*: float64
    totalDemerits*: float64
    previous*: int32
    prevActive*: int32
    nextActive*: int32

  BreakResult* = object
    positions*: seq[int32]
    ratios*: seq[float64]
    fitnesses*: seq[int32]
    totalDemerits*: float64
    passesUsed*: int32

proc absF64(x: float64): float64 {.inline.} =
  if x < 0.0: -x else: x

proc computeAfterSums(items: seq[KPItem], breakIdx: int,
                      sumW, sumY, sumZ: float64,
                      afterW, afterY, afterZ: var float64) =
  var w = sumW
  var y = sumY
  var z = sumZ
  var j = breakIdx
  # Skip trailing glue and non-mandatory penalties at the start of the new line
  if j < items.len and items[j].kind == ikPenalty:
    inc j
  while j < items.len:
    if items[j].kind == ikGlue:
      w += items[j].width
      y += items[j].stretch
      z += items[j].shrink
      inc j
    elif items[j].kind == ikPenalty and items[j].penalty >= InfinityPenalty:
      inc j
    else:
      break
  afterW = w
  afterY = y
  afterZ = z

proc computeAdjustmentRatio(items: seq[KPItem], active: ActiveNode,
                            breakIdx: int, lineWidth: float64,
                            sumW, sumY, sumZ: float64): float64 =
  var w = sumW - active.totalWidth
  let y = sumY - active.totalStretch
  let z = sumZ - active.totalShrink
  if breakIdx < items.len and items[breakIdx].kind == ikPenalty:
    w += items[breakIdx].width
  if w < lineWidth:
    if y > 1.0e-9:
      (lineWidth - w) / y
    else:
      10000.0
  elif w > lineWidth:
    if z > 1.0e-9:
      (lineWidth - w) / z
    else:
      -10000.0
  else:
    0.0

proc classifyFitness(r: float64): int32 {.inline.} =
  if r < -0.5: 0'i32
  elif r <= 0.5: 1'i32
  elif r <= 1.0: 2'i32
  else: 3'i32

proc runPass(items: seq[KPItem], lineWidths: seq[float64],
             tolerance: float64, flaggedDemerits: float64,
             fitnessDemerits: float64, ok: var bool): BreakResult =
  var nodes: seq[ActiveNode] = @[]
  var sumW = 0.0
  var sumY = 0.0
  var sumZ = 0.0

  # Root sentinel node at position 0 (before first item)
  nodes.add(ActiveNode(
    pos: -1,
    line: 0,
    fitness: 1,
    totalWidth: 0.0,
    totalStretch: 0.0,
    totalShrink: 0.0,
    totalDemerits: 0.0,
    previous: -1,
    prevActive: -1,
    nextActive: -1
  ))
  var activeHead = 0'i32
  var activeTail = 0'i32

  template removeActive(nodeIndex: int32) =
    let idx = nodeIndex
    let p = nodes[idx].prevActive
    let n = nodes[idx].nextActive
    if p >= 0:
      nodes[p].nextActive = n
    else:
      activeHead = n
    if n >= 0:
      nodes[n].prevActive = p
    else:
      activeTail = p
    nodes[idx].prevActive = -1
    nodes[idx].nextActive = -1

  template insertBefore(targetIndex: int32, nodeIndex: int32) =
    let target = targetIndex
    let newIdx = nodeIndex
    if target < 0:
      nodes[newIdx].prevActive = activeTail
      nodes[newIdx].nextActive = -1
      if activeTail >= 0:
        nodes[activeTail].nextActive = newIdx
      else:
        activeHead = newIdx
      activeTail = newIdx
    else:
      let p = nodes[target].prevActive
      nodes[newIdx].prevActive = p
      nodes[newIdx].nextActive = target
      nodes[target].prevActive = newIdx
      if p >= 0:
        nodes[p].nextActive = newIdx
      else:
        activeHead = newIdx

  let nItems = items.len
  for i in 0 ..< nItems:
    let it = items[i]
    let isBreakpoint =
      (it.kind == ikGlue and i > 0 and items[i - 1].kind == ikBox) or
      (it.kind == ikPenalty and it.penalty < InfinityPenalty)

    if isBreakpoint:
      var active = activeHead
      while active >= 0:
        var bestDemerits: array[4, float64]
        var bestPrev: array[4, int32]
        var bestRatio: array[4, float64]
        for c in 0 ..< 4:
          bestDemerits[c] = 1.0e30
          bestPrev[c] = -1
          bestRatio[c] = 0.0
        var minDemerits = 1.0e30
        let curLine = nodes[active].line

        # Process all active nodes belonging to lines <= curLine
        while active >= 0:
          let nextA = nodes[active].nextActive
          let lineIdx = int(nodes[active].line)
          let lw = if lineIdx < lineWidths.len: lineWidths[lineIdx] else: lineWidths[^1]
          let r = computeAdjustmentRatio(items, nodes[active], i, lw, sumW, sumY, sumZ)

          if r < -1.0 or (it.kind == ikPenalty and it.penalty <= NegInfinityPenalty):
            removeActive(active)

          if r >= -1.0 and r <= tolerance:
            let absR = absF64(r)
            let badness = 100.0 * absR * absR * absR
            let pen = if it.kind == ikPenalty: it.penalty else: 0.0
            var dem =
              if pen >= 0.0:
                let t = 1.0 + badness + pen
                t * t
              elif pen > NegInfinityPenalty:
                let t = 1.0 + badness
                t * t - pen * pen
              else:
                let t = 1.0 + badness
                t * t

            if it.kind == ikPenalty and it.flagged and nodes[active].pos >= 0 and
               items[nodes[active].pos].kind == ikPenalty and items[nodes[active].pos].flagged:
              dem += flaggedDemerits

            let fc = classifyFitness(r)
            if abs(fc - nodes[active].fitness) > 1:
              dem += fitnessDemerits

            dem += nodes[active].totalDemerits
            if dem < bestDemerits[fc]:
              bestDemerits[fc] = dem
              bestPrev[fc] = active
              bestRatio[fc] = r
              if dem < minDemerits:
                minDemerits = dem

          active = nextA
          if active >= 0 and nodes[active].line > curLine:
            break

        if minDemerits < 1.0e29:
          var aw, ay, az: float64
          computeAfterSums(items, i, sumW, sumY, sumZ, aw, ay, az)
          for c in 0 ..< 4:
            if bestDemerits[c] <= minDemerits + fitnessDemerits and bestPrev[c] >= 0:
              let newIdx = int32(nodes.len)
              nodes.add(ActiveNode(
                pos: int32(i),
                line: curLine + 1,
                fitness: int32(c),
                totalWidth: aw,
                totalStretch: ay,
                totalShrink: az,
                totalDemerits: bestDemerits[c],
                previous: bestPrev[c],
                prevActive: -1,
                nextActive: -1
              ))
              insertBefore(active, newIdx)

      if activeHead < 0 and i < nItems - 1:
        ok = false
        return BreakResult()

    if it.kind == ikBox:
      sumW += it.width
    elif it.kind == ikGlue:
      sumW += it.width
      sumY += it.stretch
      sumZ += it.shrink

  # Pick best terminal active node
  var bestNode = -1'i32
  var bestTotal = 1.0e30
  var cur = activeHead
  while cur >= 0:
    if nodes[cur].totalDemerits < bestTotal:
      bestTotal = nodes[cur].totalDemerits
      bestNode = cur
    cur = nodes[cur].nextActive

  if bestNode < 0:
    ok = false
    return BreakResult()

  ok = true
  var revPos: seq[int32] = @[]
  var revFit: seq[int32] = @[]
  var walker = bestNode
  while walker > 0:
    revPos.add(nodes[walker].pos)
    revFit.add(nodes[walker].fitness)
    walker = nodes[walker].previous

  var res = BreakResult(
    positions: newSeq[int32](revPos.len),
    ratios: newSeq[float64](revPos.len),
    fitnesses: newSeq[int32](revPos.len),
    totalDemerits: bestTotal,
    passesUsed: 1
  )
  let m = revPos.len
  for k in 0 ..< m:
    res.positions[k] = revPos[m - 1 - k]
    res.fitnesses[k] = revFit[m - 1 - k]
  res

proc solveKnuthPlass*(items: seq[KPItem], lineWidths: seq[float64],
                      initialTolerance: float64 = 1.2,
                      flaggedDemerits: float64 = 3000.0,
                      fitnessDemerits: float64 = 3000.0): BreakResult =
  let tolerances = [initialTolerance, 2.0, 4.5, 12.0, 100.0]
  for passIdx in 0 ..< tolerances.len:
    var ok = false
    var res = runPass(items, lineWidths, tolerances[passIdx], flaggedDemerits, fitnessDemerits, ok)
    if ok:
      res.passesUsed = int32(passIdx + 1)
      # Compute exact per-line adjustment ratios for verification & digest
      var prefixW = newSeq[float64](items.len + 1)
      var prefixY = newSeq[float64](items.len + 1)
      var prefixZ = newSeq[float64](items.len + 1)
      for idx in 0 ..< items.len:
        prefixW[idx + 1] = prefixW[idx]
        prefixY[idx + 1] = prefixY[idx]
        prefixZ[idx + 1] = prefixZ[idx]
        if items[idx].kind == ikBox:
          prefixW[idx + 1] += items[idx].width
        elif items[idx].kind == ikGlue:
          prefixW[idx + 1] += items[idx].width
          prefixY[idx + 1] += items[idx].stretch
          prefixZ[idx + 1] += items[idx].shrink

      var startW = 0.0
      var startY = 0.0
      var startZ = 0.0
      for lineIdx in 0 ..< res.positions.len:
        let bp = int(res.positions[lineIdx])
        let lw = if lineIdx < lineWidths.len: lineWidths[lineIdx] else: lineWidths[^1]
        var w = prefixW[bp] - startW
        let y = prefixY[bp] - startY
        let z = prefixZ[bp] - startZ
        if items[bp].kind == ikPenalty:
          w += items[bp].width
        let r =
          if w < lw:
            if y > 1.0e-9: (lw - w) / y else: 0.0
          elif w > lw:
            if z > 1.0e-9: (lw - w) / z else: 0.0
          else:
            0.0
        res.ratios[lineIdx] = r
        computeAfterSums(items, bp, prefixW[bp], prefixY[bp], prefixZ[bp], startW, startY, startZ)
      return res
  BreakResult()
