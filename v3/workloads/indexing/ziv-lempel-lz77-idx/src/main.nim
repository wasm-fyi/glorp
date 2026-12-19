import lz77_parse
import tries
import grid2d

proc glorp_heap_reset*() {.importc, cdecl.}
proc XXH64*(input: pointer, length: csize_t, seed: uint64): uint64 {.importc, cdecl.}

proc splitmix64(state: var uint64): uint64 {.inline.} =
  state += 0x9e3779b97f4a7c15'u64
  var z = state
  z = (z xor (z shr 30)) * 0xbf58476d1ce4e5b9'u64
  z = (z xor (z shr 27)) * 0x94d049bb133111eb'u64
  z xor (z shr 31)

proc fnvMix(h, v: uint64): uint64 {.inline.} =
  (h xor v) * 1099511628211'u64

proc naiveLocate(text: ptr UncheckedArray[uint8], n: int32,
                 pat: ptr UncheckedArray[uint8], m: int32,
                 outBuf: ptr UncheckedArray[int32]): int32 =
  var cnt: int32 = 0
  if m <= 0 or m > n: return 0
  for i in 0 .. (n - m):
    var ok = true
    for j in 0 ..< m:
      if text[i + j] != pat[j]:
        ok = false
        break
    if ok:
      outBuf[cnt] = i
      inc cnt
  cnt

proc benchmark*(): uint64 {.exportc.} =
  glorp_heap_reset()

  const
    TEXT_LEN = 3200'i32
    MAX_OCCS = 512'i32

  var rng = 0x4C5A3737_2026_0001'u64
  let text = cast[ptr UncheckedArray[uint8]](glorp_malloc(csize_t(TEXT_LEN)))

  # Generate highly repetitive structured text (LZ77-compressible motifs + mutations)
  let motifs: array[4, array[12, uint8]] = [
    [uint8('A'), uint8('C'), uint8('G'), uint8('T'), uint8('A'), uint8('C'), uint8('G'), uint8('T'), uint8('A'), uint8('A'), uint8('C'), uint8('G')],
    [uint8('G'), uint8('G'), uint8('A'), uint8('T'), uint8('C'), uint8('C'), uint8('G'), uint8('G'), uint8('A'), uint8('T'), uint8('T'), uint8('A')],
    [uint8('T'), uint8('A'), uint8('T'), uint8('A'), uint8('C'), uint8('G'), uint8('T'), uint8('A'), uint8('T'), uint8('A'), uint8('C'), uint8('G')],
    [uint8('C'), uint8('T'), uint8('A'), uint8('G'), uint8('C'), uint8('T'), uint8('A'), uint8('G'), uint8('G'), uint8('A'), uint8('T'), uint8('C')]
  ]
  var w: int32 = 0
  while w < TEXT_LEN - 1:
    let r = splitmix64(rng)
    if (r and 3'u64) != 0'u64 and w + 12 < TEXT_LEN:
      let mid = int((r shr 2) and 3'u64)
      for j in 0 ..< 12:
        text[w] = motifs[mid][j]
        inc w
    else:
      const bases = [uint8('A'), uint8('C'), uint8('G'), uint8('T')]
      text[w] = bases[int((r shr 4) and 3'u64)]
      inc w
  text[TEXT_LEN - 1] = uint8('$')

  let idx = buildLzSelfIndex(text, TEXT_LEN)

  # Verify lossless LZ77 round-trip reconstruction
  let dec = cast[ptr UncheckedArray[uint8]](glorp_malloc(csize_t(TEXT_LEN)))
  let decLen = decodeLz77(idx.parse, dec)
  if decLen != TEXT_LEN:
    return 0xDEAD0001'u64
  if XXH64(text, csize_t(TEXT_LEN), 0'u64) != XXH64(dec, csize_t(TEXT_LEN), 0'u64):
    return 0xDEAD0002'u64

  var checksum = 14695981039346656037'u64
  checksum = fnvMix(checksum, uint64(idx.parse.numPhrases))

  let occs = cast[ptr UncheckedArray[int32]](glorp_malloc(csize_t(MAX_OCCS) * 4))
  let brute = cast[ptr UncheckedArray[int32]](glorp_malloc(csize_t(TEXT_LEN) * 4))
  var patBuf: array[32, uint8]

  # Run 48 pattern locate queries (covering both primary & deep secondary occurrences)
  for q in 0 ..< 48:
    let m = int32(4 + (q mod 11))
    if q < 40:
      let off = int32(splitmix64(rng) mod uint64(TEXT_LEN - m - 1))
      for j in 0 ..< m:
        patBuf[j] = text[off + j]
    else:
      # Negative / rare synthetic patterns
      for j in 0 ..< m:
        patBuf[j] = uint8('A') + uint8((q + j) and 3)
      patBuf[0] = uint8('X')

    let patPtr = cast[ptr UncheckedArray[uint8]](addr patBuf[0])
    let gotCnt = locatePattern(idx, patPtr, m, occs, MAX_OCCS)
    let expCnt = naiveLocate(text, TEXT_LEN, patPtr, m, brute)

    if gotCnt < MAX_OCCS and gotCnt != expCnt:
      return 0xDEAD0003'u64 xor uint64(q)
    let chk = if gotCnt < expCnt: gotCnt else: expCnt
    for i in 0 ..< chk:
      if occs[i] != brute[i]:
        return 0xDEAD0004'u64 xor uint64(q)

    let h = XXH64(occs, csize_t(gotCnt) * 4, 0x9E3779B97F4A7C15'u64 xor uint64(q))
    checksum = fnvMix(checksum, h)
    checksum = fnvMix(checksum, uint64(gotCnt))

  checksum
