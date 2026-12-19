{.push checks: off.}

import ukkonen

proc glorp_heap_reset() {.importc.}

proc fnv1a64(h, v: uint64): uint64 {.inline.} =
  var x = h
  var w = v
  for _ in 0 ..< 8:
    x = (x xor (w and 0xFF'u64)) * 1099511628211'u64
    w = w shr 8
  x

proc makeMutatedPair(seed: uint64, length: int, nEdits: int, withTranspositions: bool): (seq[uint8], seq[uint8]) =
  var s = seed
  var a = newSeq[uint8](length)
  let alphabet = [uint8('A'), uint8('C'), uint8('G'), uint8('T')]
  for i in 0 ..< length:
    s = s * 6364136223846793005'u64 + 1442695040888963407'u64
    a[i] = alphabet[(s shr 32) and 3'u64]

  var b = a
  for e in 0 ..< nEdits:
    s = s * 6364136223846793005'u64 + 1442695040888963407'u64
    let kind = (s shr 30) and 3'u64
    if b.len < 4:
      continue
    let pos = int((s shr 32) mod uint64(b.len - 2))
    if withTranspositions and kind == 3'u64:
      swap(b[pos], b[pos + 1])
    elif kind == 0'u64:
      # Substitute
      b[pos] = alphabet[(uint64(b[pos]) + 1) and 3'u64]
    elif kind == 1'u64:
      # Delete
      b.delete(pos)
    else:
      # Insert
      b.insert(alphabet[(s shr 24) and 3'u64], pos)
  (a, b)

proc benchmark*(): uint64 {.exportc.} =
  glorp_heap_reset()
  var checksum = 14695981039346656037'u64
  var transcript = newSeq[uint8]()

  # 1. Single-word Myers (<=64) vs Ukkonen alignment & transcript replay
  for t in 0 ..< 8:
    let (a, b) = makeMutatedPair(0x1111_2222_3333_4444'u64 + uint64(t * 97), 56, 6 + t, false)
    let dUk = ukkonenAlign(a, b, transcript)
    let dMy = myersEditDistance(a, b)
    if dUk != dMy or not verifyTranscript(a, b, transcript, dUk):
      return 0xDEAD0001'u64 or uint64(t)
    checksum = fnv1a64(checksum, uint64(dUk))
    checksum = simd_hash_bytes(addr transcript[0], int32(transcript.len), checksum)

  # 2. Multi-word Myers (>64, up to 384 chars) vs Ukkonen alignment & threshold banding
  let lengths = [96, 192, 320, 448]
  for idx, L in lengths:
    let edits = 10 + idx * 8
    let (a, b) = makeMutatedPair(0x9E37_79B9_7F4A_7C15'u64 + uint64(idx * 313), L, edits, false)
    let dUk = ukkonenAlign(a, b, transcript)
    let dMy = myersEditDistance(a, b)
    if dUk != dMy or not verifyTranscript(a, b, transcript, dUk):
      return 0xDEAD0002'u64 or uint64(idx)

    # Verify bounded threshold behavior: dUk passes at k=dUk, rejects at k=dUk-1 (when dUk > 0)
    if ukkonenBounded(a, b, dUk) != dUk:
      return 0xDEAD0003'u64
    if dUk > 0 and ukkonenBounded(a, b, dUk - 1) != -1:
      return 0xDEAD0004'u64

    checksum = fnv1a64(checksum, uint64(dUk))
    checksum = simd_hash_bytes(addr transcript[0], int32(transcript.len), checksum)

  # 3. Damerau-Levenshtein OSA vs Levenshtein on transposition-heavy OCR strings
  for t in 0 ..< 6:
    let (a, b) = makeMutatedPair(0xCAFE_BABE_DEAD_BEEF'u64 + uint64(t * 71), 128, 18, true)
    let dLev = ukkonenAlign(a, b, transcript)
    let dDam = damerauOsaBanded(a, b, dLev)
    if dDam < 0 or dDam > dLev:
      return 0xDEAD0005'u64 or uint64(t)
    checksum = fnv1a64(checksum, uint64(dLev))
    checksum = fnv1a64(checksum, uint64(dDam))

  return checksum
