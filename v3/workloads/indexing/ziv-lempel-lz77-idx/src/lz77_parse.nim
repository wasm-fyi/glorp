# Greedy LZ77 parser using 3-byte hash chains + relaxed-SIMD LCP verification

proc glorp_malloc*(size: csize_t): pointer {.importc, cdecl.}
proc glorp_calloc*(nmemb: csize_t, size: csize_t): pointer {.importc, cdecl.}
proc glorp_free*(p: pointer) {.importc, cdecl.}
proc lz_match_lcp_rsimd*(a: ptr uint8, b: ptr uint8, maxLen: uint32): uint32 {.importc, cdecl.}

const
  HASH_BUCKETS* = 4096
  MAX_CHAIN = 64

type
  LzPhrase* = object
    startPos*: int32
    srcPos*: int32
    copyLen*: int32
    endPos*: int32 # index of trailing literal char = startPos + copyLen
    nextChar*: uint8

  LzParse* = object
    text*: ptr UncheckedArray[uint8]
    textLen*: int32
    phrases*: ptr UncheckedArray[LzPhrase]
    numPhrases*: int32

proc parseLz77*(text: ptr UncheckedArray[uint8], n: int32): LzParse =
  result.text = text
  result.textLen = n
  result.phrases = cast[ptr UncheckedArray[LzPhrase]](glorp_malloc(csize_t(n) * csize_t(sizeof(LzPhrase))))
  result.numPhrases = 0

  var head = cast[ptr UncheckedArray[int32]](glorp_malloc(csize_t(HASH_BUCKETS) * 4))
  var prev = cast[ptr UncheckedArray[int32]](glorp_malloc(csize_t(n) * 4))
  for i in 0 ..< HASH_BUCKETS:
    head[i] = -1
  for i in 0 ..< n:
    prev[i] = -1

  template insertHash(pos: int32) =
    if pos + 2 < n:
      let h = ((uint32(text[pos]) shl 10) xor (uint32(text[pos + 1]) shl 5) xor uint32(text[pos + 2])) and uint32(HASH_BUCKETS - 1)
      prev[pos] = head[h]
      head[h] = pos

  var pos: int32 = 0
  while pos < n:
    var bestLen: int32 = 0
    var bestSrc: int32 = 0

    # We must always leave 1 character for the trailing literal `nextChar` (so maxCopy = n - 1 - pos)
    let maxCopy = n - 1 - pos
    if maxCopy >= 3:
      let h = ((uint32(text[pos]) shl 10) xor (uint32(text[pos + 1]) shl 5) xor uint32(text[pos + 2])) and uint32(HASH_BUCKETS - 1)
      var cand = head[h]
      var steps = 0
      while cand >= 0 and steps < MAX_CHAIN:
        let lcp = int32(lz_match_lcp_rsimd(addr text[cand], addr text[pos], uint32(maxCopy)))
        if lcp > bestLen:
          bestLen = lcp
          bestSrc = cand
          if bestLen == maxCopy:
            break
        cand = prev[cand]
        inc steps

    # Check 1-2 byte recent matches if no >=3 match found (optional, improves factor density)
    if bestLen < 3 and maxCopy >= 1:
      let limitBack = if pos > 64: pos - 64 else: 0
      var p = pos - 1
      while p >= limitBack:
        if text[p] == text[pos]:
          let lcp = int32(lz_match_lcp_rsimd(addr text[p], addr text[pos], uint32(min(maxCopy, 4'i32))))
          if lcp > bestLen:
            bestLen = lcp
            bestSrc = p
        dec p

    let endPos = pos + bestLen
    let pidx = result.numPhrases
    result.phrases[pidx] = LzPhrase(
      startPos: pos,
      srcPos: bestSrc,
      copyLen: bestLen,
      endPos: endPos,
      nextChar: text[endPos]
    )
    inc result.numPhrases

    # Index all positions inside this phrase into hash chains
    for k in pos .. endPos:
      insertHash(k)
    pos = endPos + 1

  glorp_free(head)
  glorp_free(prev)

proc decodeLz77*(parse: LzParse, outBuf: ptr UncheckedArray[uint8]): int32 =
  var w: int32 = 0
  for i in 0 ..< parse.numPhrases:
    let ph = parse.phrases[i]
    for j in 0 ..< ph.copyLen:
      outBuf[w] = outBuf[ph.srcPos + j]
      inc w
    outBuf[w] = ph.nextChar
    inc w
  w
