{.push checks: off.}
{.compile: "kabsch_simd.c".}

import std/math

type
  Vec4* {.importc: "Vec4", header: "kabsch_simd.h", bycopy.} = object
    x*: float32
    y*: float32
    z*: float32
    w*: float32

  ProteinChain* = object
    coords*: seq[Vec4]
    chainId*: uint32

  AlignmentReport* = object
    rmsd*: float32
    tmScore*: float32
    gdtTs*: float32
    lddt*: float32
    rotDet*: float32

proc kabsch_centroid_f32*(pts: ptr Vec4, n: int32, cx, cy, cz: ptr float32) {.importc, header: "kabsch_simd.h".}
proc kabsch_covariance_f32*(p, q: ptr Vec4, weights: ptr float32, n: int32,
                            pcx, pcy, pcz, qcx, qcy, qcz: float32,
                            outCov9: ptr float64) {.importc, header: "kabsch_simd.h".}
proc kabsch_transform_rmsd_f32*(p, q: ptr Vec4, n: int32, rot9: ptr float32,
                                pcx, pcy, pcz, qcx, qcy, qcz: float32,
                                outDists: ptr float32): float64 {.importc, header: "kabsch_simd.h".}
proc kabsch_quantize_scores_i32*(scores4: ptr float32, out4: ptr int32) {.importc, header: "kabsch_simd.h".}

proc det3(m: array[9, float64]): float64 {.inline.} =
  m[0] * (m[4] * m[8] - m[5] * m[7]) -
  m[1] * (m[3] * m[8] - m[5] * m[6]) +
  m[2] * (m[3] * m[7] - m[4] * m[6])

proc jacobiSymmetric3x3(aIn: array[9, float64], eigvals: var array[3, float64], vecs: var array[9, float64]) =
  var a = aIn
  vecs = [1.0, 0.0, 0.0,
          0.0, 1.0, 0.0,
          0.0, 0.0, 1.0]

  for sweep in 0..<24:
    var maxOff = 0.0
    var p = 0
    var q = 1
    for i in 0..<3:
      for j in (i + 1)..<3:
        let v = abs(a[i * 3 + j])
        if v > maxOff:
          maxOff = v
          p = i
          q = j
    if maxOff < 1e-13:
      break

    let app = a[p * 3 + p]
    let aqq = a[q * 3 + q]
    let apq = a[p * 3 + q]
    let tau = (aqq - app) / (2.0 * apq)
    let t =
      if tau >= 0.0: 1.0 / (tau + sqrt(1.0 + tau * tau))
      else: -1.0 / (-tau + sqrt(1.0 + tau * tau))
    let c = 1.0 / sqrt(1.0 + t * t)
    let s = t * c

    a[p * 3 + p] = app - t * apq
    a[q * 3 + q] = aqq + t * apq
    a[p * 3 + q] = 0.0
    a[q * 3 + p] = 0.0

    for r in 0..<3:
      if r != p and r != q:
        let arp = a[r * 3 + p]
        let arq = a[r * 3 + q]
        a[r * 3 + p] = c * arp - s * arq
        a[p * 3 + r] = a[r * 3 + p]
        a[r * 3 + q] = s * arp + c * arq
        a[q * 3 + r] = a[r * 3 + q]

    for r in 0..<3:
      let vrp = vecs[r * 3 + p]
      let vrq = vecs[r * 3 + q]
      vecs[r * 3 + p] = c * vrp - s * vrq
      vecs[r * 3 + q] = s * vrp + c * vrq

  eigvals[0] = a[0]
  eigvals[1] = a[4]
  eigvals[2] = a[8]

  # Sort eigenvalues descending so singular vectors align consistently
  for i in 0..<2:
    var best = i
    for j in (i + 1)..<3:
      if eigvals[j] > eigvals[best]:
        best = j
    if best != i:
      let tmp = eigvals[i]
      eigvals[i] = eigvals[best]
      eigvals[best] = tmp
      for r in 0..<3:
        let tv = vecs[r * 3 + i]
        vecs[r * 3 + i] = vecs[r * 3 + best]
        vecs[r * 3 + best] = tv

proc kabschRotationFromCov(h: array[9, float64], rotOut: var array[9, float32]): float32 =
  # We want R such that R * p_i aligns with q_i.
  # H = sum p_i q_i^T => optimal R = V * diag(1, 1, d) * U^T where H = U * Sigma * V^T
  # Compute H^T * H = V * Sigma^2 * V^T via 3x3 Jacobi eigensolver
  var hth: array[9, float64]
  for i in 0..<3:
    for j in 0..<3:
      var s = 0.0
      for k in 0..<3:
        s += h[k * 3 + i] * h[k * 3 + j]
      hth[i * 3 + j] = s

  var eig: array[3, float64]
  var vMat: array[9, float64]
  jacobiSymmetric3x3(hth, eig, vMat)

  # Ensure right-handed V
  if det3(vMat) < 0.0:
    for r in 0..<3:
      vMat[r * 3 + 2] = -vMat[r * 3 + 2]

  # Columns of U = H * v_k / sigma_k
  var uMat: array[9, float64]
  for k in 0..<2:
    let sigma = sqrt(max(eig[k], 0.0))
    if sigma > 1e-10:
      for r in 0..<3:
        uMat[r * 3 + k] = (h[r * 3 + 0] * vMat[0 * 3 + k] +
                           h[r * 3 + 1] * vMat[1 * 3 + k] +
                           h[r * 3 + 2] * vMat[2 * 3 + k]) / sigma
    else:
      uMat[0 * 3 + k] = if k == 0: 1.0 else: 0.0
      uMat[1 * 3 + k] = if k == 1: 1.0 else: 0.0
      uMat[2 * 3 + k] = 0.0

  # Orthonormalize col 1 against col 0
  let dot01 = uMat[0] * uMat[1] + uMat[3] * uMat[4] + uMat[6] * uMat[7]
  uMat[1] -= dot01 * uMat[0]
  uMat[4] -= dot01 * uMat[3]
  uMat[7] -= dot01 * uMat[6]
  let n1 = sqrt(uMat[1]*uMat[1] + uMat[4]*uMat[4] + uMat[7]*uMat[7])
  if n1 > 1e-10:
    uMat[1] /= n1
    uMat[4] /= n1
    uMat[7] /= n1

  # Col 2 = col 0 x col 1 (automatically right-handed det(U)=+1)
  uMat[2] = uMat[3] * uMat[7] - uMat[6] * uMat[4]
  uMat[5] = uMat[6] * uMat[1] - uMat[0] * uMat[7]
  uMat[8] = uMat[0] * uMat[4] - uMat[3] * uMat[1]

  # Check reflection against H*v_2 if singular value 2 is non-zero
  let dot2 = uMat[2] * (h[0]*vMat[2] + h[1]*vMat[5] + h[2]*vMat[8]) +
             uMat[5] * (h[3]*vMat[2] + h[4]*vMat[5] + h[5]*vMat[8]) +
             uMat[8] * (h[6]*vMat[2] + h[7]*vMat[5] + h[8]*vMat[8])
  let sign2 = if dot2 < 0.0: -1.0 else: 1.0

  # R = V * diag(1, 1, sign2) * U^T
  var r64: array[9, float64]
  for i in 0..<3:
    for j in 0..<3:
      r64[i * 3 + j] = vMat[i * 3 + 0] * uMat[j * 3 + 0] +
                       vMat[i * 3 + 1] * uMat[j * 3 + 1] +
                       sign2 * vMat[i * 3 + 2] * uMat[j * 3 + 2]

  for i in 0..<9:
    rotOut[i] = float32(r64[i])
  return float32(det3(r64))

proc tmD0*(n: int): float64 {.inline.} =
  if n <= 21:
    return 0.5
  let val = 1.24 * pow(float64(n - 15), 1.0 / 3.0) - 1.8
  return max(val, 0.5)

proc computeDistogramLddt*(p, q: openArray[Vec4]): float32 =
  let n = p.len
  if n < 2:
    return 1.0'f32
  var totalPairs = 0
  var scoreSum = 0.0
  const r0Sq = 15.0 * 15.0

  for i in 0..<n:
    for j in (i + 1)..<n:
      let dxq = float64(q[i].x - q[j].x)
      let dyq = float64(q[i].y - q[j].y)
      let dzq = float64(q[i].z - q[j].z)
      let dq2 = dxq * dxq + dyq * dyq + dzq * dzq
      if dq2 > r0Sq or dq2 < 1e-8:
        continue

      let dxp = float64(p[i].x - p[j].x)
      let dyp = float64(p[i].y - p[j].y)
      let dzp = float64(p[i].z - p[j].z)
      let dp = sqrt(dxp * dxp + dyp * dyp + dzp * dzp)
      let dq = sqrt(dq2)
      let diff = abs(dp - dq)

      var hits = 0
      if diff < 0.5: inc hits
      if diff < 1.0: inc hits
      if diff < 2.0: inc hits
      if diff < 4.0: inc hits
      scoreSum += float64(hits) * 0.25
      inc totalPairs

  if totalPairs == 0:
    return 1.0'f32
  return float32(scoreSum / float64(totalPairs))

proc alignAndScore*(model, target: ProteinChain): AlignmentReport =
  let n = int32(min(model.coords.len, target.coords.len))
  var pcx, pcy, pcz, qcx, qcy, qcz: float32
  kabsch_centroid_f32(unsafeAddr model.coords[0], n, addr pcx, addr pcy, addr pcz)
  kabsch_centroid_f32(unsafeAddr target.coords[0], n, addr qcx, addr qcy, addr qcz)

  var cov: array[9, float64]
  kabsch_covariance_f32(unsafeAddr model.coords[0], unsafeAddr target.coords[0],
                        nil, n, pcx, pcy, pcz, qcx, qcy, qcz, addr cov[0])

  var rot: array[9, float32]
  let detR = kabschRotationFromCov(cov, rot)

  var dists = newSeq[float32](n)
  let baseRmsd = kabsch_transform_rmsd_f32(unsafeAddr model.coords[0], unsafeAddr target.coords[0],
                                           n, addr rot[0], pcx, pcy, pcz, qcx, qcy, qcz, addr dists[0])

  let d0 = tmD0(int(n))
  let d0Sq = d0 * d0

  var bestTm = 0.0
  var bestGdt = 0.0

  # Initial unweighted TM-score and GDT-TS
  var tmAcc = 0.0
  var gdtHits = 0
  for i in 0..<int(n):
    let d = float64(dists[i])
    tmAcc += 1.0 / (1.0 + (d * d) / d0Sq)
    if d <= 1.0: inc gdtHits
    if d <= 2.0: inc gdtHits
    if d <= 4.0: inc gdtHits
    if d <= 8.0: inc gdtHits
  bestTm = tmAcc / float64(n)
  bestGdt = float64(gdtHits) / (4.0 * float64(n))

  # Iterative TM-score reweighted Kabsch refinement (3 IRLS rounds)
  var weights = newSeq[float32](n)
  for iter in 0..<3:
    var wSum = 0.0
    var wpcx = 0.0
    var wpcy = 0.0
    var wpcz = 0.0
    var wqcx = 0.0
    var wqcy = 0.0
    var wqcz = 0.0
    for i in 0..<int(n):
      let d = float64(dists[i])
      let w = 1.0 / (1.0 + (d * d) / d0Sq)
      weights[i] = float32(w)
      wSum += w
      wpcx += w * float64(model.coords[i].x)
      wpcy += w * float64(model.coords[i].y)
      wpcz += w * float64(model.coords[i].z)
      wqcx += w * float64(target.coords[i].x)
      wqcy += w * float64(target.coords[i].y)
      wqcz += w * float64(target.coords[i].z)
    if wSum <= 1e-9:
      break
    let invW = 1.0 / wSum
    let fpcx = float32(wpcx * invW)
    let fpcy = float32(wpcy * invW)
    let fpcz = float32(wpcz * invW)
    let fqcx = float32(wqcx * invW)
    let fqcy = float32(wqcy * invW)
    let fqcz = float32(wqcz * invW)

    kabsch_covariance_f32(unsafeAddr model.coords[0], unsafeAddr target.coords[0],
                          addr weights[0], n, fpcx, fpcy, fpcz, fqcx, fqcy, fqcz, addr cov[0])
    var iterRot: array[9, float32]
    discard kabschRotationFromCov(cov, iterRot)
    discard kabsch_transform_rmsd_f32(unsafeAddr model.coords[0], unsafeAddr target.coords[0],
                                      n, addr iterRot[0], fpcx, fpcy, fpcz, fqcx, fqcy, fqcz, addr dists[0])

    tmAcc = 0.0
    gdtHits = 0
    for i in 0..<int(n):
      let d = float64(dists[i])
      tmAcc += 1.0 / (1.0 + (d * d) / d0Sq)
      if d <= 1.0: inc gdtHits
      if d <= 2.0: inc gdtHits
      if d <= 4.0: inc gdtHits
      if d <= 8.0: inc gdtHits
    let tm = tmAcc / float64(n)
    let gdt = float64(gdtHits) / (4.0 * float64(n))
    if tm > bestTm:
      bestTm = tm
    if gdt > bestGdt:
      bestGdt = gdt

  let lddt = computeDistogramLddt(model.coords, target.coords)

  result = AlignmentReport(
    rmsd: float32(baseRmsd),
    tmScore: float32(bestTm),
    gdtTs: float32(bestGdt),
    lddt: lddt,
    rotDet: detR
  )
