{.push checks: off.}

import math_det

const
  MaxN* = 1024
  MaxNnz* = 20480

type
  CsrMatrix* = object
    n*: int
    nnz*: int
    rowPtr*: array[MaxN + 1, uint32]
    colIdx*: array[MaxNnz, uint32]
    vals*: array[MaxNnz, float64]

proc csrSpmv*(a: CsrMatrix, x: openArray[float64], y: var openArray[float64]) =
  for i in 0 ..< a.n:
    let s = int(a.rowPtr[i])
    let e = int(a.rowPtr[i + 1])
    var sum = 0.0
    for k in s ..< e:
      sum += a.vals[k] * x[int(a.colIdx[k])]
    y[i] = sum

# Build an irregular power-law / hub-and-spoke sparse operator (row degrees 2..64)
proc buildIrregularPowerLaw*(a: var CsrMatrix, n: int, seed: uint64) =
  a.n = n
  var rng = seed
  var idx = 0
  var cols: array[72, uint32]

  for i in 0 ..< n:
    a.rowPtr[i] = uint32(idx)
    var deg = 3 + int(splitmix64(rng) mod 5'u64)
    if (i mod 29) == 0:
      deg = 44 + int(splitmix64(rng) mod 20'u64)
    elif (i mod 7) == 0:
      deg = 14 + int(splitmix64(rng) mod 10'u64)

    var cnt = 0
    cols[cnt] = uint32(i)
    cnt += 1
    for t in 1 ..< deg:
      let step = 1 + int(splitmix64(rng) mod uint64(n - 1))
      let c = uint32((i + step) mod n)
      var dup = false
      for u in 0 ..< cnt:
        if cols[u] == c:
          dup = true
          break
      if not dup:
        cols[cnt] = c
        cnt += 1

    # Insertion sort column indices
    for p in 1 ..< cnt:
      let key = cols[p]
      var q = p - 1
      while q >= 0 and cols[q] > key:
        cols[q + 1] = cols[q]
        q -= 1
      cols[q + 1] = key

    let scale = 1.0 / float64(cnt + 2)
    for p in 0 ..< cnt:
      let c = cols[p]
      a.colIdx[idx] = c
      if int(c) == i:
        a.vals[idx] = 1.5
      else:
        let sgn = if (splitmix64(rng) and 1'u64) == 0'u64: 1.0 else: -1.0
        let mag = 0.3 + 0.7 * (float64(splitmix64(rng) mod 1000'u64) / 1000.0)
        a.vals[idx] = sgn * mag * scale
      idx += 1

  a.rowPtr[n] = uint32(idx)
  a.nnz = idx

# Build an irregular banded + multi-point constraint FEM-like matrix (row degrees 3..48)
proc buildIrregularFem*(a: var CsrMatrix, n: int, seed: uint64) =
  a.n = n
  var rng = seed
  var idx = 0
  var cols: array[64, uint32]

  for i in 0 ..< n:
    a.rowPtr[i] = uint32(idx)
    var cnt = 0
    for d in -2 .. 2:
      let c = i + d
      if c >= 0 and c < n:
        cols[cnt] = uint32(c)
        cnt += 1

    if (i mod 19) == 3:
      # Heavy constraint / Lagrange coupling row
      for t in 0 ..< 32:
        let c = uint32((i * 17 + t * 23 + int(splitmix64(rng) mod 13'u64)) mod n)
        var dup = false
        for u in 0 ..< cnt:
          if cols[u] == c:
            dup = true
            break
        if not dup:
          cols[cnt] = c
          cnt += 1
    elif (i mod 5) == 1:
      for t in 0 ..< 8:
        let c = uint32((i + 7 + t * 11) mod n)
        var dup = false
        for u in 0 ..< cnt:
          if cols[u] == c:
            dup = true
            break
        if not dup:
          cols[cnt] = c
          cnt += 1

    for p in 1 ..< cnt:
      let key = cols[p]
      var q = p - 1
      while q >= 0 and cols[q] > key:
        cols[q + 1] = cols[q]
        q -= 1
      cols[q + 1] = key

    for p in 0 ..< cnt:
      let c = cols[p]
      a.colIdx[idx] = c
      if int(c) == i:
        a.vals[idx] = 2.2
      else:
        let mag = 0.08 + 0.14 * (float64(splitmix64(rng) mod 1000'u64) / 1000.0)
        a.vals[idx] = if ((int(c) + i) and 1) == 0: -mag else: mag * 0.5
      idx += 1

  a.rowPtr[n] = uint32(idx)
  a.nnz = idx
