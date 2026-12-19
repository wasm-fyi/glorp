import std/math

type
  SparsePair* = object
    m*: int
    n*: int
    nnz*: int
    # CSR representation of A (m x n)
    rowPtr*: seq[int32]
    colIdx*: seq[int32]
    csrVals*: seq[float64]
    # CSC representation of A (equivalent to CSR of A^T, n x m)
    colPtr*: seq[int32]
    rowIdx*: seq[int32]
    cscVals*: seq[float64]

proc buildTranspose*(sp: var SparsePair) =
  let m = sp.m
  let n = sp.n
  let nnz = sp.nnz
  sp.colPtr = newSeq[int32](n + 1)
  sp.rowIdx = newSeq[int32](nnz)
  sp.cscVals = newSeq[float64](nnz)

  var counts = newSeq[int32](n)
  for k in 0 ..< nnz:
    inc counts[int(sp.colIdx[k])]

  var acc = 0'i32
  for j in 0 ..< n:
    sp.colPtr[j] = acc
    acc += counts[j]
  sp.colPtr[n] = acc

  var nextPos = newSeq[int32](n)
  for j in 0 ..< n:
    nextPos[j] = sp.colPtr[j]

  for i in 0 ..< m:
    let rStart = int(sp.rowPtr[i])
    let rEnd = int(sp.rowPtr[i + 1])
    for k in rStart ..< rEnd:
      let col = int(sp.colIdx[k])
      let dst = int(nextPos[col])
      sp.rowIdx[dst] = int32(i)
      sp.cscVals[dst] = sp.csrVals[k]
      inc nextPos[col]

proc aprod1*(sp: SparsePair, x: openArray[float64], y: var openArray[float64]) =
  ## Accumulates y += A * x using CSR rows.
  for i in 0 ..< sp.m:
    let rStart = int(sp.rowPtr[i])
    let rEnd = int(sp.rowPtr[i + 1])
    var sum = 0.0
    for k in rStart ..< rEnd:
      sum += sp.csrVals[k] * x[int(sp.colIdx[k])]
    y[i] += sum

proc aprod2*(sp: SparsePair, y: openArray[float64], x: var openArray[float64]) =
  ## Accumulates x += A^T * y using CSC columns (sequential inner loop).
  for j in 0 ..< sp.n:
    let cStart = int(sp.colPtr[j])
    let cEnd = int(sp.colPtr[j + 1])
    var sum = 0.0
    for k in cStart ..< cEnd:
      sum += sp.cscVals[k] * y[int(sp.rowIdx[k])]
    x[j] += sum

proc buildTomographySystem*(
  gridN: int,
  numAngles: int,
  raysPerAngle: int,
  noiseAmp: float64
): tuple[sp: SparsePair, b: seq[float64], xTrue: seq[float64]] =
  let n = gridN * gridN
  var sp: SparsePair
  sp.n = n
  sp.rowPtr = newSeq[int32]()
  sp.colIdx = newSeq[int32]()
  sp.csrVals = newSeq[float64]()

  var pixelWt = newSeq[float64](n)
  var pixelSeen = newSeq[int32](n)
  for i in 0 ..< n:
    pixelSeen[i] = -1'i32
  var touched = newSeq[int32](n)

  let half = 0.5 * float64(gridN)
  let numSteps = gridN * 3
  let ds = (float64(gridN) * 1.45) / float64(numSteps)
  let pi = 3.14159265358979323846

  var m = 0
  for a in 0 ..< numAngles:
    let theta = pi * float64(a) / float64(numAngles)
    let ct = cos(theta)
    let st = sin(theta)

    for r in 0 ..< raysPerAngle:
      let sOff = ((float64(r) + 0.5) / float64(raysPerAngle) - 0.5) * (float64(gridN) * 0.96)
      let scale = 1.0 + 1.5 * float64((a * 5 + r * 7) mod 9) / 8.0
      var nTouched = 0

      for step in 0 ..< numSteps:
        let t = (float64(step) + 0.5) * ds - float64(gridN) * 0.725
        let x = half + sOff * ct - t * st
        let y = half + sOff * st + t * ct
        let ix = int(floor(x))
        let iy = int(floor(y))
        if ix >= 0 and ix < gridN and iy >= 0 and iy < gridN:
          let p = iy * gridN + ix
          if pixelSeen[p] != int32(m):
            pixelSeen[p] = int32(m)
            pixelWt[p] = ds * scale
            touched[nTouched] = int32(p)
            inc nTouched
          else:
            pixelWt[p] += ds * scale

      if nTouched == 0:
        continue

      # Insertion sort touched indices for canonical CSR row order
      for i in 1 ..< nTouched:
        let key = touched[i]
        var j = i - 1
        while j >= 0 and touched[j] > key:
          touched[j + 1] = touched[j]
          dec j
        touched[j + 1] = key

      sp.rowPtr.add(int32(sp.colIdx.len))
      for i in 0 ..< nTouched:
        let p = touched[i]
        sp.colIdx.add(p)
        sp.csrVals.add(pixelWt[int(p)])
      inc m

  sp.rowPtr.add(int32(sp.colIdx.len))
  sp.m = m
  sp.nnz = sp.colIdx.len
  sp.buildTranspose()

  var xTrue = newSeq[float64](n)
  for iy in 0 ..< gridN:
    for ix in 0 ..< gridN:
      let fx = (float64(ix) + 0.5) / float64(gridN) - 0.5
      let fy = (float64(iy) + 0.5) / float64(gridN) - 0.5
      var val = 0.2
      if fx * fx + fy * fy < 0.19:
        val = 0.9
      if (fx - 0.12) * (fx - 0.12) + (fy + 0.11) * (fy + 0.11) < 0.032:
        val = 1.5
      if (fx + 0.15) * (fx + 0.15) + (fy - 0.10) * (fy - 0.10) < 0.025:
        val = 0.4
      xTrue[iy * gridN + ix] = val

  var b = newSeq[float64](m)
  aprod1(sp, xTrue, b)
  if noiseAmp > 0.0:
    for i in 0 ..< m:
      let raw = (uint32(i) * 1103515245'u32 + 12345'u32) and 0xFFFF'u32
      let pseudo = float64(raw) / 32768.0 - 1.0
      b[i] += noiseAmp * pseudo

  (sp, b, xTrue)
