import bed
import sweep

proc glorp_heap_reset() {.importc.}

proc fnv64(h, v: uint64): uint64 {.inline.} =
  (h xor v) * 1099511628211'u64

proc verifyKat(): bool =
  let rawA =
    "# BED track A\n" &
    "chr1\t150\t300\ta2\t200\t-\n" &
    "chr2\t50\t100\ta3\t50\t+\n" &
    "chr1\t100\t200\ta1\t100\t+\n"
  let rawB =
    "track name=B\n" &
    "chr2\t80\t120\tb3\t300\t+\n" &
    "chr1\t400\t450\tb2\t100\t-\n" &
    "chr1\t150\t250\tb1\t400\t+\n"

  var trackA = parseBedText(rawA)
  var trackB = parseBedText(rawB)
  if trackA.len != 3 or trackB.len != 3:
    return false
  sortIntervals(trackA)
  sortIntervals(trackB)

  let mA = mergeIntervals(trackA)
  let mB = mergeIntervals(trackB)
  if mA.totalBp != 250 or mB.totalBp != 190:
    return false
  if mA.intervals.len != 2 or mB.intervals.len != 3:
    return false

  let jac = computeJaccard(trackA, trackB)
  # Intersection: chr1:150-250 (100bp) + chr2:80-100 (20bp) = 120bp
  # Union: 250 + 190 - 120 = 320bp -> Jaccard = 120/320 = 3/8 -> Q32 = 3 * 2^29 = 1610612736
  if jac.intersectionBp != 120 or jac.unionBp != 320 or jac.nIntersections != 2:
    return false
  if jac.jaccardQ32 != 1610612736'u64:
    return false

  # Bookended interval merge check: [10,20) + [20,30) -> [10,30)
  let bookText = "chr3\t20\t30\nchr3\t10\t20\n"
  var book = parseBedText(bookText)
  sortIntervals(book)
  let mBook = mergeIntervals(book)
  if mBook.intervals.len != 1 or mBook.intervals[0].startPos != 10 or mBook.intervals[0].endPos != 30:
    return false

  true

proc benchmark(): uint64 {.exportc.} =
  glorp_heap_reset()

  if not verifyKat():
    return 0xDEAD0001'u64

  let bedTextA = generateBedTrack(0x9E3779B97F4A7C15'u64, 1200, 8, 500000, 450)
  let bedTextB = generateBedTrack(0xBF58476D1CE4E5B9'u64, 1400, 8, 500000, 380)
  let bedTextC = generateBedTrack(0x94D049BB133111EB'u64, 900, 8, 500000, 620)

  var trackA = parseBedText(bedTextA)
  var trackB = parseBedText(bedTextB)
  var trackC = parseBedText(bedTextC)

  sortIntervals(trackA)
  sortIntervals(trackB)
  sortIntervals(trackC)

  let interAB = sweepIntersect(trackA, trackB, true)
  let interAC = sweepIntersect(trackA, trackC, true)
  let jacAB = computeJaccard(trackA, trackB)
  let jacBC = computeJaccard(trackB, trackC)
  let jacAC = computeJaccard(trackA, trackC)

  var h = 14695981039346656037'u64
  h = fnv64(h, uint64(interAB.pairOverlaps))
  h = fnv64(h, uint64(interAB.uniqueAOverlaps))
  h = fnv64(h, uint64(interAB.overlapBp))
  h = fnv64(h, uint64(interAC.pairOverlaps))
  h = fnv64(h, uint64(interAC.overlapBp))

  h = fnv64(h, uint64(jacAB.intersectionBp))
  h = fnv64(h, uint64(jacAB.unionBp))
  h = fnv64(h, jacAB.jaccardQ32)
  h = fnv64(h, jacBC.jaccardQ32)
  h = fnv64(h, jacAC.jaccardQ32)

  for iv in interAB.outIntervals:
    h = fnv64(h, uint64(iv.chromId))
    h = fnv64(h, uint64(iv.startPos))
    h = fnv64(h, uint64(iv.endPos))
    h = fnv64(h, uint64(iv.score))

  for iv in interAC.outIntervals:
    h = fnv64(h, uint64(iv.chromId))
    h = fnv64(h, uint64(iv.startPos))
    h = fnv64(h, uint64(iv.endPos))

  result = h
