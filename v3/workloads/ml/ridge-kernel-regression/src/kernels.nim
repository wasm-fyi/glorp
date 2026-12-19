import std/math

type
  KernelKind* = enum
    kkRbf = 0
    kkLaplacian = 1

  RegressionData* = object
    xTrain*: seq[float32]
    yTrain*: seq[float32]
    xTest*: seq[float32]
    yTest*: seq[float32]
    nTrain*: int32
    nTest*: int32
    dim*: int32

proc krrBuildGram*(xRows, xCols, gram: ptr float32,
                   nRows, nCols, dim: int32,
                   gamma: float32, kind: int32) {.importc: "krr_build_gram", cdecl.}

proc krrDotF32*(a, b: ptr float32, n: int32): float32 {.importc: "krr_dot_f32", cdecl.}

proc splitmix64(state: var uint64): uint64 =
  state += 0x9E3779B97F4A7C15'u64
  var z = state
  z = (z xor (z shr 30)) * 0xBF58476D1CE4E5B9'u64
  z = (z xor (z shr 27)) * 0x94D049BB133111EB'u64
  z xor (z shr 31)

proc synthNonlinearDataset*(nTrain, nTest, dim: int32, seed: uint64): RegressionData =
  result.nTrain = nTrain
  result.nTest = nTest
  result.dim = dim
  result.xTrain = newSeq[float32](int(nTrain * dim))
  result.yTrain = newSeq[float32](int(nTrain))
  result.xTest = newSeq[float32](int(nTest * dim))
  result.yTest = newSeq[float32](int(nTest))

  var rng = seed
  proc fillSplit(x: var seq[float32], y: var seq[float32], n, d: int32, r: var uint64) =
    for i in 0 ..< int(n):
      for j in 0 ..< int(d):
        let u = float32(splitmix64(r) and 0xFFFF'u64) / 65535.0'f32
        x[i * int(d) + j] = u
      let base = i * int(d)
      let x0 = x[base]
      let x1 = x[base + 1]
      let x2 = x[base + 2]
      let x3 = x[base + 3]
      let x4 = x[base + 4]
      let x5 = x[base + 5]
      # Extended Friedman #1 nonlinear response surface
      let f = 10.0'f32 * sin(PI * x0 * x1) +
              20.0'f32 * (x2 - 0.5'f32) * (x2 - 0.5'f32) +
              10.0'f32 * x3 + 5.0'f32 * x4 +
              2.5'f32 * cos(2.0'f32 * PI * x5 * x0)
      let noise = (float32(splitmix64(r) and 0xFFFF'u64) / 65535.0'f32 - 0.5'f32) * 0.4'f32
      y[i] = f + noise

  fillSplit(result.xTrain, result.yTrain, nTrain, dim, rng)
  fillSplit(result.xTest, result.yTest, nTest, dim, rng)
