{.push checks: off.}

const
  PI* = 3.14159265358979323846'f64
  MAX_VERTS* = 1024
  MAX_TRIS* = 2048

proc cSin*(x: float64): float64 {.importc: "sin", header: "<math.h>".}
proc cCos*(x: float64): float64 {.importc: "cos", header: "<math.h>".}
proc cSqrt*(x: float64): float64 {.importc: "sqrt", header: "<math.h>".}
proc cFabs*(x: float64): float64 {.importc: "fabs", header: "<math.h>".}
proc glorpHeapReset*() {.importc: "glorp_heap_reset", header: "glorp_shim.h".}

type
  Vec3* = array[3, float64]
  TriIdx* = array[3, int32]

  TriMesh* = object
    numVerts*: int32
    numTris*: int32
    verts*: array[MAX_VERTS, Vec3]
    tris*: array[MAX_TRIS, TriIdx]

  MassProperties* = object
    volume*: float64
    mass*: float64
    com*: Vec3
    inertia*: array[3, array[3, float64]] # 3x3 inertia tensor about COM
    principal*: Vec3                      # Sorted principal moments I1 <= I2 <= I3

proc vSub*(a, b: Vec3): Vec3 {.inline.} =
  [a[0] - b[0], a[1] - b[1], a[2] - b[2]]

proc vCross*(a, b: Vec3): Vec3 {.inline.} =
  [
    a[1] * b[2] - a[2] * b[1],
    a[2] * b[0] - a[0] * b[2],
    a[0] * b[1] - a[1] * b[0],
  ]

proc vDot*(a, b: Vec3): float64 {.inline.} =
  a[0] * b[0] + a[1] * b[1] + a[2] * b[2]

proc computeProjectionIntegrals(
  v0, v1, v2: Vec3,
  A, B: int32,
  p1, pa, pb, paa, pab, pbb, paaa, paab, pabb, pbbb: var float64
) =
  p1 = 0.0; pa = 0.0; pb = 0.0
  paa = 0.0; pab = 0.0; pbb = 0.0
  paaa = 0.0; paab = 0.0; pabb = 0.0; pbbb = 0.0

  let vs = [v0, v1, v2]
  for i in 0 ..< 3:
    let j = (i + 1) mod 3
    let a0 = vs[i][A]
    let b0 = vs[i][B]
    let a1 = vs[j][A]
    let b1 = vs[j][B]
    let da = a1 - a0
    let db = b1 - b0

    let a0_2 = a0 * a0; let a0_3 = a0_2 * a0; let a0_4 = a0_3 * a0
    let b0_2 = b0 * b0; let b0_3 = b0_2 * b0; let b0_4 = b0_3 * b0
    let a1_2 = a1 * a1; let a1_3 = a1_2 * a1
    let b1_2 = b1 * b1; let b1_3 = b1_2 * b1

    let c1 = a1 + a0
    let ca = a1 * c1 + a0_2
    let caa = a1 * ca + a0_3
    let caaa = a1 * caa + a0_4
    let cb = b1 * (b1 + b0) + b0_2
    let cbb = b1 * cb + b0_3
    let cbbb = b1 * cbb + b0_4

    let cab = 3.0 * a1_2 + 2.0 * a1 * a0 + a0_2
    let kab = a1_2 + 2.0 * a1 * a0 + 3.0 * a0_2
    let caab = a0 * cab + 4.0 * a1_3
    let kaab = a1 * kab + 4.0 * a0_3
    let cabb = 4.0 * b1_3 + 3.0 * b1_2 * b0 + 2.0 * b1 * b0_2 + b0_3
    let kabb = b1_3 + 2.0 * b1_2 * b0 + 3.0 * b1 * b0_2 + 4.0 * b0_3

    p1 += db * c1
    pa += db * ca
    paa += db * caa
    paaa += db * caaa
    pb += da * cb
    pbb += da * cbb
    pbbb += da * cbbb
    pab += db * (b1 * cab + b0 * kab)
    paab += db * (b1 * caab + b0 * kaab)
    pabb += da * (a1 * cabb + a0 * kabb)

  p1 *= 0.5
  pa /= 6.0
  paa /= 12.0
  paaa /= 20.0
  pb /= -6.0
  pbb /= -12.0
  pbbb /= -20.0
  pab /= 24.0
  paab /= 60.0
  pabb /= -60.0

proc jacobiEigenvalues3x3(mat: array[3, array[3, float64]]): Vec3 =
  var A = mat
  for iter in 0 ..< 24:
    # Pick largest off-diagonal entry
    var p = 0
    var q = 1
    var best = cFabs(A[0][1])
    if cFabs(A[0][2]) > best:
      best = cFabs(A[0][2]); p = 0; q = 2
    if cFabs(A[1][2]) > best:
      best = cFabs(A[1][2]); p = 1; q = 2
    if best < 1e-15:
      break

    let app = A[p][p]
    let aqq = A[q][q]
    let apq = A[p][q]
    let tau = (aqq - app) / (2.0 * apq)
    let t = if tau >= 0.0: 1.0 / (tau + cSqrt(1.0 + tau * tau))
            else: -1.0 / (-tau + cSqrt(1.0 + tau * tau))
    let c = 1.0 / cSqrt(1.0 + t * t)
    let s = t * c

    A[p][p] = app - t * apq
    A[q][q] = aqq + t * apq
    A[p][q] = 0.0
    A[q][p] = 0.0

    for r in 0 ..< 3:
      if r != p and r != q:
        let arp = A[r][p]
        let arq = A[r][q]
        A[r][p] = c * arp - s * arq
        A[p][r] = A[r][p]
        A[r][q] = s * arp + c * arq
        A[q][r] = A[r][q]

  var ev: Vec3 = [A[0][0], A[1][1], A[2][2]]
  if ev[0] > ev[1]: swap(ev[0], ev[1])
  if ev[1] > ev[2]: swap(ev[1], ev[2])
  if ev[0] > ev[1]: swap(ev[0], ev[1])
  ev

proc computeMassProperties*(mesh: TriMesh, density: float64): MassProperties =
  var t0 = 0.0
  var t1: Vec3 = [0.0, 0.0, 0.0]
  var t2: Vec3 = [0.0, 0.0, 0.0]
  var tp: Vec3 = [0.0, 0.0, 0.0]

  for f in 0 ..< mesh.numTris:
    let idx = mesh.tris[f]
    let v0 = mesh.verts[idx[0]]
    let v1 = mesh.verts[idx[1]]
    let v2 = mesh.verts[idx[2]]

    let rawN = vCross(vSub(v1, v0), vSub(v2, v0))
    let nLen = cSqrt(vDot(rawN, rawN))
    if nLen < 1e-18:
      continue
    let invL = 1.0 / nLen
    let n: Vec3 = [rawN[0] * invL, rawN[1] * invL, rawN[2] * invL]
    let w = -vDot(n, v0)

    # Dominant normal axis C and cyclic tangent axes A, B
    let nx = cFabs(n[0])
    let ny = cFabs(n[1])
    let nz = cFabs(n[2])
    var C: int32 = 0
    if ny > nx and ny >= nz: C = 1
    elif nz > nx and nz > ny: C = 2
    let A: int32 = (C + 1) mod 3
    let B: int32 = (C + 2) mod 3

    var p1, pa, pb, paa, pab, pbb, paaa, paab, pabb, pbbb: float64
    computeProjectionIntegrals(v0, v1, v2, A, B, p1, pa, pb, paa, pab, pbb, paaa, paab, pabb, pbbb)

    let k1 = 1.0 / n[C]
    let k2 = k1 * k1
    let k3 = k2 * k1
    let k4 = k3 * k1
    let nA = n[A]
    let nB = n[B]

    let fa = k1 * pa
    let fb = k1 * pb
    let fc = -k2 * (nA * pa + nB * pb + w * p1)

    let faa = k1 * paa
    let fbb = k1 * pbb
    let fcc = k3 * (nA * nA * paa + 2.0 * nA * nB * pab + nB * nB * pbb +
                    w * (2.0 * (nA * pa + nB * pb) + w * p1))

    let faaa = k1 * paaa
    let fbbb = k1 * pbbb
    let fccc = -k4 * (nA * nA * nA * paaa + 3.0 * nA * nA * nB * paab +
                      3.0 * nA * nB * nB * pabb + nB * nB * nB * pbbb +
                      3.0 * w * (nA * nA * paa + 2.0 * nA * nB * pab + nB * nB * pbb) +
                      w * w * (3.0 * (nA * pa + nB * pb) + w * p1))

    let faab = k1 * paab
    let fbbc = -k2 * (nA * pabb + nB * pbbb + w * pbb)
    let fcca = k3 * (nA * nA * paaa + 2.0 * nA * nB * paab + nB * nB * pabb +
                     w * (2.0 * (nA * paa + nB * pab) + w * pa))

    let fx = if A == 0: fa elif B == 0: fb else: fc
    t0 += n[0] * fx

    t1[A] += nA * faa
    t1[B] += nB * fbb
    t1[C] += n[C] * fcc

    t2[A] += nA * faaa
    t2[B] += nB * fbbb
    t2[C] += n[C] * fccc

    tp[A] += nA * faab
    tp[B] += nB * fbbc
    tp[C] += n[C] * fcca

  t1[0] *= 0.5; t1[1] *= 0.5; t1[2] *= 0.5
  t2[0] /= 3.0; t2[1] /= 3.0; t2[2] /= 3.0
  tp[0] *= 0.5; tp[1] *= 0.5; tp[2] *= 0.5

  var res: MassProperties
  res.volume = t0
  res.mass = density * t0
  if cFabs(t0) > 1e-18:
    res.com = [t1[0] / t0, t1[1] / t0, t1[2] / t0]
  let m = res.mass
  let cx = res.com[0]
  let cy = res.com[1]
  let cz = res.com[2]

  res.inertia[0][0] = density * (t2[1] + t2[2]) - m * (cy * cy + cz * cz)
  res.inertia[1][1] = density * (t2[2] + t2[0]) - m * (cz * cz + cx * cx)
  res.inertia[2][2] = density * (t2[0] + t2[1]) - m * (cx * cx + cy * cy)

  res.inertia[0][1] = -density * tp[0] + m * cx * cy
  res.inertia[1][0] = res.inertia[0][1]
  res.inertia[1][2] = -density * tp[1] + m * cy * cz
  res.inertia[2][1] = res.inertia[1][2]
  res.inertia[0][2] = -density * tp[2] + m * cz * cx
  res.inertia[2][0] = res.inertia[0][2]

  res.principal = jacobiEigenvalues3x3(res.inertia)
  res
