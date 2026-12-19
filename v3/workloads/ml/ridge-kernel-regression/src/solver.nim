import std/math
import kernels

type
  KrrFitResult* = object
    kind*: KernelKind
    gamma*: float32
    lambda*: float32
    alpha*: seq[float32]
    loocvMse*: float32
    gcvScore*: float32
    effDof*: float32

proc choleskyFactorize*(a: ptr float32, l: ptr float32, n: int32): bool =
  let ni = int(n)
  let aArr = cast[ptr UncheckedArray[float32]](a)
  let lArr = cast[ptr UncheckedArray[float32]](l)

  for i in 0 ..< ni:
    for j in 0 ..< ni:
      lArr[i * ni + j] = 0.0'f32

  for i in 0 ..< ni:
    for j in 0 .. i:
      var sum = aArr[i * ni + j]
      for k in 0 ..< j:
        sum -= lArr[i * ni + k] * lArr[j * ni + k]
      if i == j:
        if sum <= 1e-10'f32:
          return false
        lArr[i * ni + j] = sqrt(sum)
      else:
        lArr[i * ni + j] = sum / lArr[j * ni + j]
  true

proc solveCholesky*(l: ptr float32, rhs: ptr float32, xOut: ptr float32, n: int32, tmpZ: var seq[float32]) =
  let ni = int(n)
  let lArr = cast[ptr UncheckedArray[float32]](l)
  let bArr = cast[ptr UncheckedArray[float32]](rhs)
  let xArr = cast[ptr UncheckedArray[float32]](xOut)

  # Forward substitution L * z = rhs
  for i in 0 ..< ni:
    var s = bArr[i]
    for k in 0 ..< i:
      s -= lArr[i * ni + k] * tmpZ[k]
    tmpZ[i] = s / lArr[i * ni + i]

  # Backward substitution L^T * x = z
  for ii in 0 ..< ni:
    let i = ni - 1 - ii
    var s = tmpZ[i]
    for k in (i + 1) ..< ni:
      s -= lArr[k * ni + i] * xArr[k]
    xArr[i] = s / lArr[i * ni + i]

proc fitKernelRidgeWithLoocv*(
  gram: seq[float32],
  y: seq[float32],
  n: int32,
  kind: KernelKind,
  gamma: float32,
  lambda: float32
): KrrFitResult =
  let ni = int(n)
  var shifted = gram
  for i in 0 ..< ni:
    shifted[i * ni + i] += lambda

  var lMat = newSeq[float32](ni * ni)
  let ok = choleskyFactorize(unsafeAddr shifted[0], unsafeAddr lMat[0], n)
  if not ok:
    return KrrFitResult(kind: kind, gamma: gamma, lambda: lambda, loocvMse: 1e30'f32, gcvScore: 1e30'f32)

  var alpha = newSeq[float32](ni)
  var tmpZ = newSeq[float32](ni)
  solveCholesky(unsafeAddr lMat[0], unsafeAddr y[0], unsafeAddr alpha[0], n, tmpZ)

  # Exact Rifkin-Lippert LOOCV + GCV using diagonal of (K + lambda*I)^(-1) = ||L^(-1) e_i||^2
  var colZ = newSeq[float32](ni)
  var looSum = 0.0'f32
  var traceAInv = 0.0'f32

  for i in 0 ..< ni:
    # Solve L * colZ = e_i (entries before i are 0)
    for r in 0 ..< i:
      colZ[r] = 0.0'f32
    colZ[i] = 1.0'f32 / lMat[i * ni + i]
    var diagInv = colZ[i] * colZ[i]
    for r in (i + 1) ..< ni:
      var s = 0.0'f32
      for k in i ..< r:
        s -= lMat[r * ni + k] * colZ[k]
      let v = s / lMat[r * ni + r]
      colZ[r] = v
      diagInv += v * v

    let eLoo = alpha[i] / max(diagInv, 1e-10'f32)
    looSum += eLoo * eLoo
    traceAInv += diagInv

  let loocvMse = looSum / float32(ni)
  # Effective degrees of freedom: df = tr(K * (K + lambda I)^-1) = n - lambda * tr((K + lambda I)^-1)
  let effDof = float32(ni) - lambda * traceAInv

  # Train MSE = mean((lambda * alpha_i)^2) because y - K*alpha = lambda*alpha
  var trainSq = 0.0'f32
  for i in 0 ..< ni:
    let r = lambda * alpha[i]
    trainSq += r * r
  let trainMse = trainSq / float32(ni)
  let denom = max(1.0'f32 - effDof / float32(ni), 1e-3'f32)
  let gcvScore = trainMse / (denom * denom)

  KrrFitResult(
    kind: kind,
    gamma: gamma,
    lambda: lambda,
    alpha: alpha,
    loocvMse: loocvMse,
    gcvScore: gcvScore,
    effDof: effDof
  )

proc evaluatePredictions*(
  xTrain: seq[float32],
  xTest: seq[float32],
  yTest: seq[float32],
  fit: KrrFitResult,
  nTrain, nTest, dim: int32,
  predsOut: var seq[float32]
): float32 =
  var kCross = newSeq[float32](int(nTest * nTrain))
  krrBuildGram(
    unsafeAddr xTest[0],
    unsafeAddr xTrain[0],
    unsafeAddr kCross[0],
    nTest,
    nTrain,
    dim,
    fit.gamma,
    int32(ord(fit.kind))
  )

  predsOut = newSeq[float32](int(nTest))
  var sqErr = 0.0'f32
  for i in 0 ..< int(nTest):
    let pred = krrDotF32(
      unsafeAddr kCross[i * int(nTrain)],
      unsafeAddr fit.alpha[0],
      nTrain
    )
    predsOut[i] = pred
    let d = pred - yTest[i]
    sqErr += d * d
  sqrt(sqErr / float32(nTest))
