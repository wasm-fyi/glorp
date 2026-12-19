import kernels
import solver

proc glorpHeapReset() {.importc: "glorp_heap_reset", cdecl.}
proc krrXxh64(data: pointer, length: csize_t, seed: uint64): uint64 {.importc: "krr_xxh64", cdecl.}

proc mix64(h, v: uint64): uint64 =
  (h xor v) * 1099511628211'u64

proc quantizeF32(v: float32, scale: float32): int32 =
  let c = clamp(v * scale, -2_000_000_000.0'f32, 2_000_000_000.0'f32)
  if c >= 0.0'f32: int32(c + 0.5'f32) else: int32(c - 0.5'f32)

proc runWorkload(): uint64 =
  const
    NTrain = 144'i32
    NTest = 64'i32
    Dim = 12'i32

  let ds = synthNonlinearDataset(NTrain, NTest, Dim, 0x4B52_525F_3230_3236'u64)

  # Center target y around training mean
  var yMean = 0.0'f32
  for v in ds.yTrain: yMean += v
  yMean /= float32(NTrain)

  var yTrainC = newSeq[float32](int(NTrain))
  var yTestC = newSeq[float32](int(NTest))
  for i in 0 ..< int(NTrain): yTrainC[i] = ds.yTrain[i] - yMean
  for i in 0 ..< int(NTest): yTestC[i] = ds.yTest[i] - yMean

  let kinds = [kkRbf, kkLaplacian]
  let gammas = [0.25'f32, 0.75'f32, 1.50'f32]
  let lambdas = [0.005'f32, 0.025'f32, 0.12'f32]

  var digest = 0xCBF29CE484222325'u64
  var gram = newSeq[float32](int(NTrain * NTrain))
  var bestFit = KrrFitResult(loocvMse: 1e30'f32)

  for kind in kinds:
    for gamma in gammas:
      krrBuildGram(
        unsafeAddr ds.xTrain[0],
        unsafeAddr ds.xTrain[0],
        unsafeAddr gram[0],
        NTrain,
        NTrain,
        Dim,
        gamma,
        int32(ord(kind))
      )
      for lam in lambdas:
        let fit = fitKernelRidgeWithLoocv(gram, yTrainC, NTrain, kind, gamma, lam)
        digest = mix64(digest, uint64(quantizeF32(fit.loocvMse, 1000.0'f32)))
        digest = mix64(digest, uint64(quantizeF32(fit.gcvScore, 1000.0'f32)))
        digest = mix64(digest, uint64(quantizeF32(fit.effDof, 100.0'f32)))
        if fit.loocvMse < bestFit.loocvMse:
          bestFit = fit

  var preds: seq[float32]
  let testRmse = evaluatePredictions(
    ds.xTrain, ds.xTest, yTestC, bestFit, NTrain, NTest, Dim, preds
  )

  digest = mix64(digest, uint64(ord(bestFit.kind)))
  digest = mix64(digest, uint64(quantizeF32(bestFit.gamma, 1000.0'f32)))
  digest = mix64(digest, uint64(quantizeF32(bestFit.lambda, 10000.0'f32)))
  digest = mix64(digest, uint64(quantizeF32(testRmse, 10000.0'f32)))

  var qAlpha = newSeq[int32](bestFit.alpha.len)
  for i in 0 ..< bestFit.alpha.len:
    qAlpha[i] = quantizeF32(bestFit.alpha[i], 1000.0'f32)
  digest = mix64(digest, krrXxh64(unsafeAddr qAlpha[0], csize_t(qAlpha.len * sizeof(int32)), 0xA1F4'u64))

  var qPreds = newSeq[int32](preds.len)
  for i in 0 ..< preds.len:
    qPreds[i] = quantizeF32(preds[i] + yMean, 1000.0'f32)
  digest = mix64(digest, krrXxh64(unsafeAddr qPreds[0], csize_t(qPreds.len * sizeof(int32)), 0xBEEF'u64))

  digest

proc benchmark*(): uint64 {.exportc.} =
  glorpHeapReset()
  runWorkload()
