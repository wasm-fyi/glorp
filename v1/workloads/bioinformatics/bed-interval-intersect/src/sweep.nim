## Sorted sweep-line BED merge, intersection, and nucleotide Jaccard engine.

import bed

type
  MergeResult* = object
    intervals*: seq[BedInterval]
    totalBp*: int64

  IntersectStats* = object
    pairOverlaps*: int64
    uniqueAOverlaps*: int64
    overlapBp*: int64
    outIntervals*: seq[BedInterval]

  JaccardStats* = object
    intersectionBp*: int64
    unionBp*: int64
    nIntersections*: int64
    jaccardQ32*: uint64

proc mergeIntervals*(sorted: seq[BedInterval]): MergeResult =
  ## Coalesces overlapping and bookended intervals on sorted BED track.
  result.intervals = @[]
  result.totalBp = 0
  if sorted.len == 0:
    return
  var cur = sorted[0]
  for i in 1 ..< sorted.len:
    let iv = sorted[i]
    if iv.chromId == cur.chromId and iv.startPos <= cur.endPos:
      if iv.endPos > cur.endPos:
        cur.endPos = iv.endPos
      if iv.score > cur.score:
        cur.score = iv.score
    else:
      result.totalBp += int64(cur.endPos - cur.startPos)
      result.intervals.add(cur)
      cur = iv
  result.totalBp += int64(cur.endPos - cur.startPos)
  result.intervals.add(cur)

proc sweepIntersect*(a, b: seq[BedInterval]; emitIntervals: bool): IntersectStats =
  ## Two-pointer sorted sweep-line intersection over chromosomes and start coordinates.
  result.pairOverlaps = 0
  result.uniqueAOverlaps = 0
  result.overlapBp = 0
  result.outIntervals = @[]

  let na = a.len
  let nb = b.len
  var j = 0

  for i in 0 ..< na:
    let ai = a[i]
    # Advance b sweep pointer past intervals strictly before ai
    while j < nb and (b[j].chromId < ai.chromId or
          (b[j].chromId == ai.chromId and b[j].endPos <= ai.startPos)):
      inc j

    var k = j
    var hadOverlap = false
    while k < nb and b[k].chromId == ai.chromId and b[k].startPos < ai.endPos:
      let ovStart = if ai.startPos > b[k].startPos: ai.startPos else: b[k].startPos
      let ovEnd = if ai.endPos < b[k].endPos: ai.endPos else: b[k].endPos
      if ovEnd > ovStart:
        hadOverlap = true
        inc result.pairOverlaps
        result.overlapBp += int64(ovEnd - ovStart)
        if emitIntervals:
          result.outIntervals.add(BedInterval(
            chromId: ai.chromId,
            startPos: ovStart,
            endPos: ovEnd,
            score: ai.score + b[k].score,
            strand: ai.strand
          ))
      inc k
    if hadOverlap:
      inc result.uniqueAOverlaps

proc computeJaccard*(aSorted, bSorted: seq[BedInterval]): JaccardStats =
  ## Computes exact nucleotide Jaccard index (intersection / union) over merged tracks.
  let ma = mergeIntervals(aSorted)
  let mb = mergeIntervals(bSorted)
  let inter = sweepIntersect(ma.intervals, mb.intervals, false)
  let unionBp = ma.totalBp + mb.totalBp - inter.overlapBp
  result.intersectionBp = inter.overlapBp
  result.unionBp = unionBp
  result.nIntersections = inter.pairOverlaps
  if unionBp > 0:
    result.jaccardQ32 = (uint64(inter.overlapBp) shl 32) div uint64(unionBp)
  else:
    result.jaccardQ32 = 0
