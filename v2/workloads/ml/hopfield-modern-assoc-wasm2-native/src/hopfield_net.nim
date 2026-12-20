{.push checks: off.}

import hopfield_math

const
  MaxM* = 48
  MaxD* = 64

type
  ModernHopfield* = object
    m*: int
    d*: int
    maxNormSq*: float64
    patterns*: array[MaxM * MaxD, float64]
    scores*: array[MaxM, float64]
    probs*: array[MaxM, float64]

  RetrievalResult* = object
    steps*: int
    initEnergy*: float64
    finalEnergy*: float64
    entropy*: float64
    bestPattern*: int
    cosineSim*: float64
    monotoneOk*: bool

proc initBank*(net: var ModernHopfield, m, d: int) =
  net.m = m
  net.d = d
  net.maxNormSq = 0.0
  for i in 0 ..< m:
    var sq = 0.0
    let base = i * d
    for j in 0 ..< d:
      let v = net.patterns[base + j]
      sq += v * v
    if sq > net.maxNormSq:
      net.maxNormSq = sq

proc computeEnergyAndSoftmax*(net: var ModernHopfield, xi: openArray[float64], beta: float64): tuple[energy: float64, entropy: float64] =
  let m = net.m
  let d = net.d
  var zMax = -1e300
  for i in 0 ..< m:
    var dot = 0.0
    let base = i * d
    for j in 0 ..< d:
      dot += net.patterns[base + j] * xi[j]
    net.scores[i] = dot
    if dot > zMax:
      zMax = dot

  var sumExp = 0.0
  for i in 0 ..< m:
    var arg = beta * (net.scores[i] - zMax)
    if arg < -80.0: arg = -80.0
    let e = cExp(arg)
    net.probs[i] = e
    sumExp += e

  let invSum = 1.0 / sumExp
  var ent = 0.0
  for i in 0 ..< m:
    let p = net.probs[i] * invSum
    net.probs[i] = p
    if p > 1e-15:
      ent -= p * cLog(p)

  let lse = zMax + cLog(sumExp) / beta
  var xiSq = 0.0
  for j in 0 ..< d:
    xiSq += xi[j] * xi[j]

  let eVal = -lse + 0.5 * xiSq + cLog(float64(m)) / beta + 0.5 * net.maxNormSq
  result = (eVal, ent)

proc retrieve*(
  net: var ModernHopfield,
  xi: var array[MaxD, float64],
  beta: float64,
  maxSteps: int,
  tol: float64 = 1e-8
): RetrievalResult =
  let m = net.m
  let d = net.d
  var prevState = computeEnergyAndSoftmax(net, xi, beta)
  result.initEnergy = prevState.energy
  result.monotoneOk = true
  result.steps = 0

  var xiNext: array[MaxD, float64]
  for step in 1 .. maxSteps:
    result.steps = step
    for j in 0 ..< d:
      xiNext[j] = 0.0
    for i in 0 ..< m:
      let p = net.probs[i]
      if p > 1e-16:
        let base = i * d
        for j in 0 ..< d:
          xiNext[j] += p * net.patterns[base + j]

    var diffSq = 0.0
    for j in 0 ..< d:
      let delta = xiNext[j] - xi[j]
      diffSq += delta * delta
      xi[j] = xiNext[j]

    let nextState = computeEnergyAndSoftmax(net, xi, beta)
    if nextState.energy > prevState.energy + 1e-9:
      result.monotoneOk = false
    prevState = nextState
    if cSqrt(diffSq) < tol:
      break

  result.finalEnergy = prevState.energy
  result.entropy = prevState.entropy

  # Find closest stored pattern by cosine similarity
  var xiNorm = 0.0
  for j in 0 ..< d: xiNorm += xi[j] * xi[j]
  xiNorm = cSqrt(if xiNorm > 1e-18: xiNorm else: 1e-18)

  var bestIdx = 0
  var bestCos = -2.0
  for i in 0 ..< m:
    var dot = 0.0
    var pNorm = 0.0
    let base = i * d
    for j in 0 ..< d:
      let pv = net.patterns[base + j]
      dot += pv * xi[j]
      pNorm += pv * pv
    let cosSim = dot / (xiNorm * cSqrt(if pNorm > 1e-18: pNorm else: 1e-18))
    if cosSim > bestCos:
      bestCos = cosSim
      bestIdx = i

  result.bestPattern = bestIdx
  result.cosineSim = bestCos

proc hopfieldAttentionLayer*(
  queries: openArray[float64],
  keys: openArray[float64],
  values: openArray[float64],
  output: var openArray[float64],
  nQueries: int,
  mKeys: int,
  dModel: int,
  beta: float64
) =
  var logits: array[MaxM, float64]
  for q in 0 ..< nQueries:
    let qBase = q * dModel
    var maxL = -1e300
    for k in 0 ..< mKeys:
      let kBase = k * dModel
      var dot = 0.0
      for j in 0 ..< dModel:
        dot += queries[qBase + j] * keys[kBase + j]
      logits[k] = dot
      if dot > maxL: maxL = dot

    var sumE = 0.0
    for k in 0 ..< mKeys:
      var arg = beta * (logits[k] - maxL)
      if arg < -80.0: arg = -80.0
      let e = cExp(arg)
      logits[k] = e
      sumE += e

    let invS = 1.0 / sumE
    let oBase = q * dModel
    for j in 0 ..< dModel: output[oBase + j] = 0.0
    for k in 0 ..< mKeys:
      let w = logits[k] * invS
      let vBase = k * dModel
      for j in 0 ..< dModel:
        output[oBase + j] += w * values[vBase + j]
