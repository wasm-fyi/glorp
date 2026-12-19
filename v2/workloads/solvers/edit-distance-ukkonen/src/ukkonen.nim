{.push checks: off.}

proc simd_common_prefix*(a, b: ptr uint8, n: int32): int32 {.importc.}
proc simd_common_suffix*(a: ptr uint8, la: int32, b: ptr uint8, lb: int32): int32 {.importc.}
proc simd_hash_bytes*(buf: ptr uint8, n: int32, seed: uint64): uint64 {.importc.}

const
  INF_DIST = 0x3FFFFFFF'i32
  OP_MATCH* = 0'u8
  OP_SUB* = 1'u8
  OP_INS* = 2'u8
  OP_DEL* = 3'u8

# Bounded Ukkonen Levenshtein DP: returns exact distance if <= maxK, else -1.
# Also populates diagonal frontier trace when wantTranscript is true.
proc ukkonenBounded*(a, b: openArray[uint8], maxK: int32): int32 =
  let n = int32(a.len)
  let m = int32(b.len)
  if abs(n - m) > maxK:
    return -1
  if n == 0:
    return m
  if m == 0:
    return n

  # Strip common prefix & suffix with SIMD128 before banding
  let pref = simd_common_prefix(unsafeAddr a[0], unsafeAddr b[0], min(n, m))
  let na = n - pref
  let nb = m - pref
  if na == 0:
    return nb
  if nb == 0:
    return na
  let suf = simd_common_suffix(unsafeAddr a[pref], na, unsafeAddr b[pref], nb)
  let la = na - suf
  let lb = nb - suf
  if la == 0:
    return lb
  if lb == 0:
    return la
  if abs(la - lb) > maxK:
    return -1

  var prev = newSeq[int32](lb + 1)
  var curr = newSeq[int32](lb + 1)
  for j in 0'i32 .. lb:
    prev[j] = if j <= maxK: j else: INF_DIST

  for i in 1'i32 .. la:
    let jLow = max(1'i32, i - maxK)
    let jHigh = min(lb, i + maxK)
    if jLow > 1:
      curr[jLow - 1] = INF_DIST
    curr[0] = if i <= maxK: i else: INF_DIST

    let ai = a[pref + i - 1]
    var rowMin = curr[0]
    for j in jLow .. jHigh:
      let cost = if ai == b[pref + j - 1]: 0'i32 else: 1'i32
      var best = prev[j] + 1
      let ins = curr[j - 1] + 1
      if ins < best: best = ins
      let sub = prev[j - 1] + cost
      if sub < best: best = sub
      curr[j] = best
      if best < rowMin: rowMin = best

    if jHigh < lb:
      curr[jHigh + 1] = INF_DIST
    if rowMin > maxK:
      return -1
    swap(prev, curr)

  let ans = prev[lb]
  if ans <= maxK: ans else: -1

# Exact Ukkonen adaptive band-doubling Levenshtein + transcript reconstruction.
proc ukkonenAlign*(a, b: openArray[uint8], transcript: var seq[uint8]): int32 =
  let n = int32(a.len)
  let m = int32(b.len)
  let pref = if n > 0 and m > 0: simd_common_prefix(unsafeAddr a[0], unsafeAddr b[0], min(n, m)) else: 0'i32
  let na = n - pref
  let nb = m - pref
  let suf = if na > 0 and nb > 0: simd_common_suffix(unsafeAddr a[pref], na, unsafeAddr b[pref], nb) else: 0'i32
  let la = na - suf
  let lb = nb - suf

  var dist = 0'i32
  if la == 0:
    dist = lb
    transcript.setLen(pref + lb + suf)
    for k in 0 ..< pref: transcript[k] = OP_MATCH
    for k in 0 ..< lb: transcript[pref + k] = OP_INS
    for k in 0 ..< suf: transcript[pref + lb + k] = OP_MATCH
    return dist
  if lb == 0:
    dist = la
    transcript.setLen(pref + la + suf)
    for k in 0 ..< pref: transcript[k] = OP_MATCH
    for k in 0 ..< la: transcript[pref + k] = OP_DEL
    for k in 0 ..< suf: transcript[pref + la + k] = OP_MATCH
    return dist

  # Find tight band threshold via exponential doubling using ukkonenBounded
  var k = max(1'i32, abs(la - lb))
  while true:
    let d = ukkonenBounded(a, b, k)
    if d >= 0:
      dist = d
      break
    if k >= max(la, lb):
      dist = max(la, lb)
      break
    k = min(k * 2, max(la, lb))

  # Reconstruct optimal transcript within exact band `k` using packed direction matrix
  let bandW = 2 * k + 1
  var dirs = newSeq[uint8]((la + 1) * bandW)
  var prev = newSeq[int32](bandW)
  var curr = newSeq[int32](bandW)
  for idx in 0 ..< bandW:
    prev[idx] = INF_DIST
  for j in 0'i32 .. min(lb, k):
    prev[j + k] = j
    dirs[j + k] = OP_INS

  for i in 1'i32 .. la:
    for idx in 0 ..< bandW:
      curr[idx] = INF_DIST
    let jLow = max(0'i32, i - k)
    let jHigh = min(lb, i + k)
    let ai = a[pref + i - 1]
    let rowBase = i * bandW
    for j in jLow .. jHigh:
      let slot = j - i + k
      if j == 0:
        curr[slot] = i
        dirs[rowBase + slot] = OP_DEL
        continue
      var best = INF_DIST
      var op = OP_MATCH
      # Substitution / Match: (i-1, j-1) has same diagonal slot!
      let cost = if ai == b[pref + j - 1]: 0'i32 else: 1'i32
      let subV = prev[slot] + cost
      best = subV
      op = if cost == 0: OP_MATCH else: OP_SUB
      # Deletion: (i-1, j) -> diagonal slot + 1
      if slot + 1 < bandW:
        let delV = prev[slot + 1] + 1
        if delV < best:
          best = delV
          op = OP_DEL
      # Insertion: (i, j-1) -> diagonal slot - 1 in curr
      if slot - 1 >= 0:
        let insV = curr[slot - 1] + 1
        if insV < best:
          best = insV
          op = OP_INS
      curr[slot] = best
      dirs[rowBase + slot] = op
    swap(prev, curr)

  var revOps = newSeq[uint8]()
  var ci = la
  var cj = lb
  while ci > 0 or cj > 0:
    let slot = cj - ci + k
    let op = dirs[ci * bandW + slot]
    revOps.add(op)
    case op
    of OP_MATCH, OP_SUB:
      dec ci
      dec cj
    of OP_DEL:
      dec ci
    of OP_INS:
      dec cj
    else:
      break

  transcript.setLen(pref + revOps.len + suf)
  for p in 0 ..< pref:
    transcript[p] = OP_MATCH
  for p in 0 ..< revOps.len:
    transcript[pref + p] = revOps[revOps.len - 1 - p]
  for p in 0 ..< suf:
    transcript[pref + revOps.len + p] = OP_MATCH

  return dist

# Verify alignment transcript replays `a` into `b` with exact cost `expectedDist`.
proc verifyTranscript*(a, b, transcript: openArray[uint8], expectedDist: int32): bool =
  var ia = 0
  var ib = 0
  var cost = 0'i32
  for op in transcript:
    case op
    of OP_MATCH:
      if ia >= a.len or ib >= b.len or a[ia] != b[ib]:
        return false
      inc ia
      inc ib
    of OP_SUB:
      if ia >= a.len or ib >= b.len or a[ia] == b[ib]:
        return false
      inc ia
      inc ib
      inc cost
    of OP_DEL:
      if ia >= a.len:
        return false
      inc ia
      inc cost
    of OP_INS:
      if ib >= b.len:
        return false
      inc ib
      inc cost
    else:
      return false
  return ia == a.len and ib == b.len and cost == expectedDist

# Myers' bit-parallel edit distance (single-word for len(a) <= 64, multi-word for len(a) > 64).
proc myersEditDistance*(a, b: openArray[uint8]): int32 =
  let m = a.len
  let n = b.len
  if m == 0: return int32(n)
  if n == 0: return int32(m)

  if m <= 64:
    var peq: array[256, uint64]
    for i in 0 ..< m:
      peq[a[i]] = peq[a[i]] or (1'u64 shl i)
    var pv = not 0'u64
    var mv = 0'u64
    var score = int32(m)
    let highBit = 1'u64 shl (m - 1)
    for j in 0 ..< n:
      let eq = peq[b[j]]
      let xv = eq or mv
      let xh = (((eq and pv) + pv) xor pv) or eq
      var ph = mv or (not (xh or pv))
      var mh = pv and xh
      if (ph and highBit) != 0'u64:
        inc score
      elif (mh and highBit) != 0'u64:
        dec score
      ph = (ph shl 1) or 1'u64
      mh = mh shl 1
      pv = mh or (not (xv or ph))
      mv = ph and xv
    return score

  # Multi-word Myers bit-parallel DP (words of 64 bits)
  let words = (m + 63) shr 6
  let lastBits = m - (words - 1) * 64
  let lastMask = if lastBits == 64: not 0'u64 else: (1'u64 shl lastBits) - 1'u64
  let highBit = 1'u64 shl (lastBits - 1)

  var peq = newSeq[uint64](256 * words)
  for i in 0 ..< m:
    let w = i shr 6
    let bit = i and 63
    peq[int(a[i]) * words + w] = peq[int(a[i]) * words + w] or (1'u64 shl bit)

  var pv = newSeq[uint64](words)
  var mv = newSeq[uint64](words)
  for w in 0 ..< words:
    pv[w] = not 0'u64
    mv[w] = 0'u64
  pv[words - 1] = pv[words - 1] and lastMask

  var score = int32(m)
  for j in 0 ..< n:
    let chBase = int(b[j]) * words
    var addCarry = 0'u64
    var phCarry = 1'u64
    var mhCarry = 0'u64
    var lastPh = 0'u64
    var lastMh = 0'u64

    # First pass: compute Xh, Ph, Mh across words with addition carry propagation
    var xvs = newSeq[uint64](words)
    var phs = newSeq[uint64](words)
    var mhs = newSeq[uint64](words)
    for w in 0 ..< words:
      let eq = peq[chBase + w]
      let pvW = pv[w]
      let mvW = mv[w]
      let xv = eq or mvW
      let eqAndPv = eq and pvW
      let sum1 = eqAndPv + pvW
      let c1 = if sum1 < eqAndPv: 1'u64 else: 0'u64
      let sum2 = sum1 + addCarry
      let c2 = if sum2 < sum1: 1'u64 else: 0'u64
      addCarry = c1 or c2
      let xh = (sum2 xor pvW) or eq
      let ph = mvW or (not (xh or pvW))
      let mh = pvW and xh
      xvs[w] = xv
      phs[w] = ph
      mhs[w] = mh
      lastPh = ph
      lastMh = mh

    if (lastPh and highBit) != 0'u64:
      inc score
    elif (lastMh and highBit) != 0'u64:
      dec score

    for w in 0 ..< words:
      let nextPhCarry = phs[w] shr 63
      let nextMhCarry = mhs[w] shr 63
      let shPh = (phs[w] shl 1) or phCarry
      let shMh = (mhs[w] shl 1) or mhCarry
      phCarry = nextPhCarry
      mhCarry = nextMhCarry
      pv[w] = shMh or (not (xvs[w] or shPh))
      mv[w] = shPh and xvs[w]
    pv[words - 1] = pv[words - 1] and lastMask
    mv[words - 1] = mv[words - 1] and lastMask

  return score

# Banded Restricted Damerau-Levenshtein (Optimal String Alignment) with adjacent transpositions.
proc damerauOsaBanded*(a, b: openArray[uint8], maxK: int32): int32 =
  let la = int32(a.len)
  let lb = int32(b.len)
  if abs(la - lb) > maxK:
    return -1
  if la == 0: return lb
  if lb == 0: return la

  var pp = newSeq[int32](lb + 1)
  var p = newSeq[int32](lb + 1)
  var c = newSeq[int32](lb + 1)
  for j in 0'i32 .. lb:
    p[j] = if j <= maxK: j else: INF_DIST
    pp[j] = INF_DIST

  for i in 1'i32 .. la:
    let jLow = max(1'i32, i - maxK)
    let jHigh = min(lb, i + maxK)
    if jLow > 1:
      c[jLow - 1] = INF_DIST
    c[0] = if i <= maxK: i else: INF_DIST
    let ai = a[i - 1]
    var rowMin = c[0]
    for j in jLow .. jHigh:
      let bj = b[j - 1]
      let cost = if ai == bj: 0'i32 else: 1'i32
      var best = p[j] + 1
      let ins = c[j - 1] + 1
      if ins < best: best = ins
      let sub = p[j - 1] + cost
      if sub < best: best = sub
      if i > 1 and j > 1 and ai == b[j - 2] and a[i - 2] == bj:
        let trans = pp[j - 2] + 1
        if trans < best: best = trans
      c[j] = best
      if best < rowMin: rowMin = best
    if jHigh < lb:
      c[jHigh + 1] = INF_DIST
    if rowMin > maxK:
      return -1
    let tmp = pp
    pp = p
    p = c
    c = tmp

  if p[lb] <= maxK: p[lb] else: -1
