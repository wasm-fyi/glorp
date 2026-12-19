{.push checks: off.}

import csr

const
  MaxSlices* = (MaxN + 3) div 4
  MaxPacked* = 36864

type
  SellCSigma* = object
    n*: int
    c*: int
    sigma*: int
    numSlices*: int
    totalStored*: int
    ellpackStored*: int
    perm*: array[MaxN, uint32]
    invPerm*: array[MaxN, uint32]
    sliceLen*: array[MaxSlices, uint32]
    slicePtr*: array[MaxSlices + 1, uint32]
    colIdx*: array[MaxPacked, uint32]
    vals*: array[MaxPacked, float64]

  SpMvWorkspace* = object
    mat*: CsrMatrix
    sell*: SellCSigma
    x*: array[MaxN, float64]
    ySell*: array[MaxN, float64]
    yCsr*: array[MaxN, float64]
    rowLens*: array[MaxN, int32]

# Pack CSR matrix into SELL-C-sigma format:
# 1. Sort rows descending by nnz within sorting windows of size sigma.
# 2. Group sorted rows into C-wide slices.
# 3. Pad each slice to its local max row length and interleave lanes (k * C + lane).
proc buildSellCSigma*(a: CsrMatrix, sell: var SellCSigma, c, sigma: int, rowLens: var openArray[int32]) =
  let n = a.n
  sell.n = n
  sell.c = c
  sell.sigma = sigma
  sell.numSlices = (n + c - 1) div c

  var maxRowLen = 0
  for i in 0 ..< n:
    let rl = int32(a.rowPtr[i + 1] - a.rowPtr[i])
    rowLens[i] = rl
    if int(rl) > maxRowLen: maxRowLen = int(rl)
    sell.perm[i] = uint32(i)

  sell.ellpackStored = maxRowLen * n

  # Local sigma-window descending sort by row length
  var wStart = 0
  while wStart < n:
    var wEnd = wStart + sigma
    if wEnd > n: wEnd = n
    for i in (wStart + 1) ..< wEnd:
      let keyRow = sell.perm[i]
      let keyLen = rowLens[int(keyRow)]
      var j = i - 1
      while j >= wStart and rowLens[int(sell.perm[j])] < keyLen:
        sell.perm[j + 1] = sell.perm[j]
        j -= 1
      sell.perm[j + 1] = keyRow
    wStart = wEnd

  for i in 0 ..< n:
    sell.invPerm[int(sell.perm[i])] = uint32(i)

  var offset = 0
  for s in 0 ..< sell.numSlices:
    sell.slicePtr[s] = uint32(offset)
    let rowBase = s * c
    var sLen = 0
    for lane in 0 ..< c:
      let sr = rowBase + lane
      if sr < n:
        let rl = int(rowLens[int(sell.perm[sr])])
        if rl > sLen: sLen = rl
    sell.sliceLen[s] = uint32(sLen)

    # Interleave lane entries: slot = offset + k * C + lane
    for k in 0 ..< sLen:
      let kBase = offset + k * c
      for lane in 0 ..< c:
        let sr = rowBase + lane
        if sr < n:
          let origRow = int(sell.perm[sr])
          let rStart = int(a.rowPtr[origRow])
          let rEnd = int(a.rowPtr[origRow + 1])
          let pos = rStart + k
          if pos < rEnd:
            sell.colIdx[kBase + lane] = a.colIdx[pos]
            sell.vals[kBase + lane] = a.vals[pos]
          else:
            sell.colIdx[kBase + lane] = 0'u32
            sell.vals[kBase + lane] = 0.0
        else:
          sell.colIdx[kBase + lane] = 0'u32
          sell.vals[kBase + lane] = 0.0

    offset += sLen * c

  sell.slicePtr[sell.numSlices] = uint32(offset)
  sell.totalStored = offset

# Branchless SIMD-lane SELL-C-sigma SpMV kernel specialized for C=4, C=8, C=16 and generic C
proc sellCSpmv*(sell: SellCSigma, x: openArray[float64], y: var openArray[float64]) =
  let n = sell.n
  let c = sell.c
  let numSlices = sell.numSlices

  if c == 8:
    for s in 0 ..< numSlices:
      let base = int(sell.slicePtr[s])
      let sLen = int(sell.sliceLen[s])
      var acc0 = 0.0
      var acc1 = 0.0
      var acc2 = 0.0
      var acc3 = 0.0
      var acc4 = 0.0
      var acc5 = 0.0
      var acc6 = 0.0
      var acc7 = 0.0
      var idx = base
      for k in 0 ..< sLen:
        acc0 += sell.vals[idx + 0] * x[int(sell.colIdx[idx + 0])]
        acc1 += sell.vals[idx + 1] * x[int(sell.colIdx[idx + 1])]
        acc2 += sell.vals[idx + 2] * x[int(sell.colIdx[idx + 2])]
        acc3 += sell.vals[idx + 3] * x[int(sell.colIdx[idx + 3])]
        acc4 += sell.vals[idx + 4] * x[int(sell.colIdx[idx + 4])]
        acc5 += sell.vals[idx + 5] * x[int(sell.colIdx[idx + 5])]
        acc6 += sell.vals[idx + 6] * x[int(sell.colIdx[idx + 6])]
        acc7 += sell.vals[idx + 7] * x[int(sell.colIdx[idx + 7])]
        idx += 8
      let rb = s * 8
      if rb + 7 < n:
        y[int(sell.perm[rb + 0])] = acc0
        y[int(sell.perm[rb + 1])] = acc1
        y[int(sell.perm[rb + 2])] = acc2
        y[int(sell.perm[rb + 3])] = acc3
        y[int(sell.perm[rb + 4])] = acc4
        y[int(sell.perm[rb + 5])] = acc5
        y[int(sell.perm[rb + 6])] = acc6
        y[int(sell.perm[rb + 7])] = acc7
      else:
        let acc = [acc0, acc1, acc2, acc3, acc4, acc5, acc6, acc7]
        for lane in 0 ..< 8:
          if rb + lane < n:
            y[int(sell.perm[rb + lane])] = acc[lane]
  elif c == 4:
    for s in 0 ..< numSlices:
      let base = int(sell.slicePtr[s])
      let sLen = int(sell.sliceLen[s])
      var acc0 = 0.0
      var acc1 = 0.0
      var acc2 = 0.0
      var acc3 = 0.0
      var idx = base
      for k in 0 ..< sLen:
        acc0 += sell.vals[idx + 0] * x[int(sell.colIdx[idx + 0])]
        acc1 += sell.vals[idx + 1] * x[int(sell.colIdx[idx + 1])]
        acc2 += sell.vals[idx + 2] * x[int(sell.colIdx[idx + 2])]
        acc3 += sell.vals[idx + 3] * x[int(sell.colIdx[idx + 3])]
        idx += 4
      let rb = s * 4
      if rb + 3 < n:
        y[int(sell.perm[rb + 0])] = acc0
        y[int(sell.perm[rb + 1])] = acc1
        y[int(sell.perm[rb + 2])] = acc2
        y[int(sell.perm[rb + 3])] = acc3
      else:
        let acc = [acc0, acc1, acc2, acc3]
        for lane in 0 ..< 4:
          if rb + lane < n:
            y[int(sell.perm[rb + lane])] = acc[lane]
  else:
    var acc: array[16, float64]
    for s in 0 ..< numSlices:
      let base = int(sell.slicePtr[s])
      let sLen = int(sell.sliceLen[s])
      for lane in 0 ..< c: acc[lane] = 0.0
      var idx = base
      for k in 0 ..< sLen:
        for lane in 0 ..< c:
          acc[lane] += sell.vals[idx + lane] * x[int(sell.colIdx[idx + lane])]
        idx += c
      let rb = s * c
      for lane in 0 ..< c:
        if rb + lane < n:
          y[int(sell.perm[rb + lane])] = acc[lane]
