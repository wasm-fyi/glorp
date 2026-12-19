import linalg

type
  LandscapeKind* = enum
    lkRotatedEllipsoid
    lkRosenbrock
    lkRotatedDiscus
    lkAckley
    lkRastrigin

  ObjectiveProblem* = object
    id*: int
    kind*: LandscapeKind
    dim*: int
    maxGens*: int
    initSigma*: float64
    initCenter*: seq[float64]
    rotMat*: seq[float64]
    shift*: seq[float64]
    tmpVec*: seq[float64]

proc buildOrthonormalMatrix(n: int, seed: uint64): seq[float64] =
  var rng = seed
  var Q = newSeq[float64](n * n)
  for r in 0 ..< n:
    for c in 0 ..< n:
      Q[r * n + c] = randGaussian(rng)
    # Modified Gram-Schmidt against previous rows
    for prev in 0 ..< r:
      let dot = simdDot(addr Q[r * n], addr Q[prev * n], cint(n))
      for c in 0 ..< n:
        Q[r * n + c] -= dot * Q[prev * n + c]
    let norm = c_sqrt(simdDot(addr Q[r * n], addr Q[r * n], cint(n)))
    let invN = if norm > 1e-12: 1.0 / norm else: 1.0
    for c in 0 ..< n:
      Q[r * n + c] *= invN
  Q

proc makeProblem*(id: int, kind: LandscapeKind, dim, maxGens: int,
                  initSigma: float64, seed: uint64): ObjectiveProblem =
  var rng = seed
  var center = newSeq[float64](dim)
  var shift = newSeq[float64](dim)
  for i in 0 ..< dim:
    shift[i] = (randUniform(rng) - 0.5) * 1.6
    center[i] = if kind == lkRosenbrock:
      0.5 + (randUniform(rng) - 0.5) * 1.2
    else:
      shift[i] + 2.5 + (randUniform(rng) - 0.5) * 1.5
  ObjectiveProblem(
    id: id,
    kind: kind,
    dim: dim,
    maxGens: maxGens,
    initSigma: initSigma,
    initCenter: center,
    rotMat: buildOrthonormalMatrix(dim, seed xor 0x13572468'u64),
    shift: shift,
    tmpVec: newSeq[float64](dim)
  )

proc evaluate*(prob: var ObjectiveProblem, x: seq[float64]): float64 =
  let n = prob.dim
  case prob.kind
  of lkRotatedEllipsoid:
    var diff = newSeq[float64](n)
    for i in 0 ..< n: diff[i] = x[i] - prob.shift[i]
    simdMatvec(addr prob.rotMat[0], addr diff[0], addr prob.tmpVec[0], cint(n))
    var sum = 0.0
    let denom = float64(max(1, n - 1))
    for i in 0 ..< n:
      let scale = c_pow(1.0e5, float64(i) / denom)
      let v = prob.tmpVec[i]
      sum += scale * v * v
    sum
  of lkRosenbrock:
    var sum = 0.0
    for i in 0 ..< n - 1:
      let t1 = x[i] * x[i] - x[i + 1]
      let t2 = x[i] - 1.0
      sum += 100.0 * t1 * t1 + t2 * t2
    sum
  of lkRotatedDiscus:
    var diff = newSeq[float64](n)
    for i in 0 ..< n: diff[i] = x[i] - prob.shift[i]
    simdMatvec(addr prob.rotMat[0], addr diff[0], addr prob.tmpVec[0], cint(n))
    var sum = 1.0e4 * prob.tmpVec[0] * prob.tmpVec[0]
    for i in 1 ..< n:
      sum += prob.tmpVec[i] * prob.tmpVec[i]
    sum
  of lkAckley:
    var diff = newSeq[float64](n)
    for i in 0 ..< n: diff[i] = x[i] - prob.shift[i]
    simdMatvec(addr prob.rotMat[0], addr diff[0], addr prob.tmpVec[0], cint(n))
    let s1 = simdDot(addr prob.tmpVec[0], addr prob.tmpVec[0], cint(n))
    var s2 = 0.0
    for i in 0 ..< n:
      s2 += c_cos(2.0 * PI_VAL * prob.tmpVec[i])
    let invN = 1.0 / float64(n)
    -20.0 * c_exp(-0.2 * c_sqrt(invN * s1)) - c_exp(invN * s2) + 20.0 + c_exp(1.0)
  of lkRastrigin:
    var diff = newSeq[float64](n)
    for i in 0 ..< n: diff[i] = x[i] - prob.shift[i]
    simdMatvec(addr prob.rotMat[0], addr diff[0], addr prob.tmpVec[0], cint(n))
    var sum = 10.0 * float64(n)
    for i in 0 ..< n:
      let v = prob.tmpVec[i]
      sum += v * v - 10.0 * c_cos(2.0 * PI_VAL * v)
    sum
