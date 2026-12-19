## BED3/BED6 interval representation, parser, sorting, and synthetic track generator.

type
  BedInterval* = object
    chromId*: int32
    startPos*: int32
    endPos*: int32
    score*: int32
    strand*: int8

proc intervalCmp*(a, b: BedInterval): int {.inline.} =
  if a.chromId != b.chromId:
    return (if a.chromId < b.chromId: -1 else: 1)
  if a.startPos != b.startPos:
    return (if a.startPos < b.startPos: -1 else: 1)
  if a.endPos != b.endPos:
    return (if a.endPos < b.endPos: -1 else: 1)
  0

proc sortIntervals*(arr: var seq[BedInterval]) =
  ## Iterative in-place heapsort by (chromId, startPos, endPos) with O(1) stack.
  let n = arr.len
  if n <= 1:
    return
  template siftDown(rootStart, limit: int) =
    var root = rootStart
    while true:
      let left = root * 2 + 1
      if left >= limit:
        break
      var largest = left
      let right = left + 1
      if right < limit and intervalCmp(arr[right], arr[left]) > 0:
        largest = right
      if intervalCmp(arr[root], arr[largest]) >= 0:
        break
      let tmp = arr[root]
      arr[root] = arr[largest]
      arr[largest] = tmp
      root = largest

  var i = (n div 2) - 1
  while i >= 0:
    siftDown(i, n)
    dec i
  var endIdx = n - 1
  while endIdx > 0:
    let tmp = arr[0]
    arr[0] = arr[endIdx]
    arr[endIdx] = tmp
    siftDown(0, endIdx)
    dec endIdx

proc parseChromId(text: string; s, e: int): int32 =
  var i = s
  if e - s >= 3 and text[s] == 'c' and text[s + 1] == 'h' and text[s + 2] == 'r':
    i = s + 3
  if i >= e:
    return -1
  if i + 1 == e:
    let ch = text[i]
    if ch == 'X' or ch == 'x':
      return 23
    if ch == 'Y' or ch == 'y':
      return 24
    if ch == 'M' or ch == 'm':
      return 25
  var val: int32 = 0
  while i < e:
    let ch = text[i]
    if ch < '0' or ch > '9':
      return -1
    val = val * 10 + int32(ord(ch) - ord('0'))
    inc i
  val

proc parseIntField(text: string; s, e: int; ok: var bool): int32 =
  if s >= e:
    ok = false
    return 0
  var val: int32 = 0
  for i in s ..< e:
    let ch = text[i]
    if ch < '0' or ch > '9':
      ok = false
      return 0
    val = val * 10 + int32(ord(ch) - ord('0'))
  ok = true
  val

proc parseBedText*(text: string): seq[BedInterval] =
  ## Parses BED3/BED4/BED6 text lines, skipping header/comment lines.
  result = @[]
  let n = text.len
  var pos = 0
  while pos < n:
    var lineEnd = pos
    while lineEnd < n and text[lineEnd] != '\n':
      inc lineEnd
    var trimEnd = lineEnd
    if trimEnd > pos and text[trimEnd - 1] == '\r':
      dec trimEnd
    if trimEnd > pos and text[pos] != '#':
      # Skip UCSC track/browser lines
      let isTrack = (trimEnd - pos >= 6 and text[pos] == 't' and text[pos + 1] == 'r' and
                     text[pos + 2] == 'a' and text[pos + 3] == 'c' and text[pos + 4] == 'k' and
                     (text[pos + 5] == ' ' or text[pos + 5] == '\t'))
      let isBrowser = (trimEnd - pos >= 8 and text[pos] == 'b' and text[pos + 1] == 'r' and
                       text[pos + 2] == 'o' and text[pos + 3] == 'w' and text[pos + 4] == 's' and
                       text[pos + 5] == 'e' and text[pos + 6] == 'r' and
                       (text[pos + 7] == ' ' or text[pos + 7] == '\t'))
      if not isTrack and not isBrowser:
        var fStart: array[6, int]
        var fEnd: array[6, int]
        var col = 0
        var cur = pos
        while cur <= trimEnd and col < 6:
          var sep = cur
          while sep < trimEnd and text[sep] != '\t':
            inc sep
          fStart[col] = cur
          fEnd[col] = sep
          inc col
          cur = sep + 1
        if col >= 3:
          let cid = parseChromId(text, fStart[0], fEnd[0])
          var ok1 = false
          var ok2 = false
          let st = parseIntField(text, fStart[1], fEnd[1], ok1)
          let en = parseIntField(text, fStart[2], fEnd[2], ok2)
          if cid >= 0 and ok1 and ok2 and st >= 0 and en > st:
            var sc: int32 = 0
            if col >= 5:
              var okScore = false
              let parsedScore = parseIntField(text, fStart[4], fEnd[4], okScore)
              if okScore:
                sc = parsedScore
            var strd: int8 = 0
            if col >= 6 and fEnd[5] > fStart[5]:
              let ch = text[fStart[5]]
              if ch == '+': strd = 1
              elif ch == '-': strd = -1
            result.add(BedInterval(
              chromId: cid,
              startPos: st,
              endPos: en,
              score: sc,
              strand: strd
            ))
    pos = lineEnd + 1

proc appendInt(dst: var string; v: int32) =
  if v == 0:
    dst.add('0')
    return
  var buf: array[12, char]
  var n = 0
  var x = v
  while x > 0:
    buf[n] = chr(ord('0') + (x mod 10))
    x = x div 10
    inc n
  var i = n - 1
  while i >= 0:
    dst.add(buf[i])
    dec i

proc generateBedTrack*(seed: uint64; count: int; numChroms: int32; maxCoord: int32; meanLen: int32): string =
  ## Synthesizes unsorted BED6 text records with realistic overlapping genomic hotspots.
  result = newStringOfCap(count * 34)
  result.add("# synthetic BED6 genomic features\n")
  var rng = seed
  template nextU32(): uint32 =
    rng = rng * 6364136223846793005'u64 + 1442695040888963407'u64
    uint32(rng shr 32)

  for i in 0 ..< count:
    let cid = int32(nextU32() mod uint32(numChroms)) + 1
    # Bias half of features into promoter hotspots to exercise dense sweep overlaps
    let hotspotRoll = nextU32() mod 100'u32
    var st: int32
    if hotspotRoll < 55'u32:
      let cluster = int32(nextU32() mod 32'u32) * (maxCoord div 32)
      let jitter = int32(nextU32() mod uint32(meanLen * 4))
      st = cluster + jitter
    else:
      st = int32(nextU32() mod uint32(maxCoord))
    let width = (meanLen div 3) + int32(nextU32() mod uint32(meanLen * 2))
    let en = st + width
    let score = int32(nextU32() mod 1000'u32)
    let strandCh = if (nextU32() and 1'u32) == 0'u32: '+' else: '-'

    result.add("chr")
    appendInt(result, cid)
    result.add('\t')
    appendInt(result, st)
    result.add('\t')
    appendInt(result, en)
    result.add("\tf")
    appendInt(result, int32(i))
    result.add('\t')
    appendInt(result, score)
    result.add('\t')
    result.add(strandCh)
    result.add('\n')
